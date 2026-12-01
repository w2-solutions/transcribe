import Foundation
import TranscribeCore

// The user-facing rules of the dictation word list (Mac): when the correction panel learns, asks or only copies, what
// the notice after a learned fix says, how its Undo reverses the store, and the wording of the panel, the consent and
// Settings → Shortcuts' list. Pure, tested in `swift test`; `DictationWordList` runs them against the store and the Mac
// app's views draw them.

/// Whether Copy in the correction panel learns the fixes, asks first, or only copies.
public enum FixLearning {
    public enum Decision: Equatable, Sendable {
        /// Copy the text and learn nothing.
        case copyOnly
        /// Ask in the panel first (the first fix ever); either answer copies.
        case ask
        /// Copy the text and learn every fix.
        case learn
    }

    /// Without a learnable fix, Copy only copies and never asks. With one: learning on learns; never asked asks;
    /// otherwise (Not Now, or the switch turned off) it only copies.
    public static func decide(hasFixes: Bool, learningOn: Bool, asked: Bool) -> Decision {
        guard hasFixes else { return .copyOnly }
        if learningOn { return .learn }
        return asked ? .copyOnly : .ask
    }
}

/// One fix the word list learned: the fix the user made and what the store changed for it.
public struct LearnedDictationFix: Equatable, Sendable {
    public var fix: DictationFix
    public var result: LearnedFix
    public init(fix: DictationFix, result: LearnedFix) { self.fix = fix; self.result = result }

    /// The store changed something for this fix (a word added or a misheard form learned).
    public var changedSomething: Bool { result.addedWord || result.learnedAlias != nil }
}

/// How the notice's Undo reverses one learning (`DictationWordList.learn`).
public enum LearnedFixUndo {
    public enum Step: Equatable, Sendable {
        /// The fix added the word: delete it, with every misheard form learned since.
        case deleteWord(UUID)
        /// The fix taught a listed word a misheard form: remove it.
        case removeAlias(String, wordID: UUID)
        /// A misheard form the fix pushed out to keep `DictationWordRules.maxAliasesPerWord`: learn it again. It comes
        /// back as the word's newest form (the store keeps no way to put it back in its old place).
        case restoreAlias(heard: String, meant: String)
    }

    /// The steps that reverse `learned`, newest fix first, so a word the same Copy added is deleted after the forms
    /// learned on it since. A fix that changed nothing has no step.
    public static func plan(_ learned: [LearnedDictationFix]) -> [Step] {
        learned.reversed().flatMap { item -> [Step] in
            let result = item.result
            if result.addedWord { return [.deleteWord(result.wordID)] }
            guard let alias = result.learnedAlias else { return [] }
            return [.removeAlias(alias, wordID: result.wordID)]
                + result.droppedAliases.map { .restoreAlias(heard: $0, meant: item.fix.meant) }
        }
    }
}

/// Wording for the correction panel, its consent, the notice after a learned fix and the word list in
/// Settings → Shortcuts (Mac only). The menu item is `ShortcutCopy.copyLastDictation`.
public enum DictationWordsCopy {
    // MARK: The correction panel

    public static let panelTitle = "Last Dictation"
    public static let panelHint = "Fix any misheard words, then copy the text."
    public static let copy = "Copy"
    public static let cancel = "Cancel"

    // MARK: Consent (asked once, at the first fix)

    public static let consentTitle = "Learn from your fixes?"
    public static let consentBody = "Transcribe remembers how it misheard a word and the word you meant, and uses them only to improve dictation on this Mac. The word list syncs with iCloud when Sync with iCloud is on. You can change this in Settings › Shortcuts."
    public static let consentLearn = "Learn from Fixes"
    public static let consentNotNow = "Not Now"

    // MARK: The notice after a learned fix (the HUD)

    /// As long as the HUD's other clickable notices.
    public static let noticeSeconds: Double = 4
    static let noticeSymbol = "text.badge.checkmark"
    static let problemSymbol = "exclamationmark.triangle"
    static let undoHint = "Click to undo."

    /// What was learned, with Undo: "Learned Niamh (heard as Neave)", one word's forms together ("Learned Niamh (heard
    /// as Neave, Neve)"), or several words counted and named ("Learned 2 words: Niamh, Caoimhe"). Nil when nothing
    /// changed.
    public static func learnedNotice(_ learned: [LearnedDictationFix]) -> HUDMessage? {
        let words = learnedWords(learned)
        guard let first = words.first else { return nil }
        let title = words.count == 1
            ? "Learned \(describe(first))"
            : "Learned \(words.count) words: " + words.map(\.text).joined(separator: ", ")
        return HUDMessage(symbol: noticeSymbol, title: title, detail: undoHint, tone: .accent, seconds: noticeSeconds,
                          action: .undoLearnedWords)
    }

    /// Nothing could be learned: names the word (or counts them) and says why. No Undo.
    public static func learnFailedNotice(word: String, count: Int, error: any Error) -> HUDMessage {
        HUDMessage(symbol: problemSymbol, title: count == 1 ? "Couldn't learn \(word)" : "Couldn't learn \(count) words",
                   detail: message(for: error), tone: .problem, seconds: noticeSeconds)
    }

    public static func undoFailedNotice(_ error: any Error) -> HUDMessage {
        HUDMessage(symbol: problemSymbol, title: "Couldn't undo", detail: message(for: error), tone: .problem,
                   seconds: noticeSeconds)
    }

    /// The learned words in the order first learned, each with the forms learned for it now.
    private static func learnedWords(_ learned: [LearnedDictationFix]) -> [(text: String, heard: [String])] {
        var words: [(id: UUID, text: String, heard: [String])] = []
        for item in learned where item.changedSomething {
            let id = item.result.wordID
            if !words.contains(where: { $0.id == id }) { words.append((id, item.fix.meant, [])) }
            if let alias = item.result.learnedAlias, let index = words.firstIndex(where: { $0.id == id }) {
                words[index].heard.append(alias)
            }
        }
        return words.map { ($0.text, $0.heard) }
    }

    private static func describe(_ word: (text: String, heard: [String])) -> String {
        guard let heard = heardAs(word.heard) else { return word.text }
        return "\(word.text) (\(heard))"
    }

    // MARK: Settings › Shortcuts

    public static let listTitle = "Dictation words"
    public static let learnTitle = "Learn from my fixes"
    public static let learnSubtitle = "Fix a misheard word in Edit › Copy Last Dictation… and Transcribe adds it here."
    public static let addPlaceholder = "Add a word or name"
    public static let add = "Add"
    public static let footer = "Transcribe uses this list to recognise these words when you dictate on this Mac. The list syncs with iCloud when Sync with iCloud is on. Dictated text itself is never saved."

    /// A word's misheard forms, shown quietly under it ("heard as Neave, Neve"); nil when it has none.
    public static func heardAs(_ aliases: [String]) -> String? {
        aliases.isEmpty ? nil : "heard as " + aliases.joined(separator: ", ")
    }

    /// A row read as one ("Niamh, heard as Neave, Neve").
    public static func rowAccessibilityLabel(_ word: DictationWordItem) -> String {
        guard let heard = heardAs(word.aliases) else { return word.text }
        return "\(word.text), \(heard)"
    }

    public static func deleteLabel(_ word: DictationWordItem) -> String { "Delete \(word.text)" }

    /// Why a word or a fix was refused, in plain words; any other failure is the store's.
    public static func message(for error: any Error) -> String {
        switch error as? DictationWordError {
        case .empty: "Type a word first."
        case .multipleLines: "A word must fit on one line."
        case .tooLong: "Words can be up to \(DictationWordRules.maxLength) characters."
        case .listFull: "The list is full (\(DictationWordRules.maxWords) words). Delete a word to add another."
        case nil: "Couldn't save the word list. Try again."
        }
    }
}
