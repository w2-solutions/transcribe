import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

// Review probes for the dictation word list (review of feat/dictation-words at 0281482). Each test states a rule the
// branch's rule files promise and fails on the code as reviewed, except the arms marked as controls, which pass now
// and show the probe tells the two cases apart. They are meant to be picked onto the branch with the fix that makes
// them pass.

extension SyncSuites {
    /// Undo and deletes of dictation words across two Macs (B and C) sharing one iCloud library.
    @Suite("Review probes: dictation words across Macs")
    @MainActor
    struct DictationWordReviewSyncProbes {
        static let niamh = DictationWordRules.id(forKey: "niamh")

        /// When C's copy of the word stands, relative to the fix and its Undo.
        enum Timing: String, CaseIterable, CustomTestStringConvertible {
            /// Control: C fetched B's word before the fix, so the fix only teaches it a form.
            case fetchedBeforeFix
            /// The add goes out before Undo (the 1 s debounce ends inside the 4 s notice) and merges with B's record.
            case sentBeforeUndo
            /// C is offline: the add never went out, its state row is fresh (never acknowledged by the server).
            case offline
            var testDescription: String { rawValue }
        }

        /// The usual two devices plus C, a second Mac, all settled.
        func threeDevices() async throws -> (t: TwoDevices, c: FakeDevice) {
            let t = try await TwoDevices.make()
            let c = try FakeDevice("C", cloud: t.cloud, channel: CaptureChannel.mac, clock: t.a.clock)
            await c.sync.enable()
            await settle([t.a, t.b, c])
            return (t, c)
        }

        func word(_ d: FakeDevice, _ id: UUID) -> DictationWord? {
            (try? d.context.fetch(FetchDescriptor<DictationWord>()))?.first { $0.id == id }
        }

        /// Rule: Undo never deletes a word the user had before the fix. B has had "Niamh" for an hour, with a form it
        /// learned, and it is in iCloud. C has not fetched since (asleep, offline, a missed push, or a Mac whose
        /// one-off replay failed and waits for the next launch). C's user fixes "Neave" to "Niamh"; C's list lacks the
        /// word, so the fix "adds" it, and Undo deletes the record, which is B's word: it goes from every device, with
        /// the form B learned.
        @Test(arguments: Timing.allCases)
        func undoNeverDeletesAWordAnotherMacAlreadyHad(_ timing: Timing) async throws {
            let (t, c) = try await threeDevices()
            defer { t.cleanup(); c.cleanup() }
            try t.b.store.learnDictationFix(heard: "Neve", meant: "Niamh")
            await t.b.sync.syncNow()
            if timing == .fetchedBeforeFix { await c.sync.syncNow() }
            t.a.clock.advance(3600)

            let list = DictationWordList(store: c.store)
            let fix = DictationFix(heard: "Neave", meant: "Niamh", isExistingWord: timing == .fetchedBeforeFix)
            #expect(list.learn([fix])?.action == .undoLearnedWords)
            await c.sync.flushAndEnqueue()
            if timing == .sentBeforeUndo {
                try await c.transport.sendChanges()
                // The merge already shows B's form on C when the user clicks Undo.
                #expect(try c.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neve", "Neave"])])
            }
            #expect(list.undoLastLearning() == nil)
            await c.sync.flushAndEnqueue()
            await settle([t.a, t.b, c])

            let onB = try t.b.store.dictationVocabulary()
            #expect(onB == [VocabularyTerm(text: "Niamh", aliases: ["Neve"])], "B's word after C's Undo: \(onB)")
        }

        /// Rule: Undo never removes a misheard form the word already had before the fix. Both Macs list "Niamh". B
        /// learns "Neve" for it and syncs; an hour later C, which has not fetched, learns the same "Neve" and its send
        /// merges with B's record (one "Neve", B's earlier one). C's Undo then removes "Neve" from the word
        /// everywhere, including the form B learned an hour before C's fix.
        @Test func undoNeverRemovesAFormAnotherMacLearnedBeforeTheFix() async throws {
            let (t, c) = try await threeDevices()
            defer { t.cleanup(); c.cleanup() }
            try t.b.store.addDictationWord("Niamh")
            await settle([t.a, t.b, c])
            #expect(word(c, Self.niamh) != nil)

            try t.b.store.learnDictationFix(heard: "Neve", meant: "Niamh")
            await t.b.sync.syncNow()
            t.a.clock.advance(3600)

            let list = DictationWordList(store: c.store)
            #expect(list.learn([DictationFix(heard: "Neve", meant: "Niamh", isExistingWord: true)])?.action == .undoLearnedWords)
            await c.sync.flushAndEnqueue()
            try await c.transport.sendChanges()
            #expect(try c.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neve"])])
            #expect(list.undoLastLearning() == nil)
            await settle([t.a, t.b, c])

            let onB = try t.b.store.dictationVocabulary()
            #expect(onB == [VocabularyTerm(text: "Niamh", aliases: ["Neve"])], "B's word after C's Undo: \(onB)")
        }

        /// Rule: deleting a word deletes it everywhere, which is the delete's reach, not a ban on adding the word later.
        /// B adds "Niamh" and deletes it again (a fix and its Undo do exactly this) while C is asleep. An hour later C,
        /// which never saw that record, adds "Niamh" itself. Because the record name is derived from the word, C's
        /// next fetch reads B's older tombstone as a delete of C's new word, and the word C's user just added is gone
        /// from every device. (A random-id entity added on C would not be touched.) Control `cFetchedFirst`: C fetched
        /// the delete before adding, and its word stays.
        @Test(arguments: [false, true])
        func aWordAddedLaterSurvivesAnOlderDeleteFromAnotherMac(cFetchedFirst: Bool) async throws {
            let (t, c) = try await threeDevices()
            defer { t.cleanup(); c.cleanup() }
            try t.b.store.addDictationWord("Niamh")
            await t.b.sync.syncNow()
            try t.b.store.deleteDictationWord(id: Self.niamh)
            await t.b.sync.syncNow()
            #expect(await t.cloud.records(account: SyncDictationWordTests.account).keys.contains { $0.hasPrefix("dw.") } == false)
            if cFetchedFirst { await c.sync.syncNow() }
            t.a.clock.advance(3600)

            try c.store.addDictationWord("Niamh")
            await settle([t.a, t.b, c])

            #expect(word(c, Self.niamh) != nil, "the word C added after B's delete was deleted")
            #expect(word(t.b, Self.niamh) != nil)
        }
    }
}

/// Undo of a learned fix on one Mac, over a real in-memory library.
@Suite("Review probes: dictation word Undo")
@MainActor
struct DictationWordReviewUndoProbes {
    let container: ModelContainer
    let store: LibraryStore
    let list: DictationWordList
    let clock = TestClock()

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wordlist-probe-\(UUID().uuidString)",
                                                                                  isDirectory: true)
        store = LibraryStore(context: container.mainContext, paths: AppPaths(root: root),
                             deviceIdentity: FixedDeviceIdentity("mac"), clock: clock.appClock,
                             localChannel: CaptureChannel.mac)
        list = DictationWordList(store: store)
    }

    static let eight = ["Neev", "Neeve", "Nieve", "Neave", "Neiv", "Neve", "Nive", "Neef"]

    /// Rule: delete wins over a fix, and a deleted word stays deleted everywhere. A fix pushes out the oldest of eight
    /// forms; before Undo the word is deleted (in Settings, or by a delete from another Mac). Undo's step that learns
    /// the pushed-out form again goes through `learnDictationFix`, which adds the word back, so the delete is undone
    /// and the re-created word syncs to every device.
    @Test func undoNeverBringsBackAWordDeletedSinceTheFix() throws {
        for heard in Self.eight { try store.learnDictationFix(heard: heard, meant: "Niamh") }
        #expect(list.learn([DictationFix(heard: "Nayve", meant: "Niamh", isExistingWord: true)])?.action == .undoLearnedWords)
        let id = try #require(try store.dictationWords().first?.id)
        try store.deleteDictationWord(id: id)

        _ = list.undoLastLearning()
        let words = try store.dictationVocabulary()
        #expect(words.isEmpty, "Undo re-created the deleted word: \(words)")
    }

    /// Rule: Undo never removes a misheard form the word had before the fix. Sync keeps a record with more forms than
    /// this build's cap as it came (`remoteApply`, "a build with a higher cap"); here a word with nine. One fix drops
    /// the two oldest to get back to eight; Undo removes the new form and learns the two again one at a time, and the
    /// second of those pushes out a third form the word had before the fix.
    @Test func undoKeepsEveryFormOfAWordThatCameOverTheCap() throws {
        try store.addDictationWord("Niamh")
        let nine = Self.eight + ["Nayv"]
        let word = try #require(try container.mainContext.fetch(FetchDescriptor<DictationWord>()).first)
        word.learnedAliases = nine.enumerated().map { i, text in
            LearnedAlias(text: text, learnedAt: clock.date.addingTimeInterval(Double(i)))
        }
        try container.mainContext.save()
        clock.advance(60)

        #expect(list.learn([DictationFix(heard: "Nayve", meant: "Niamh", isExistingWord: true)])?.action == .undoLearnedWords)
        #expect(list.undoLastLearning() == nil)
        let aliases = try #require(try store.dictationWords().first?.aliases)
        #expect(Set(aliases) == Set(nine), "lost: \(Set(nine).subtracting(aliases).sorted())")
    }
}
