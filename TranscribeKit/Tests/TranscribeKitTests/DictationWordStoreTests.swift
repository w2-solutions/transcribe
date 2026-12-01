import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The dictation word list in the library (schema V6): identity, limits, adding, deleting, learning a fix, undoing it
/// and the engine's projection.
@Suite("Dictation words: store")
@MainActor
struct DictationWordStoreTests {
    let container: ModelContainer
    let clock = TestClock()
    let store: LibraryStore
    let root: URL

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true, url: nil)
        root = FileManager.default.temporaryDirectory.appendingPathComponent("words-\(UUID().uuidString)", isDirectory: true)
        store = LibraryStore(context: container.mainContext, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                             clock: clock.appClock, localChannel: CaptureChannel.mac)
    }

    func word(_ text: String) throws -> DictationWord? {
        let id = DictationWordRules.id(forKey: DictationWordRules.key(text))
        return try container.mainContext.fetch(FetchDescriptor<DictationWord>()).first { $0.id == id }
    }

    // MARK: Identity

    @Test func keyTrimsCollapsesSpacesAndFoldsCaseButKeepsDiacritics() {
        #expect(DictationWordRules.key("  Test \t  Flight ") == "test flight")
        #expect(DictationWordRules.key("SINÉAD") == DictationWordRules.key("sinéad"))
        #expect(DictationWordRules.key("Sinéad") != DictationWordRules.key("Sinead"))
        // A decomposed accent (e + U+0301) is the same word as the precomposed one, byte for byte (Swift's `==`
        // already treats them as equal, but the record id hashes the bytes).
        let decomposed = DictationWordRules.key("Sine\u{301}ad"), precomposed = DictationWordRules.key("Sin\u{E9}ad")
        #expect(Array(decomposed.utf8) == Array(precomposed.utf8))
        #expect(DictationWordRules.id(forKey: decomposed) == DictationWordRules.id(forKey: precomposed))
        // Full folding, the same in every locale.
        #expect(DictationWordRules.key("STRASSE") == DictationWordRules.key("Straße"))
        #expect(DictationWordRules.key("ISTANBUL") == "istanbul")
    }

    @Test func idIsDerivedFromTheKeySoEveryDeviceGetsTheSameRecord() {
        let id = DictationWordRules.id(forKey: DictationWordRules.key("Niamh"))
        #expect(id == DictationWordRules.id(forKey: DictationWordRules.key("  NIAMH ")))
        #expect(id != DictationWordRules.id(forKey: DictationWordRules.key("Neve")))
        // Pinned: a change here would split every synced word into two records.
        #expect(id.uuidString == Self.niamhID)
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        #expect(bytes[6] >> 4 == 8 && bytes[8] >> 6 == 0b10)
    }

    /// The id of "Niamh" (key "niamh"), worked out outside the code: SHA-256 of
    /// "ai.w2solutions.transcribe.dictation-word:niamh" is fbf060a800a327114af3827dccff8640…; its first 16 bytes with
    /// byte 6 set to version 8 (0x27 → 0x87) and byte 8 to the RFC 9562 variant (0x4a → 0x8a).
    static let niamhID = "FBF060A8-00A3-8711-8AF3-827DCCFF8640"

    // MARK: Adding and deleting

    @Test func addTrimsAndRefusesEmptyMultiLineAndOverLongWords() throws {
        let added = try store.addDictationWord("  Niamh \n")
        #expect(added.text == "Niamh" && added.aliases.isEmpty)
        #expect(added.id == DictationWordRules.id(forKey: "niamh"))
        #expect(throws: DictationWordError.empty) { try store.addDictationWord("  \n ") }
        #expect(throws: DictationWordError.multipleLines) { try store.addDictationWord("Niamh\nSinéad") }
        #expect(throws: DictationWordError.tooLong) { try store.addDictationWord(String(repeating: "a", count: DictationWordRules.maxLength + 1)) }
        // Exactly the limit is allowed, counted in characters (an accented letter is one).
        let longest = String(repeating: "é", count: DictationWordRules.maxLength)
        #expect(try store.addDictationWord(longest).text == longest)
        #expect(try store.dictationWords().count == 2)
    }

    @Test func addingAWordAlreadyListedChangesNothing() throws {
        let first = try store.addDictationWord("TestFlight")
        clock.advance(60)
        let again = try store.addDictationWord("testflight")
        #expect(again == first && again.text == "TestFlight")
        let stored = try #require(try word("TestFlight"))
        #expect(stored.createdAt == Seeds.Dates.d && stored.editedAt == Seeds.Dates.d)
        #expect(try store.dictationWords().count == 1)
    }

    @Test func listIsSortedForDisplayCaseInsensitively() throws {
        for text in ["zoë", "Niamh", "TestFlight", "aoife", "Claude Code"] { try store.addDictationWord(text) }
        #expect(try store.dictationWords().map(\.text) == ["aoife", "Claude Code", "Niamh", "TestFlight", "zoë"])
    }

    @Test func aFullListRefusesANewWordButStillFindsAListedOne() throws {
        for i in 0..<DictationWordRules.maxWords { try store.addDictationWord("word\(i)") }
        #expect(throws: DictationWordError.listFull) { try store.addDictationWord("Niamh") }
        #expect(try store.addDictationWord("WORD7").text == "word7")
        #expect(try store.dictationWords().count == DictationWordRules.maxWords)
    }

    @Test func deleteRemovesTheWordAndIgnoresOneAlreadyGone() throws {
        let niamh = try store.addDictationWord("Niamh")
        try store.addDictationWord("Sinéad")
        try store.deleteDictationWord(id: niamh.id)
        try store.deleteDictationWord(id: niamh.id)
        #expect(try store.dictationWords().map(\.text) == ["Sinéad"])
    }

    // MARK: Learning a fix

    @Test func learningAFixAddsTheWordThenTheHeardFormAsAnAlias() throws {
        let fix = try store.learnDictationFix(heard: " Neve ", meant: "Niamh")
        #expect(fix == LearnedFix(wordID: DictationWordRules.id(forKey: "niamh"), addedWord: true, learnedAlias: "Neve",
                                  droppedAliases: [], learnedAt: Seeds.Dates.d))
        clock.advance(60)
        let second = try store.learnDictationFix(heard: "Neeve", meant: "niamh")
        #expect(second.addedWord == false && second.learnedAlias == "Neeve")
        #expect(try store.dictationWords() == [DictationWordItem(id: fix.wordID, text: "Niamh", aliases: ["Neve", "Neeve"])])
        let stored = try #require(try word("Niamh"))
        #expect(stored.learnedAliases == [LearnedAlias(text: "Neve", learnedAt: Seeds.Dates.d),
                                          LearnedAlias(text: "Neeve", learnedAt: Seeds.Dates.d.addingTimeInterval(60))])
    }

    @Test func learningSkipsTheWordsOwnSpellingAndAFormAlreadyKnown() throws {
        try store.learnDictationFix(heard: "Neve", meant: "Niamh")
        let sameWord = try store.learnDictationFix(heard: "NIAMH", meant: "Niamh")
        let known = try store.learnDictationFix(heard: "neve", meant: "Niamh")
        #expect(sameWord.learnedAlias == nil && !sameWord.addedWord)
        #expect(known.learnedAlias == nil && known.droppedAliases.isEmpty)
        #expect(try store.dictationWords().first?.aliases == ["Neve"])
    }

    /// Aliases are single heard words: a fix from two heard words still lists the word but learns no alias.
    @Test func aHeardFormThatIsNotOneWordAddsTheWordWithoutAnAlias() throws {
        let fix = try store.learnDictationFix(heard: "Nee of", meant: "Niamh")
        #expect(fix.addedWord && fix.learnedAlias == nil)
        let tooLong = try store.learnDictationFix(heard: String(repeating: "x", count: DictationWordRules.maxLength + 1), meant: "Niamh")
        #expect(tooLong.learnedAlias == nil)
        #expect(try store.dictationWords() == [DictationWordItem(id: fix.wordID, text: "Niamh", aliases: [])])
        #expect(throws: DictationWordError.empty) { try store.learnDictationFix(heard: "Neve", meant: " ") }
        #expect(throws: DictationWordError.tooLong) {
            try store.learnDictationFix(heard: "Neve", meant: String(repeating: "y", count: DictationWordRules.maxLength + 1))
        }
    }

    @Test func learningANinthAliasDropsTheOldest() throws {
        let heard = (1...DictationWordRules.maxAliasesPerWord + 1).map { "Heard\($0)" }
        var last: LearnedFix?
        for h in heard {
            last = try store.learnDictationFix(heard: h, meant: "Niamh")
            clock.advance(1)
        }
        #expect(last?.learnedAlias == "Heard9" && last?.droppedAliases == [LearnedAlias(text: "Heard1", learnedAt: Seeds.Dates.d)])
        #expect(try store.dictationWords().first?.aliases == Array(heard.dropFirst()))
    }

    /// The clock is read once per fix: the word it adds and the form it learns carry the same time, which is the fix's
    /// (`learnedAt`), so Undo can tell the word is unchanged. A clock that moves on every read shows it.
    @Test func aFixThatAddsAWordAndLearnsItsFormUsesOneTime() throws {
        let ticks = Mutex(Seeds.Dates.d)
        let ticking = LibraryStore(context: container.mainContext, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                                   clock: AppClock { ticks.withLock { $0 = $0.addingTimeInterval(0.25); return $0 } },
                                   localChannel: CaptureChannel.mac)
        let fix = try ticking.learnDictationFix(heard: "Neve", meant: "Niamh")
        let stored = try #require(try word("Niamh"))
        #expect(stored.createdAt == fix.learnedAt && stored.editedAt == fix.learnedAt)
        #expect(stored.learnedAliases == [LearnedAlias(text: "Neve", learnedAt: fix.learnedAt)])
    }

    @Test func aFullListRefusesAFixForANewWordButStillLearnsForAListedOne() throws {
        for i in 0..<DictationWordRules.maxWords { try store.addDictationWord("word\(i)") }
        #expect(throws: DictationWordError.listFull) { try store.learnDictationFix(heard: "Neve", meant: "Niamh") }
        #expect(try word("Niamh") == nil)
        let listed = try store.learnDictationFix(heard: "wurd", meant: "word3")
        #expect(listed.learnedAlias == "wurd" && !listed.addedWord)
        #expect(try store.dictationWords().count == DictationWordRules.maxWords)
    }

    // MARK: Undo (`undoLearnedFix`)

    /// Eight forms learned a second apart, then a ninth that pushes out the first.
    func niamhWithAPushedOutForm() throws -> (fix: LearnedFix, before: [LearnedAlias]) {
        for i in 1...DictationWordRules.maxAliasesPerWord {
            try store.learnDictationFix(heard: "Heard\(i)", meant: "Niamh")
            clock.advance(1)
        }
        let before = try #require(try word("Niamh")).learnedAliases
        let fix = try store.learnDictationFix(heard: "Heard9", meant: "Niamh")
        #expect(fix.droppedAliases == [before[0]])
        clock.advance(1)
        return (fix, before)
    }

    /// Step 4: a word the fix added, unchanged since, is deleted, with or without a learned form.
    @Test func undoDeletesAWordTheFixAddedWhenNothingChangedSince() throws {
        let fix = try store.learnDictationFix(heard: "Neve", meant: "Niamh")
        clock.advance(1)
        try store.undoLearnedFix(fix)
        #expect(try store.dictationWords().isEmpty)

        let noForm = try store.learnDictationFix(heard: "Nee of", meant: "Caoimhe")
        #expect(noForm.addedWord && noForm.learnedAlias == nil)
        try store.undoLearnedFix(noForm)
        #expect(try store.dictationWords().isEmpty)
    }

    /// Step 1: Undo never adds a word back, whether the fix added the word or pushed out one of its forms.
    @Test func undoNeverAddsBackAWordDeletedSinceTheFix() throws {
        let added = try store.learnDictationFix(heard: "Keeva", meant: "Caoimhe")
        let (pushedOut, _) = try niamhWithAPushedOutForm()
        try store.deleteDictationWord(id: added.wordID)
        try store.deleteDictationWord(id: pushedOut.wordID)
        try store.undoLearnedFix(added)
        try store.undoLearnedFix(pushedOut)
        #expect(try store.dictationWords().isEmpty)
    }

    /// Step 2: the learned form goes only while the word still has it with the fix's time. A merge keeps the earliest
    /// copy of each form, so one another Mac learned earlier carries that Mac's time and stays.
    @Test func undoRemovesTheLearnedFormOnlyWhileItKeepsTheFixsTime() throws {
        try store.addDictationWord("Niamh")
        clock.advance(60)
        let fix = try store.learnDictationFix(heard: "Neve", meant: "Niamh")
        clock.advance(1)
        try store.learnDictationFix(heard: "Neeve", meant: "Niamh")
        try store.undoLearnedFix(fix)
        #expect(try store.dictationWords().first?.aliases == ["Neeve"])

        let again = try store.learnDictationFix(heard: "neve", meant: "Niamh")
        let stored = try #require(try word("Niamh"))
        let earlier = LearnedAlias(text: "Neve", learnedAt: again.learnedAt.addingTimeInterval(-3600))
        stored.learnedAliases = [earlier] + stored.learnedAliases.filter { $0.text == "Neeve" }
        try container.mainContext.save()
        try store.undoLearnedFix(again)
        #expect(try #require(try word("Niamh")).learnedAliases.contains(earlier))
    }

    /// Step 3: a pushed-out form comes back in its old place with its own time, so the word is exactly as it was.
    @Test func undoPutsBackAPushedOutFormInItsPlace() throws {
        let (fix, before) = try niamhWithAPushedOutForm()
        try store.undoLearnedFix(fix)
        #expect(try #require(try word("Niamh")).learnedAliases == before)
    }

    /// Step 3: a pushed-out form the word has again (learned anew since) is not put back a second time.
    @Test func undoNeverDuplicatesAPushedOutFormLearnedAgain() throws {
        let (fix, before) = try niamhWithAPushedOutForm()
        let relearned = try store.learnDictationFix(heard: "heard1", meant: "Niamh")
        #expect(relearned.learnedAlias == "heard1")
        try store.undoLearnedFix(fix)
        let aliases = try #require(try word("Niamh")).learnedAliases
        #expect(aliases.map { DictationWordRules.key($0.text) }.filter { $0 == "heard1" }.count == 1)
        #expect(aliases.last == LearnedAlias(text: "heard1", learnedAt: relearned.learnedAt))
        #expect(!aliases.contains(before[0]))
    }

    /// Step 4: a word the fix added stays once a merge gave it an older `createdAt` (another Mac's earlier copy), or
    /// left it a form the fix did not learn.
    @Test func undoKeepsAWordTheFixAddedOnceItChanged() throws {
        let fix = try store.learnDictationFix(heard: "Neve", meant: "Niamh")
        let stored = try #require(try word("Niamh"))
        stored.createdAt = fix.learnedAt.addingTimeInterval(-3600)
        try container.mainContext.save()
        try store.undoLearnedFix(fix)
        #expect(try store.dictationWords() == [DictationWordItem(id: fix.wordID, text: "Niamh", aliases: [])])

        let other = try store.learnDictationFix(heard: "Keeva", meant: "Caoimhe")
        let caoimhe = try #require(try word("Caoimhe"))
        caoimhe.learnedAliases += [LearnedAlias(text: "Kiva", learnedAt: other.learnedAt.addingTimeInterval(-60))]
        try container.mainContext.save()
        try store.undoLearnedFix(other)
        #expect(try word("Caoimhe")?.aliases == ["Kiva"])
    }

    /// The times are compared to the millisecond, the precision sync stores: a word and a form read back from a record
    /// (rounded) still count as unchanged.
    @Test func undoComparesTimesToTheMillisecond() throws {
        clock.set(Seeds.Dates.d.addingTimeInterval(0.000_4))
        let fix = try store.learnDictationFix(heard: "Neve", meant: "Niamh")
        let stored = try #require(try word("Niamh"))
        let rounded = SyncValue.dateFrom(millis: SyncValue.millis(fix.learnedAt))
        #expect(rounded != fix.learnedAt)
        stored.createdAt = rounded
        stored.learnedAliases = [LearnedAlias(text: "Neve", learnedAt: rounded)]
        try container.mainContext.save()
        try store.undoLearnedFix(fix)
        #expect(try store.dictationWords().isEmpty)
    }

    // MARK: The engine's projection

    @Test func vocabularyProjectsEveryWordWithItsAliasesOldestFirst() throws {
        try store.learnDictationFix(heard: "Neve", meant: "Niamh")
        clock.advance(1)
        try store.learnDictationFix(heard: "Neeve", meant: "Niamh")
        try store.addDictationWord("TestFlight")
        #expect(try store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neve", "Neeve"]),
                                                    VocabularyTerm(text: "TestFlight")])
    }

    /// The parallel arrays are read through `learnedAliases`: a missing time reads as the word's creation.
    @Test func learnedAliasesToleratesAMissingTime() throws {
        try store.addDictationWord("Niamh")
        let stored = try #require(try word("Niamh"))
        stored.aliases = ["Neve", "Neeve"]
        stored.aliasLearnedAt = [Seeds.Dates.c]
        #expect(stored.learnedAliases == [LearnedAlias(text: "Neve", learnedAt: Seeds.Dates.c),
                                          LearnedAlias(text: "Neeve", learnedAt: stored.createdAt)])
    }
}
