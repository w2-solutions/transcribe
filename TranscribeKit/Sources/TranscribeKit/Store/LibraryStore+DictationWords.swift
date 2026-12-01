import Foundation
import SwiftData
import TranscribeCore

/// The dictation word list (schema V6). Only these user actions write a word; dictation itself never reaches the
/// store, and the app hands `DictationController` the list through `dictationVocabulary()`. Each method that changes
/// something ends in one save, so sync's change detector sees it.
extension LibraryStore {
    public func dictationWords() throws -> [DictationWordItem] {
        try sortedDictationWords().map(Self.item)
    }

    @discardableResult
    public func addDictationWord(_ text: String) throws -> DictationWordItem {
        let text = try DictationWordRules.validatedText(text)
        if let listed = try listedWord(key: DictationWordRules.key(text)) { return Self.item(listed) }
        let word = try insertDictationWord(text)
        try context.save()
        return Self.item(word)
    }

    public func deleteDictationWord(id: UUID) throws {
        guard let word = try dictationWord(id: id) else { return }
        context.delete(word)
        try context.save()
    }

    @discardableResult
    public func learnDictationFix(heard: String, meant: String) throws -> DictationFix {
        let meantText = try DictationWordRules.validatedText(meant)
        let meantKey = DictationWordRules.key(meantText)
        let listed = try listedWord(key: meantKey)
        let word = try listed ?? insertDictationWord(meantText)
        var fix = DictationFix(wordID: word.id, addedWord: listed == nil, learnedAlias: nil, droppedAliases: [])
        if let heardText = DictationWordRules.validatedAlias(heard) {
            let heardKey = DictationWordRules.key(heardText)
            let known = word.aliases.contains { DictationWordRules.key($0) == heardKey }
            if heardKey != meantKey && !known {
                let (aliases, dropped) = DictationWordRules.appending(LearnedAlias(text: heardText, learnedAt: clock.now),
                                                                      to: word.learnedAliases)
                word.learnedAliases = aliases
                fix.learnedAlias = heardText
                fix.droppedAliases = dropped.map(\.text)
            }
        }
        if fix.addedWord || fix.learnedAlias != nil { try context.save() }
        return fix
    }

    @discardableResult
    public func removeDictationAlias(_ alias: String, fromWord id: UUID) throws -> Bool {
        guard let word = try dictationWord(id: id) else { return false }
        let key = DictationWordRules.key(alias)
        let kept = word.learnedAliases.filter { DictationWordRules.key($0.text) != key }
        guard kept.count != word.aliases.count else { return false }
        word.learnedAliases = kept
        try context.save()
        return true
    }

    public func dictationVocabulary() throws -> [VocabularyTerm] {
        try sortedDictationWords().map { VocabularyTerm(text: $0.text, aliases: $0.aliases) }
    }

    private static func item(_ word: DictationWord) -> DictationWordItem {
        DictationWordItem(id: word.id, text: word.text, aliases: word.aliases)
    }

    /// By text as people read it (case-insensitive, accents in place), then key and id, so equal texts keep one order.
    private func sortedDictationWords() throws -> [DictationWord] {
        try context.fetch(FetchDescriptor<DictationWord>()).sorted {
            switch $0.text.localizedStandardCompare($1.text) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: ($0.key, $0.id.uuidString) < ($1.key, $1.id.uuidString)
            }
        }
    }

    private func dictationWord(id: UUID) throws -> DictationWord? {
        var descriptor = FetchDescriptor<DictationWord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func listedWord(key: String) throws -> DictationWord? {
        try dictationWord(id: DictationWordRules.id(forKey: key))
    }

    /// Inserts `text` (already validated, its key not listed) as a new word; throws `.listFull` when the list holds
    /// `DictationWordRules.maxWords` words. Not saved.
    private func insertDictationWord(_ text: String) throws -> DictationWord {
        guard try context.fetchCount(FetchDescriptor<DictationWord>()) < DictationWordRules.maxWords else {
            throw DictationWordError.listFull
        }
        let key = DictationWordRules.key(text)
        let word = DictationWord(id: DictationWordRules.id(forKey: key), key: key, text: text, now: clock.now)
        context.insert(word)
        return word
    }
}
