import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// `DictationWordList` over a real in-memory library: what Settings → Shortcuts lists, adds and deletes, what the
/// correction panel learns and how its Undo puts the store back, and the list dictation reads.
@Suite("Dictation words: the list the Mac shows and teaches")
@MainActor
struct DictationWordListTests {
    let container: ModelContainer
    let store: LibraryStore
    let list: DictationWordList
    let clock = TestClock()

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wordlist-\(UUID().uuidString)",
                                                                                  isDirectory: true)
        store = LibraryStore(context: container.mainContext, paths: AppPaths(root: root),
                             deviceIdentity: FixedDeviceIdentity("mac"), clock: clock.appClock,
                             localChannel: CaptureChannel.mac)
        list = DictationWordList(store: store)
    }

    static let dictated = "Let's ask Neave about the launch."
    static let corrected = "Let's ask Niamh about the launch."

    func texts() -> [String] { list.words.map(\.text) }

    // MARK: Settings

    @Test func addingAWordListsItAndRefusalsComeBackInPlainWords() {
        #expect(list.add("Niamh") == nil)
        #expect(texts() == ["Niamh"])
        #expect(list.add("  niamh ") == nil, "a word already listed is no error")
        #expect(texts() == ["Niamh"])
        #expect(list.add("   ") == "Type a word first.")
        #expect(list.add("Niamh\nCaoimhe") == "A word must fit on one line.")
        #expect(list.add(String(repeating: "a", count: DictationWordRules.maxLength + 1))
                == "Words can be up to 40 characters.")
        #expect(texts() == ["Niamh"])
    }

    @Test func reloadShowsWhatTheStoreHolds() throws {
        try store.addDictationWord("Caoimhe")
        #expect(list.words.isEmpty)
        list.reload()
        #expect(texts() == ["Caoimhe"])
    }

    @Test func deletingAWordRemovesIt() throws {
        _ = list.add("Niamh")
        _ = list.add("Caoimhe")
        let niamh = try #require(list.words.first { $0.text == "Niamh" })
        list.delete(id: niamh.id)
        #expect(texts() == ["Caoimhe"])
    }

    // MARK: Dictation's list

    @Test func vocabularyIsTheStoresList() throws {
        try store.addDictationWord("Niamh")
        try store.learnDictationFix(heard: "Neave", meant: "Niamh")
        #expect(list.vocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neave"])])
    }

    /// Dictation never fails because of the list: a store that cannot read it gives no terms.
    @Test func vocabularyIsEmptyWhenTheStoreFails() {
        let failing = DictationWordList(store: NamingSpyStore(context: container.mainContext))
        #expect(failing.vocabulary().isEmpty)
        failing.reload()
        #expect(failing.words.isEmpty)
    }

    // MARK: Learning

    @Test func theFixesComeFromTheCorrectionAndTheCurrentList() throws {
        #expect(list.fixes(dictated: Self.dictated, corrected: Self.corrected)
                == [DictationFix(heard: "Neave", meant: "Niamh", isExistingWord: false)])
        try store.addDictationWord("Niamh")
        #expect(list.fixes(dictated: Self.dictated, corrected: Self.corrected)
                == [DictationFix(heard: "Neave", meant: "Niamh", isExistingWord: true)])
        // A heard word that is itself listed is never a misheard form.
        try store.addDictationWord("Neave")
        #expect(list.fixes(dictated: Self.dictated, corrected: Self.corrected).isEmpty)
    }

    @Test func learningANewWordListsItAndUndoDeletesIt() throws {
        let fixes = list.fixes(dictated: Self.dictated, corrected: Self.corrected)
        let notice = try #require(list.learn(fixes))
        #expect(notice.title == "Learned Niamh (heard as Neave)")
        #expect(notice.action == .undoLearnedWords)
        #expect(list.words == [DictationWordItem(id: list.words[0].id, text: "Niamh", aliases: ["Neave"])])

        #expect(list.undoLastLearning() == nil)
        #expect(list.words.isEmpty)
        #expect(try store.dictationWords().isEmpty)
    }

    @Test func undoOnAListedWordRemovesOnlyTheHeardForm() throws {
        try store.addDictationWord("Niamh")
        list.reload()
        #expect(list.learn(list.fixes(dictated: Self.dictated, corrected: Self.corrected)) != nil)
        #expect(list.words.map(\.aliases) == [["Neave"]])

        #expect(list.undoLastLearning() == nil)
        #expect(list.words.map(\.text) == ["Niamh"])
        #expect(list.words.map(\.aliases) == [[]])
    }

    static let eightForms = ["Neev", "Neeve", "Nieve", "Neave", "Neiv", "Neve", "Nive", "Neef"]

    /// A ninth heard form pushes out the oldest; Undo removes the new one and puts the pushed-out one back in its old
    /// place, so the word is as it was.
    @Test func undoBringsBackAHeardFormTheFixPushedOut() throws {
        let old = Self.eightForms
        for heard in old { try store.learnDictationFix(heard: heard, meant: "Niamh") }
        #expect(try store.dictationWords().first?.aliases == old)

        #expect(list.learn([DictationFix(heard: "Nayve", meant: "Niamh", isExistingWord: true)]) != nil)
        #expect(list.words.first?.aliases == Array(old.dropFirst()) + ["Nayve"])

        #expect(list.undoLastLearning() == nil)
        #expect(list.words.first?.aliases == old)
    }

    /// Delete wins over a fix, and a deleted word stays deleted everywhere: a fix pushes out the oldest of eight forms,
    /// the word is deleted before Undo (in Settings, or by a delete from another Mac), and Undo does not add it back.
    @Test func undoNeverBringsBackAWordDeletedSinceTheFix() throws {
        for heard in Self.eightForms { try store.learnDictationFix(heard: heard, meant: "Niamh") }
        #expect(list.learn([DictationFix(heard: "Nayve", meant: "Niamh", isExistingWord: true)])?.action == .undoLearnedWords)
        let id = try #require(try store.dictationWords().first?.id)
        try store.deleteDictationWord(id: id)

        #expect(list.undoLastLearning() == nil)
        let words = try store.dictationVocabulary()
        #expect(words.isEmpty, "Undo re-created the deleted word: \(words)")
    }

    /// Undo never removes a form the word had before the fix. Sync keeps a record with more forms than this build's
    /// cap as it came (`remoteApply`, "a build with a higher cap"); here a word with nine. One fix drops the two oldest
    /// to get back to eight, and Undo puts both back, past the cap.
    @Test func undoKeepsEveryFormOfAWordThatCameOverTheCap() throws {
        try store.addDictationWord("Niamh")
        let nine = Self.eightForms + ["Nayv"]
        let word = try #require(try container.mainContext.fetch(FetchDescriptor<DictationWord>()).first)
        word.learnedAliases = nine.enumerated().map { i, text in
            LearnedAlias(text: text, learnedAt: clock.date.addingTimeInterval(Double(i)))
        }
        try container.mainContext.save()
        clock.advance(60)

        #expect(list.learn([DictationFix(heard: "Nayve", meant: "Niamh", isExistingWord: true)])?.action == .undoLearnedWords)
        #expect(list.words.first?.aliases == Array(nine.dropFirst(2)) + ["Nayve"])
        #expect(list.undoLastLearning() == nil)
        #expect(list.words.first?.aliases == nine)
    }

    @Test func undoIsUsedOnce() throws {
        #expect(list.learn(list.fixes(dictated: Self.dictated, corrected: Self.corrected)) != nil)
        #expect(list.undoLastLearning() == nil)
        try store.addDictationWord("Niamh")
        #expect(list.undoLastLearning() == nil)
        #expect(try store.dictationWords().map(\.text) == ["Niamh"], "a second Undo changes nothing")
    }

    @Test func aFixTheStoreRefusesIsReportedWithoutAnUndo() throws {
        let failing = DictationWordList(store: NamingSpyStore(context: container.mainContext))
        let notice = try #require(failing.learn([DictationFix(heard: "Neave", meant: "Niamh", isExistingWord: false)]))
        #expect(notice.title == "Couldn't learn Niamh")
        #expect(notice.tone == .problem)
        #expect(notice.action == nil)
    }

    // MARK: The next dictation

    /// The wiring the Mac app uses (`MacShortcuts`): the controller's provider reads this list when transcription
    /// starts, so a fix learned after one dictation comes out of the next (the fake engine applies the heard form).
    @Test func aLearnedFixComesOutOfTheNextDictation() async throws {
        let r = try await DictationRig(wordList: true)
        defer { r.cleanup() }
        let words = DictationWordList(store: r.h.store)
        r.words.provider = { words.vocabulary() }
        let sentence = FakeScript.dictationSentence
        #expect(await r.pressAndListen())
        r.controller.handle(.holdReleased)
        #expect(await r.settled())
        #expect(r.output.delivered.map(\.text) == [sentence])

        let corrected = "Let's Maeve the stand-up to ten tomorrow."
        let fixes = words.fixes(dictated: sentence, corrected: corrected)
        #expect(fixes == [DictationFix(heard: "move", meant: "Maeve", isExistingWord: false)])
        #expect(words.learn(fixes)?.title == "Learned Maeve (heard as move)")

        #expect(await r.pressAndListen())
        r.controller.handle(.holdReleased)
        #expect(await r.settled())
        #expect(r.output.delivered.map(\.text) == [sentence, corrected])
    }
}
