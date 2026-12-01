import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// Dictation words sync as `DictationWord` records named after the word's key (`dw.<id>`), so the same word added
    /// on two devices is one record: its aliases are united and the spelling added last shows.
    @Suite("Sync: dictation words")
    @MainActor
    struct SyncDictationWordTests {
        static let account = "account-1"
        static let niamh = DictationWordRules.id(forKey: "niamh")

        /// The word records the cloud holds, by record name.
        func cloudWords(_ cloud: FakeCloud) async -> [String: [String: SyncValue]] {
            await cloud.records(account: Self.account).filter { $0.key.hasPrefix("dw.") }
        }

        func word(_ d: FakeDevice, _ id: UUID) -> DictationWord? {
            (try? d.context.fetch(FetchDescriptor<DictationWord>()))?.first { $0.id == id }
        }

        @Test func aWordAndItsAliasesReachTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let fix = try t.a.store.learnDictationFix(heard: "Neve", meant: "Niamh")
            t.a.clock.advance(5)
            try t.a.store.learnDictationFix(heard: "Nieve", meant: "Niamh")
            await t.settleBoth()
            expectConverged(t.devices)

            #expect(fix.wordID == Self.niamh)
            #expect(await cloudWords(t.cloud).keys.sorted() == ["dw.\(Self.niamh.uuidString)"])
            #expect(try t.b.store.dictationWords() == t.a.store.dictationWords())
            #expect(try t.b.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neve", "Nieve"])])
            let onA = try #require(word(t.a, Self.niamh)), onB = try #require(word(t.b, Self.niamh))
            #expect(onB.key == "niamh")
            #expect(onB.learnedAliases.map { SyncValue.millis($0.learnedAt) } == onA.learnedAliases.map { SyncValue.millis($0.learnedAt) })
            #expect(SyncValue.millis(onB.createdAt) == SyncValue.millis(onA.createdAt))
            #expect(SyncValue.millis(onB.editedAt) == SyncValue.millis(onA.editedAt))
        }

        /// Both devices add the same word, in two spellings, and learn different fixes for it before either syncs. The
        /// second device's create meets the first one's record (a `serverRecordChanged` when it sends without fetching,
        /// a fetched record otherwise): one record, the aliases of both in the order they were first learned, and the
        /// spelling added last.
        @Test(arguments: [true, false])
        func theSameWordAddedOnBothDevicesBecomesOneRecord(sendWithoutFetching: Bool) async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let learntOnA = t.a.clock.date
            try t.a.store.learnDictationFix(heard: "Neve", meant: "niamh")
            t.a.clock.advance(5)
            let learntOnB = t.b.clock.date   // one clock for both devices
            try t.b.store.learnDictationFix(heard: "Nieve", meant: "Niamh")
            try t.b.store.learnDictationFix(heard: "Neve", meant: "Niamh")   // known on A, learnt here later
            await t.a.sync.syncNow()
            if sendWithoutFetching {
                await t.b.sync.flushAndEnqueue()
                try await t.b.transport.sendChanges()
                #expect(try t.b.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neve", "Nieve"])])
            }
            await t.settleBoth()
            expectConverged(t.devices)

            #expect(await cloudWords(t.cloud).keys.sorted() == ["dw.\(Self.niamh.uuidString)"])
            for d in t.devices {
                #expect(try d.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neve", "Nieve"])], "\(d.name)")
                #expect(d.count(DictationWord.self) == 1, "\(d.name)")
            }
            // "Neve" keeps A's earlier time, not B's later one.
            for d in t.devices {
                let merged = try #require(word(d, Self.niamh))
                #expect(merged.learnedAliases.map { SyncValue.millis($0.learnedAt) }
                        == [SyncValue.millis(learntOnA), SyncValue.millis(learntOnB)], "\(d.name)")
                #expect(SyncValue.millis(merged.createdAt) == SyncValue.millis(learntOnA), "\(d.name)")
            }
        }

        /// One device deletes the word while the other learns a fix for it: the delete wins on both, whether the
        /// editing device fetches first or sends first.
        @Test(arguments: [true, false])
        func aDeleteBeatsAConcurrentFix(fetchFirst: Bool) async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let id = try t.a.store.addDictationWord("Niamh").id
            await t.settleBoth()
            #expect(word(t.b, id) != nil)

            try t.b.store.learnDictationFix(heard: "Neve", meant: "Niamh")
            try t.a.store.deleteDictationWord(id: id)
            await t.a.sync.syncNow()
            if fetchFirst {
                await t.b.sync.syncNow()
            } else {
                await t.b.sync.flushAndEnqueue()
                try await t.b.transport.sendChanges()   // meets unknownItem: the server no longer has it
                #expect(word(t.b, id) == nil)
            }
            await t.settleBoth()
            expectConverged(t.devices)
            #expect(word(t.a, id) == nil && word(t.b, id) == nil)
            #expect(await cloudWords(t.cloud).isEmpty)
        }

        /// A deleted word added again comes back under the same record name, without its old aliases.
        @Test func aWordAddedAgainAfterADeleteComesBack() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let id = try t.a.store.learnDictationFix(heard: "Neve", meant: "Niamh").wordID
            await t.settleBoth()
            try t.b.store.deleteDictationWord(id: id)
            await t.settleBoth()
            #expect(word(t.a, id) == nil)
            #expect(await cloudWords(t.cloud).isEmpty)

            t.a.clock.advance(60)
            #expect(try t.a.store.addDictationWord("NIAMH").id == id)
            await t.settleBoth()
            expectConverged(t.devices)
            #expect(await cloudWords(t.cloud).keys.sorted() == ["dw.\(id.uuidString)"])
            #expect(try t.b.store.dictationVocabulary() == [VocabularyTerm(text: "NIAMH", aliases: [])])
        }

        // MARK: Words this Mac never had acknowledged

        /// Deleting a word deletes it everywhere, which is the delete's reach, not a ban on adding the word later. B
        /// adds "Niamh" and deletes it again (a fix and its Undo do exactly this) while C is asleep. An hour later C,
        /// which never saw that record, adds "Niamh" itself: the record name is derived from the word, so C's next
        /// fetch brings B's older delete under the same name, but C's word was never acknowledged by the server, so it
        /// is C's own: it stays and goes out as new. Control `cFetchedFirst`: C fetched the delete before adding.
        @Test(arguments: [false, true])
        func aWordAddedLaterSurvivesAnOlderDeleteFromAnotherMac(cFetchedFirst: Bool) async throws {
            let (t, c) = try await TwoDevices.makeWithSecondMac()
            defer { t.cleanup(); c.cleanup() }
            try t.b.store.addDictationWord("Niamh")
            await t.b.sync.syncNow()
            try t.b.store.deleteDictationWord(id: Self.niamh)
            await t.b.sync.syncNow()
            #expect(await cloudWords(t.cloud).isEmpty)
            if cFetchedFirst { await c.sync.syncNow() }
            t.a.clock.advance(3600)

            try c.store.addDictationWord("Niamh")
            await settle([t.a, t.b, c])

            #expect(word(c, Self.niamh) != nil, "the word C added after B's delete was deleted")
            #expect(word(t.b, Self.niamh) != nil)
            expectConverged([t.a, t.b, c])
        }

        /// The same with no state row yet: C added the word while its sync was off, so the first fetch after turning it
        /// on meets B's older delete before any scan has made a row for the word.
        @Test func aWordAddedWhileSyncWasOffSurvivesAnOlderDeleteFromAnotherMac() async throws {
            let (t, c) = try await TwoDevices.makeWithSecondMac(syncC: false)
            defer { t.cleanup(); c.cleanup() }
            try t.b.store.addDictationWord("Niamh")
            await t.b.sync.syncNow()
            try t.b.store.deleteDictationWord(id: Self.niamh)
            await t.b.sync.syncNow()
            t.a.clock.advance(3600)
            try c.store.addDictationWord("Niamh")
            #expect(c.stateRow(SyncRecordID(type: .dictationWord, entityID: Self.niamh)) == nil)

            await c.sync.enable()
            await settle([t.a, t.b, c])
            #expect(word(c, Self.niamh) != nil)
            #expect(word(t.b, Self.niamh) != nil)
            expectConverged([t.a, t.b, c])
        }

        /// A word this Mac never had acknowledged is deleted here without a delete going out: the server never had this
        /// Mac's copy, and the record under its name is B's word. The save the transport still lists sends nothing,
        /// because `provide` finds no row for it.
        @Test func deletingAWordTheServerNeverAcknowledgedSendsNothing() async throws {
            let (t, c) = try await TwoDevices.makeWithSecondMac()
            defer { t.cleanup(); c.cleanup() }
            try t.b.store.learnDictationFix(heard: "Neve", meant: "Niamh")
            await t.b.sync.syncNow()   // B's word is in iCloud; C has not fetched it
            let id = SyncRecordID(type: .dictationWord, entityID: Self.niamh)

            try c.store.addDictationWord("Niamh")
            await c.sync.flushAndEnqueue()
            #expect(await c.transport.pendingCount == 1)
            try c.store.deleteDictationWord(id: Self.niamh)
            await c.sync.flushAndEnqueue()
            #expect(c.stateRow(id) == nil)
            #expect(await c.transport.pendingCount == 1, "the save queued before the delete is still listed")
            #expect(c.sync.provide(id) == nil)

            let sequence = await t.cloud.sequence(account: Self.account)
            try await c.transport.sendChanges()
            #expect(await c.transport.pendingCount == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence, "nothing was sent")
            await settle([t.a, t.b, c])
            for d in [t.a, t.b, c] {
                #expect(try d.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neve"])], "\(d.name)")
            }
            expectConverged([t.a, t.b, c])
        }

        @Test func undoingAFixReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let fix = try t.a.store.learnDictationFix(heard: "Neve", meant: "Niamh")
            t.a.clock.advance(5)
            try t.a.store.learnDictationFix(heard: "Nieve", meant: "Niamh")
            await t.settleBoth()

            try t.a.store.undoLearnedFix(fix)
            await t.settleBoth()
            expectConverged(t.devices)
            #expect(try t.b.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Nieve"])])
        }

        /// The known limit of the union merge (no per-alias deletes are kept): an Undo on one device that meets a fix
        /// learnt for the same word on the other before they sync brings the undone alias back.
        @Test func anUndoMeetingAFixElsewhereKeepsTheUndoneAlias() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try t.a.store.addDictationWord("Niamh")
            let fix = try t.a.store.learnDictationFix(heard: "Neve", meant: "Niamh")
            await t.settleBoth()

            try t.a.store.undoLearnedFix(fix)
            #expect(try t.a.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: [])])
            t.a.clock.advance(5)
            try t.b.store.learnDictationFix(heard: "Nieve", meant: "Niamh")
            await t.a.sync.syncNow()
            await t.settleBoth()
            expectConverged(t.devices)
            #expect(try t.a.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neve", "Nieve"])])
        }

        // MARK: Undo across Macs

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

        /// Undo never deletes a word the user had before the fix. B has had "Niamh" for an hour, with a form it
        /// learned, and it is in iCloud. C has not fetched since (asleep, offline, a missed push, or a Mac whose one-off
        /// replay failed and waits for the next launch). C's user fixes "Neave" to "Niamh"; C's list lacks the word, so
        /// the fix adds it. Sent before Undo, it merges with B's record (B's earlier `createdAt` and form), so Undo
        /// keeps it; never sent, its delete goes nowhere (the server never acknowledged C's copy).
        @Test(arguments: Timing.allCases)
        func undoNeverDeletesAWordAnotherMacAlreadyHad(_ timing: Timing) async throws {
            let (t, c) = try await TwoDevices.makeWithSecondMac()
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
            expectConverged([t.a, t.b, c])
        }

        /// Undo never removes a misheard form the word already had before the fix. Both Macs list "Niamh". B learns
        /// "Neve" for it and syncs; an hour later C, which has not fetched, learns the same "Neve" and its send merges
        /// with B's record, which keeps one "Neve" with B's earlier time. C's Undo leaves it, since it is no longer the
        /// form C's fix wrote.
        @Test func undoNeverRemovesAFormAnotherMacLearnedBeforeTheFix() async throws {
            let (t, c) = try await TwoDevices.makeWithSecondMac()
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
            expectConverged([t.a, t.b, c])
        }

        /// Another Mac's copy of the word with no misheard forms, merged in before Undo. Older (B listed it an hour
        /// before C's fix): the merge keeps B's earlier `createdAt`, so the word stays. Newer (B added it 2 s after C's
        /// fix went out, the documented limit): the merge keeps C's `createdAt`, so Undo deletes the word everywhere.
        /// The newer arm also shows the times compared to the millisecond: C's word comes back from B's merged record
        /// with its dates rounded, and still reads as the fix left it.
        @Test(arguments: [true, false])
        func anotherMacsCopyWithoutFormsStaysThroughUndoOnlyWhenOlder(otherIsOlder: Bool) async throws {
            let (t, c) = try await TwoDevices.makeWithSecondMac()
            defer { t.cleanup(); c.cleanup() }
            let list = DictationWordList(store: c.store)
            let fix = DictationFix(heard: "Neave", meant: "Niamh", isExistingWord: false)
            if otherIsOlder {
                try t.b.store.addDictationWord("Niamh")
                await t.b.sync.syncNow()
                t.a.clock.advance(3600.000_4)
                #expect(list.learn([fix])?.action == .undoLearnedWords)
                await c.sync.flushAndEnqueue()
                try await c.transport.sendChanges()   // meets B's record and merges
            } else {
                t.a.clock.advance(0.000_4)
                let fixedAt = t.a.clock.date
                #expect(list.learn([fix])?.action == .undoLearnedWords)
                await c.sync.flushAndEnqueue()
                try await c.transport.sendChanges()
                t.a.clock.advance(2)
                try t.b.store.addDictationWord("Niamh")
                await t.b.sync.syncNow()   // B's new copy meets C's record and merges
                await c.sync.syncNow()
                let onC = try #require(word(c, Self.niamh))
                #expect(onC.createdAt != fixedAt, "C's word came back from iCloud, its dates rounded")
                #expect(SyncValue.millis(onC.createdAt) == SyncValue.millis(fixedAt))
                #expect(onC.learnedAliases.map(\.text) == ["Neave"])
            }
            #expect(list.undoLastLearning() == nil)
            await c.sync.flushAndEnqueue()
            await settle([t.a, t.b, c])

            let expected = otherIsOlder ? [VocabularyTerm(text: "Niamh", aliases: [])] : []
            for d in [t.a, t.b, c] { #expect(try d.store.dictationVocabulary() == expected, "\(d.name)") }
            expectConverged([t.a, t.b, c])
        }

        /// The cap holds words added on this device only: a word another device added is never refused, so a list
        /// that is full here can still grow from elsewhere.
        @Test func wordsFromAnotherDeviceAreKeptPastTheLimit() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            for i in 0..<DictationWordRules.maxWords { try t.b.store.addDictationWord("word\(i)") }
            try t.a.store.addDictationWord("Niamh")
            await t.settleBoth()
            expectConverged(t.devices)

            for d in t.devices { #expect(d.count(DictationWord.self) == DictationWordRules.maxWords + 1, "\(d.name)") }
            #expect(throws: DictationWordError.listFull) { try t.a.store.addDictationWord("Sinéad") }
            // A fix for a listed word still learns its alias.
            #expect(try t.a.store.learnDictationFix(heard: "Neve", meant: "Niamh").learnedAlias == "Neve")
        }

        // MARK: Words a build without them skipped

        /// B runs a build without dictation words while A adds one: B's fetch moves its token past the word.
        func aWordAddedWhileBRunsAnOlderBuild(_ t: TwoDevices) async throws {
            await t.b.transport.dropRecordTypes([.dictationWord])
            try t.a.store.learnDictationFix(heard: "Neve", meant: "Niamh")
            await t.settleBoth()
            #expect(word(t.b, Self.niamh) == nil)
        }

        /// B updates: its account row comes through the V5 → V6 upgrade with the marker unset (`MigrationV6Tests`).
        func updateB(_ t: TwoDevices) async throws {
            t.b.sync.account.dictationWordsReplayed = nil
            try t.b.context.save()
            await t.b.relaunch()
        }

        /// Every state row but the words' own, as name → pending, base hashes, system fields and unresolved links.
        func otherStateRows(_ d: FakeDevice) -> [String: String] {
            Dictionary(uniqueKeysWithValues: d.stateRows().filter { !$0.recordName.hasPrefix("dw.") }.map {
                ($0.recordName, "\($0.pendingRaw) \($0.baseHashesJSON.base64EncodedString()) "
                    + "\($0.systemFields?.base64EncodedString() ?? "-") \($0.unresolvedLinksJSON?.base64EncodedString() ?? "-")")
            })
        }

        /// Both arms on one device with the same tokens: with the marker set (no replay) the skipped word never comes;
        /// with it unset, as the upgrade leaves it, the word arrives once, nothing is sent, and it never runs again.
        @Test func aWordAnOlderBuildSkippedArrivesOnceAfterTheUpdate() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try await aWordAddedWhileBRunsAnOlderBuild(t)

            // Without the replay: a newer build's fetches start from the token that moved past the word.
            await t.b.relaunch()
            await t.b.sync.syncNow()
            #expect(word(t.b, Self.niamh) == nil && t.b.sync.account.dictationWordsReplayed == true)
            #expect(await t.b.transport.refetchCount == 0)

            // With it.
            try await updateB(t)
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == 1)
            #expect(try t.b.store.dictationVocabulary() == [VocabularyTerm(text: "Niamh", aliases: ["Neve"])])
            #expect(t.b.sync.account.dictationWordsReplayed == true)
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)   // nothing sent
            expectConverged(t.devices)

            // Never again: not in a later round of this launch, nor after a relaunch.
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 1)
            await t.b.relaunch()
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 0)
        }

        /// The replay leaves the engine state (its token and pending changes) and every other state row as they were,
        /// and a change queued before it still goes.
        @Test func theReplayLeavesTheEngineStateAndPendingWorkAlone() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try await aWordAddedWhileBRunsAnOlderBuild(t)
            try t.b.store.rename(id: t.r1, title: "Queued on B")
            await t.b.sync.flushAndEnqueue()
            #expect(await t.b.transport.pendingCount == 1)
            let engineState = try #require(t.b.sync.account.engineState)
            let rows = otherStateRows(t.b)

            t.b.sync.account.dictationWordsReplayed = nil
            await t.b.sync.replayDictationWordsIfNeeded()
            #expect(word(t.b, Self.niamh) != nil && t.b.sync.account.dictationWordsReplayed == true)
            #expect(t.b.sync.account.engineState == engineState)
            #expect(await t.b.transport.pendingCount == 1)
            #expect(otherStateRows(t.b) == rows)
            #expect(t.b.stateRow(SyncRecordID(type: .dictationWord, entityID: Self.niamh))?.pending == SyncPending.none)

            await t.settleBoth()
            #expect(t.a.recording(t.r1)?.title == "Queued on B")
            expectConverged(t.devices)
        }

        /// A failed replay sets nothing and is not tried again in the same run; the next start tries again.
        @Test func aFailedReplayIsTriedAgainAtTheNextStart() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try await aWordAddedWhileBRunsAnOlderBuild(t)
            try await updateB(t)
            await t.b.transport.failNextRefetch()
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == 1)
            #expect(word(t.b, Self.niamh) == nil && t.b.sync.account.dictationWordsReplayed == nil)
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 1)
            #expect(word(t.b, Self.niamh) == nil)

            await t.b.relaunch()
            await t.b.sync.start()
            #expect(word(t.b, Self.niamh) != nil && t.b.sync.account.dictationWordsReplayed == true)
            expectConverged(t.devices)
        }

        /// Sync off (the iCloud copy kept): nothing is fetched at launch. Turning sync on again resumes from the kept
        /// engine state, so the replay runs then.
        @Test func theReplayWaitsWhileSyncIsOff() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try await aWordAddedWhileBRunsAnOlderBuild(t)
            try await t.b.sync.disable(removeCloudCopy: false)
            try await updateB(t)
            await t.b.sync.start()
            #expect(t.b.sync.status == .off)
            #expect(await t.b.transport.refetchCount == 0)
            #expect(word(t.b, Self.niamh) == nil && t.b.sync.account.dictationWordsReplayed == nil)

            await t.b.sync.enable()
            #expect(await t.b.transport.refetchCount == 1)
            #expect(word(t.b, Self.niamh) != nil && t.b.sync.account.dictationWordsReplayed == true)
            await t.settleBoth()
            expectConverged(t.devices)
        }

        /// No replay when nothing was skipped: a device joining with no engine state fetches every type itself, and a
        /// build for the other iCloud environment forgets its sync state (the environment check) and joins again.
        @Test func aFreshStartOrAnEnvironmentChangeNeedsNoReplay() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try await aWordAddedWhileBRunsAnOlderBuild(t)

            let c = try FakeDevice("C", cloud: t.cloud, channel: CaptureChannel.mac, clock: t.a.clock)
            defer { c.cleanup() }
            #expect(c.sync.account.dictationWordsReplayed == nil)
            await c.sync.enable()
            #expect(await c.transport.refetchCount == 0)
            #expect(word(c, Self.niamh) != nil && c.sync.account.dictationWordsReplayed == true)

            t.b.settings.syncCloudEnvironment = "Development"
            try await updateB(t)
            t.b.sync.cloudEnvironment = "Production"
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == 0)
            #expect(word(t.b, Self.niamh) != nil && t.b.sync.account.dictationWordsReplayed == true)
            await settle([t.a, t.b, c])
            expectConverged([t.a, t.b, c])
        }

        /// A word's record name is a hash of the word, so logs never print it.
        @Test func logsNameAWordRecordWithoutItsHash() {
            let id = SyncRecordID(type: .dictationWord, entityID: Self.niamh)
            #expect(id.recordName == "dw.\(Self.niamh.uuidString)")
            #expect(id.logName == "dw.<word>")
            #expect(SyncRecordID.logName(id.recordName) == "dw.<word>")
            #expect(SyncCoordinator.names([id, id]) == "dw.<word> dw.<word>")
            let folder = SyncRecordID(type: .folder, entityID: UUID())
            #expect(folder.logName == folder.recordName)
            let blob = "af.\(UUID().uuidString)"   // no record type: logged as it is
            #expect(SyncRecordID.logName(blob) == blob)
        }
    }
}

/// `DictationWordRules.merged`: the merge of a word both devices changed.
@Suite("Dictation word merge")
struct DictationWordMergeTests {
    typealias WordValue = DictationWordRules.WordValue

    static func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_763_500_000 + seconds) }
    static func alias(_ text: String, _ seconds: Double) -> LearnedAlias { LearnedAlias(text: text, learnedAt: date(seconds)) }
    static func value(_ text: String, edited: Double, created: Double? = nil, _ aliases: [LearnedAlias]) -> WordValue {
        WordValue(text: text, createdAt: date(created ?? edited), editedAt: date(edited), aliases: aliases)
    }

    @Test func itUnitesTheAliasesAndTakesTheNewerSpellingEitherWay() {
        let a = Self.value("niamh", edited: 0, [Self.alias("Neve", 1), Self.alias("Nieve", 3)])
        let b = Self.value("Niamh", edited: 2, [Self.alias("neve", 4), Self.alias("Neeve", 2)])
        let merged = DictationWordRules.merged(a, b)
        #expect(merged == DictationWordRules.merged(b, a))
        #expect(merged.text == "Niamh" && merged.editedAt == Self.date(2) && merged.createdAt == Self.date(0))
        // One alias per key, the first learnt, oldest first.
        #expect(merged.aliases == [Self.alias("Neve", 1), Self.alias("Neeve", 2), Self.alias("Nieve", 3)])
    }

    @Test func theUnionKeepsTheNewestEight() {
        let a = Self.value("Niamh", edited: 0, (0..<6).map { Self.alias("a\($0)", Double($0 * 2)) })
        let b = Self.value("Niamh", edited: 0, (0..<6).map { Self.alias("b\($0)", Double($0 * 2 + 1)) })
        let merged = DictationWordRules.merged(a, b)
        #expect(merged.aliases.count == DictationWordRules.maxAliasesPerWord)
        #expect(merged.aliases.map(\.text) == ["a2", "b2", "a3", "b3", "a4", "b4", "a5", "b5"])
        #expect(merged == DictationWordRules.merged(b, a))
    }

    /// Equal times never make the result depend on which side is local.
    @Test func tiesGiveOneAnswerEitherWay() {
        let a = Self.value("NIAMH", edited: 7, [Self.alias("Neve", 1)])
        let b = Self.value("niamh", edited: 7, [Self.alias("neve", 1)])
        #expect(DictationWordRules.merged(a, b) == DictationWordRules.merged(b, a))
        #expect(DictationWordRules.merged(a, b).aliases.count == 1)
    }
}
