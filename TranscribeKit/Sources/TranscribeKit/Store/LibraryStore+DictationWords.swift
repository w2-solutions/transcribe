import Foundation
import SwiftData
import TranscribeCore

/// The dictation word list (schema V7). Only these user actions write a word; dictation itself never reaches the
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
        let word = try insertDictationWord(text, now: clock.now)
        try context.save()
        return Self.item(word)
    }

    public func deleteDictationWord(id: UUID) throws {
        guard let word = try dictationWord(id: id) else { return }
        context.delete(word)
        try context.save()
    }

    @discardableResult
    public func learnDictationFix(heard: String, meant: String) throws -> LearnedFix {
        let meantText = try DictationWordRules.validatedText(meant)
        let meantKey = DictationWordRules.key(meantText)
        let now = clock.now
        let listed = try listedWord(key: meantKey)
        let word = try listed ?? insertDictationWord(meantText, now: now)
        var fix = LearnedFix(wordID: word.id, addedWord: listed == nil, learnedAlias: nil, droppedAliases: [], learnedAt: now)
        if let heardText = DictationWordRules.validatedAlias(heard) {
            let heardKey = DictationWordRules.key(heardText)
            let known = word.aliases.contains { DictationWordRules.key($0) == heardKey }
            if heardKey != meantKey && !known {
                let (aliases, dropped) = DictationWordRules.appending(LearnedAlias(text: heardText, learnedAt: now),
                                                                      to: word.learnedAliases)
                word.learnedAliases = aliases
                fix.learnedAlias = heardText
                fix.droppedAliases = dropped
            }
        }
        if fix.addedWord || fix.learnedAlias != nil { try context.save() }
        return fix
    }

    public func undoLearnedFix(_ fix: LearnedFix) throws {
        guard let word = try dictationWord(id: fix.wordID) else { return }
        let learnedAt = SyncValue.millis(fix.learnedAt)
        var aliases = word.learnedAliases
        if let learned = fix.learnedAlias {
            let key = DictationWordRules.key(learned)
            aliases.removeAll { DictationWordRules.key($0.text) == key && SyncValue.millis($0.learnedAt) == learnedAt }
        }
        // Newest first, each before the first form learned at the same time or later: the pushed-out forms were the
        // oldest, so ties go back in front, in their old order.
        for dropped in fix.droppedAliases.reversed() {
            let key = DictationWordRules.key(dropped.text)
            guard !aliases.contains(where: { DictationWordRules.key($0.text) == key }) else { continue }
            aliases.insert(dropped, at: aliases.firstIndex { $0.learnedAt >= dropped.learnedAt } ?? aliases.endIndex)
        }
        if fix.addedWord, aliases.isEmpty, SyncValue.millis(word.createdAt) == learnedAt {
            context.delete(word)
        } else if aliases != word.learnedAliases {
            word.learnedAliases = aliases
        } else {
            return
        }
        try context.save()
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

    /// Inserts `text` (already validated, its key not listed) as a new word created at `now`; throws `.listFull` when
    /// the list holds `DictationWordRules.maxWords` words. Not saved.
    private func insertDictationWord(_ text: String, now: Date) throws -> DictationWord {
        guard try context.fetchCount(FetchDescriptor<DictationWord>()) < DictationWordRules.maxWords else {
            throw DictationWordError.listFull
        }
        let key = DictationWordRules.key(text)
        let word = DictationWord(id: DictationWordRules.id(forKey: key), key: key, text: text, now: now)
        context.insert(word)
        return word
    }
}
