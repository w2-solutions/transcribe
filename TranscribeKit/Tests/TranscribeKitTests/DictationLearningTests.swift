import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The dictation word list's user-facing rules (Mac): the consent decision, the notice after a learned fix, the Undo
/// plan, and the wording of Settings → Shortcuts' list and its refusals.
@Suite("Dictation words: learning rules and wording")
struct DictationLearningTests {
    static let niamh = UUID(), caoimhe = UUID()
    static let fixedAt = Date(timeIntervalSince1970: 1_764_600_000)

    static func learned(_ heard: String, _ meant: String, word: UUID = niamh, added: Bool = false,
                        alias: String? = nil, dropped: [LearnedAlias] = [], at learnedAt: Date = fixedAt) -> LearnedDictationFix {
        LearnedDictationFix(fix: DictationFix(heard: heard, meant: meant, isExistingWord: !added),
                            result: LearnedFix(wordID: word, addedWord: added, learnedAlias: alias, droppedAliases: dropped,
                                               learnedAt: learnedAt))
    }

    // MARK: Consent

    @Test func withoutALearnableFixCopyIsOnlyACopyAndNeverAsks() {
        for learningOn in [false, true] {
            for asked in [false, true] {
                #expect(FixLearning.decide(hasFixes: false, learningOn: learningOn, asked: asked) == .copyOnly)
            }
        }
    }

    @Test func theFirstFixAsksOnce() {
        #expect(FixLearning.decide(hasFixes: true, learningOn: false, asked: false) == .ask)
    }

    @Test func notNowMeansCopyOnlyFromThenOn() {
        #expect(FixLearning.decide(hasFixes: true, learningOn: false, asked: true) == .copyOnly)
    }

    /// The switch in Settings turns learning on without the question; on is on, asked or not.
    @Test func learningOnLearnsEveryFix() {
        #expect(FixLearning.decide(hasFixes: true, learningOn: true, asked: true) == .learn)
        #expect(FixLearning.decide(hasFixes: true, learningOn: true, asked: false) == .learn)
    }

    // MARK: Notice

    @Test func oneLearnedFixNamesTheWordAndWhatWasHeard() throws {
        let notice = try #require(DictationWordsCopy.learnedNotice([Self.learned("Neave", "Niamh", added: true, alias: "Neave")]))
        #expect(notice.title == "Learned Niamh (heard as Neave)")
        #expect(notice.detail == "Click to undo.")
        #expect(notice.action == .undoLearnedWords)
        #expect(notice.tone == .accent)
        #expect(notice.seconds == DictationWordsCopy.noticeSeconds)
    }

    @Test func twoFixesOfOneWordShowBothHeardForms() throws {
        let notice = try #require(DictationWordsCopy.learnedNotice([
            Self.learned("Neave", "Niamh", added: true, alias: "Neave"),
            Self.learned("Neve", "Niamh", alias: "Neve"),
        ]))
        #expect(notice.title == "Learned Niamh (heard as Neave, Neve)")
    }

    /// A word added with no misheard form (the heard word could not be one) is named alone.
    @Test func aWordAddedWithoutAHeardFormIsNamedAlone() throws {
        let notice = try #require(DictationWordsCopy.learnedNotice([Self.learned("x", "Niamh", added: true)]))
        #expect(notice.title == "Learned Niamh")
    }

    @Test func severalWordsAreCountedAndNamedInOneNotice() throws {
        let notice = try #require(DictationWordsCopy.learnedNotice([
            Self.learned("Neave", "Niamh", added: true, alias: "Neave"),
            Self.learned("Keeva", "Caoimhe", word: Self.caoimhe, added: true, alias: "Keeva"),
        ]))
        #expect(notice.title == "Learned 2 words: Niamh, Caoimhe")
        #expect(notice.detail == "Click to undo.")
        #expect(notice.action == .undoLearnedWords)
    }

    @Test func nothingChangedShowsNoNotice() {
        #expect(DictationWordsCopy.learnedNotice([]) == nil)
        #expect(DictationWordsCopy.learnedNotice([Self.learned("Neave", "Niamh")]) == nil)
    }

    @Test func aFixThatCouldNotBeLearnedSaysWhyWithoutAnUndo() {
        let one = DictationWordsCopy.learnFailedNotice(word: "Niamh", count: 1, error: DictationWordError.listFull)
        #expect(one.title == "Couldn't learn Niamh")
        #expect(one.detail == "The list is full (300 words). Delete a word to add another.")
        #expect(one.tone == .problem)
        #expect(one.action == nil)
        let two = DictationWordsCopy.learnFailedNotice(word: "Niamh", count: 2, error: DictationWordError.listFull)
        #expect(two.title == "Couldn't learn 2 words")
    }

    @Test func anUndoThatFailedSaysSo() {
        let notice = DictationWordsCopy.undoFailedNotice(StoreError.notImplemented("x"))
        #expect(notice.title == "Couldn't undo")
        #expect(notice.detail == "Couldn't save the word list. Try again.")
        #expect(notice.tone == .problem)
        #expect(notice.action == nil)
    }

    // MARK: Undo plan

    /// Fixes are undone newest first, so a word the batch added is looked at after the forms learned on it since; each
    /// keeps what the store wrote for it (the pushed-out forms with their times, and the fix's time).
    @Test func undoReversesSeveralFixesNewestFirst() {
        let pushedOut = [LearnedAlias(text: "Nieve", learnedAt: Self.fixedAt.addingTimeInterval(-3600))]
        let added = Self.learned("Neave", "Niamh", added: true, alias: "Neave")
        let listed = Self.learned("Keeva", "Caoimhe", word: Self.caoimhe, alias: "Keeva", at: Self.fixedAt.addingTimeInterval(1))
        let full = Self.learned("Neve", "Niamh", alias: "Neve", dropped: pushedOut, at: Self.fixedAt.addingTimeInterval(2))
        #expect(LearnedFixUndo.plan([added, listed, full]) == [full.result, listed.result, added.result])
    }

    @Test func aFixThatChangedNothingHasNothingToUndo() {
        #expect(LearnedFixUndo.plan([Self.learned("Neave", "Niamh")]).isEmpty)
        let added = Self.learned("x", "Niamh", added: true)
        #expect(LearnedFixUndo.plan([Self.learned("Neave", "Niamh"), added]) == [added.result])
    }

    // MARK: Settings rows and refusals

    @Test func rowsShowTheHeardFormsQuietly() {
        #expect(DictationWordsCopy.heardAs([]) == nil)
        #expect(DictationWordsCopy.heardAs(["Neave"]) == "heard as Neave")
        #expect(DictationWordsCopy.heardAs(["Neave", "Neve"]) == "heard as Neave, Neve")
        let word = DictationWordItem(id: Self.niamh, text: "Niamh", aliases: ["Neave", "Neve"])
        #expect(DictationWordsCopy.rowAccessibilityLabel(word) == "Niamh, heard as Neave, Neve")
        #expect(DictationWordsCopy.rowAccessibilityLabel(DictationWordItem(id: Self.caoimhe, text: "Caoimhe", aliases: []))
                == "Caoimhe")
    }

    @Test func refusalsAreInPlainWords() {
        #expect(DictationWordsCopy.message(for: DictationWordError.empty) == "Type a word first.")
        #expect(DictationWordsCopy.message(for: DictationWordError.multipleLines) == "A word must fit on one line.")
        #expect(DictationWordsCopy.message(for: DictationWordError.tooLong) == "Words can be up to 40 characters.")
        #expect(DictationWordsCopy.message(for: DictationWordError.listFull)
                == "The list is full (300 words). Delete a word to add another.")
        #expect(DictationWordsCopy.message(for: StoreError.notImplemented("x")) == "Couldn't save the word list. Try again.")
    }
}
