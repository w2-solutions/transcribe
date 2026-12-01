import Foundation
import Observation
import os
import TranscribeCore

/// The dictation word list as the Mac shows and teaches it (created once by the app's shortcut wiring): Settings →
/// Shortcuts lists, adds and deletes words; the correction panel learns the fixes the user makes, with an Undo for the
/// notice that follows; dictation reads the list through `vocabulary()`, which the app hands `DictationController` as
/// its provider, so dictation itself never touches the store. Every change goes through `LibraryStoring`'s word list
/// methods, so it syncs like any other edit. Logs counts only, never a word or dictated text.
@MainActor @Observable
public final class DictationWordList {
    /// The words as Settings shows them: read by `reload()`, and again after every change made here.
    public private(set) var words: [DictationWordItem] = []

    @ObservationIgnored private let store: any LibraryStoring
    /// How to undo the last learning that changed something, until Undo uses it or another one replaces it.
    @ObservationIgnored private var pendingUndo: [LearnedFixUndo.Step] = []
    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "dictation")

    public init(store: any LibraryStoring) { self.store = store }

    /// Reads the list again; on a failure the list shown stays as it was.
    public func reload() {
        do { words = try store.dictationWords() } catch {
            Self.log.error("Couldn't read the word list: \(String(describing: error), privacy: .public)")
        }
    }

    /// The list for the speech engine, read fresh. On a failure it logs and returns no terms: dictation never fails
    /// because of the list.
    public func vocabulary() -> [VocabularyTerm] {
        do { return try store.dictationVocabulary() } catch {
            Self.log.error("Couldn't read the word list for dictation: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    /// Adds a word typed in Settings. Returns why it was refused (`DictationWordsCopy.message`), or nil once it is
    /// listed (a word already listed is no error).
    public func add(_ text: String) -> String? {
        do {
            try store.addDictationWord(text)
            reload()
            return nil
        } catch {
            if !(error is DictationWordError) {
                Self.log.error("Couldn't add a word: \(String(describing: error), privacy: .public)")
            }
            return DictationWordsCopy.message(for: error)
        }
    }

    public func delete(id: UUID) {
        do { try store.deleteDictationWord(id: id) } catch {
            Self.log.error("Couldn't delete a word: \(String(describing: error), privacy: .public)")
        }
        reload()
    }

    /// The fixes worth learning in the user's correction of a dictation, against the list as it is now.
    public func fixes(dictated: String, corrected: String) -> [DictationFix] {
        DictationFixes.fixes(dictated: dictated, corrected: corrected, wordList: vocabulary())
    }

    /// Learns each fix (`learnDictationFix`) and keeps how to undo them. Returns the notice to show: what was learned,
    /// with Undo; why nothing could be, when every fix was refused; nil when nothing changed. A fix refused beside
    /// others that were learned is only logged.
    public func learn(_ fixes: [DictationFix]) -> HUDMessage? {
        var learned: [LearnedDictationFix] = []
        var refused: [(fix: DictationFix, error: any Error)] = []
        for fix in fixes {
            do {
                learned.append(LearnedDictationFix(fix: fix, result: try store.learnDictationFix(heard: fix.heard,
                                                                                                  meant: fix.meant)))
            } catch {
                refused.append((fix, error))
            }
        }
        Self.log.info("Learned \(learned.count, privacy: .public) of \(fixes.count, privacy: .public) dictation fixes")
        for item in refused {
            Self.log.error("Couldn't learn a fix: \(String(describing: item.error), privacy: .public)")
        }
        let plan = LearnedFixUndo.plan(learned)
        if !plan.isEmpty { pendingUndo = plan }
        reload()
        if let notice = DictationWordsCopy.learnedNotice(learned) { return notice }
        guard let first = refused.first, learned.isEmpty else { return nil }
        return DictationWordsCopy.learnFailedNotice(word: first.fix.meant, count: refused.count, error: first.error)
    }

    /// The notice's Undo: reverses the last learning, once. Returns a problem notice when a step failed (the others
    /// still run), else nil.
    public func undoLastLearning() -> HUDMessage? {
        let steps = pendingUndo
        pendingUndo = []
        var failure: (any Error)?
        for step in steps {
            do {
                switch step {
                case .deleteWord(let id): try store.deleteDictationWord(id: id)
                case .removeAlias(let alias, let id): try store.removeDictationAlias(alias, fromWord: id)
                case .restoreAlias(let heard, let meant): try store.learnDictationFix(heard: heard, meant: meant)
                }
            } catch {
                Self.log.error("Couldn't undo a learned fix: \(String(describing: error), privacy: .public)")
                if failure == nil { failure = error }
            }
        }
        reload()
        return failure.map(DictationWordsCopy.undoFailedNotice)
    }
}
