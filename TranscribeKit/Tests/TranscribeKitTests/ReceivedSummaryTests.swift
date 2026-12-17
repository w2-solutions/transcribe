import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Who holds the microphone, as a test plays it.
@MainActor final class CaptureBox {
    var owner: CaptureGate.Owner?
}

extension SyncSuites {
    /// The recipient's own summary of a shared copy (`sharing.md` "Own summary", rules 1 to 3): made by hand on the
    /// device with the on-device provider only, written as a `ReceivedSummary` that syncs to the recipient's other
    /// devices; the sender's later summary never replaces it; it waits for its copy and goes only when no copy of
    /// (owner, recording) is left; a summary made again waits for the delete of the old one to be acknowledged.
    @Suite("Sync: received summaries")
    @MainActor
    struct ReceivedSummaryTests {
        typealias F = RecipientFixture

        /// Asks `d`'s jobs for its own summary of the owner's recording `id` and drains them.
        @discardableResult
        func makeOwn(_ f: F, on d: FakeDevice, _ id: UUID) async throws -> OwnSummaryRefusal? {
            let key = try #require(f.copy(d, id)).key
            let refusal = d.jobs.makeOwnSummary(copyKey: key)
            await d.jobs.drain()
            return refusal
        }

        func own(_ f: F, _ d: FakeDevice, _ id: UUID) -> StoredSummary {
            RecordingSummary.read((try? d.store.receivedSummary(ownerKey: f.ownerKey, recordingID: id))?.summaryData)
        }

        @Test func syncsToTheOtherDevice() async throws {
            let f = try await F.make(recipientSync: true)
            defer { f.cleanup() }
            // Made by hand: the automatic switch does not matter.
            f.r.settings.autoSummaries = false
            f.r.startSummaries()
            f.s.startSummaries()
            #expect(f.r.jobs.ownSummaryRefusal(copyKey: try #require(f.copy(f.r, f.o.r1)).key) == nil)
            #expect(try await makeOwn(f, on: f.r, f.o.r1) == nil)
            guard case .ready(let made) = own(f, f.r, f.o.r1) else {
                Issue.record("no own summary")
                return
            }
            #expect(made.by.how == .asked && made.by.provider == LanguageProviderKind.fake.rawValue)
            #expect(made.by.device == f.r.store.deviceRecordID)
            // Made from the copy's own inputs, as the owner's would be.
            let copy = try #require(f.copy(f.r, f.o.r1))
            let input = ShareCopyContent.summaryInput(transcriptData: copy.transcriptData, language: copy.language,
                                                      speakers: copy.speakers ?? [])
            #expect(made.by.inputs == input.hash)
            #expect(f.r.recording(f.o.r1) == nil, "never a recording in the library")
            await settle(f.devices, account: F.recipient)
            #expect(own(f, f.s, f.o.r1) == .ready(made))
            expectConverged(f.devices)
        }

        /// A shared copy never gets tags (`auto-tags.md`): the recipient's own summary asks for none, even with tags in
        /// the recipient's library whose name the summary uses.
        @Test func anOwnSummaryOfASharedCopyAsksForNoTags() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            f.r.settings.autoSummaries = false
            f.r.startSummaries()
            #expect(f.r.settings.suggestTags)
            _ = try f.r.store.createTag(name: "Conversation", emoji: nil)
            #expect(try await makeOwn(f, on: f.r, f.o.r1) == nil)
            #expect(own(f, f.r, f.o.r1).summary != nil)
            #expect(await !f.r.generator.requests.isEmpty)
            #expect(await !f.r.generator.requests.contains { $0.purpose == .tags })
        }

        /// It runs as a job asked for by hand, under the by-hand gates as built (`sharing-recipient.md`): nothing starts
        /// while a capture holds the microphone, and it runs once the capture ends; Low Power Mode, `.serious` heat and
        /// a chat answering (or preparing) do not hold it, as they do not hold Summarise on the user's own recordings.
        @Test func ownSummaryFollowsTheByHandGates() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            f.r.startSummaries()
            let capture = CaptureBox()
            capture.owner = .meeting
            f.r.jobs.captureOwner = { capture.owner }
            let key = try #require(f.copy(f.r, f.o.r1)).key
            #expect(f.r.jobs.makeOwnSummary(copyKey: key) == nil)
            await f.r.jobs.drain()
            #expect(!f.hasOwnSummary(f.r, f.o.r1), "not while a recording holds the microphone")
            #expect(f.r.jobs.isMakingOwnSummary(copyKey: key), "still asked for")
            capture.owner = nil
            await f.r.jobs.drain()
            #expect(f.hasOwnSummary(f.r, f.o.r1), "made once the capture ended")
            #expect(!f.r.jobs.isMakingOwnSummary(copyKey: key))

            let conditions = try #require(f.r.jobs.conditions as? FakeAlwaysOnConditions)
            conditions.lowPower = true
            conditions.thermal = .serious
            f.r.jobs.chatStarted()
            #expect(f.r.jobs.automaticHold() != nil, "automatic work is held")
            let key2 = try #require(f.copy(f.r, f.o.r2)).key
            #expect(f.r.jobs.makeOwnSummary(copyKey: key2) == nil)
            await f.r.jobs.drain()
            #expect(f.hasOwnSummary(f.r, f.o.r2), "asked for by hand: not held")
            f.r.jobs.chatEnded()
        }

        @Test func theSendersLaterSummaryNeverReplacesIt() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            f.r.startSummaries()
            #expect(try await makeOwn(f, on: f.r, f.o.r1) == nil)
            let mine = try #require(try f.r.store.receivedSummary(ownerKey: f.ownerKey, recordingID: f.o.r1)?.summaryData)
            #expect(f.copy(f.r, f.o.r1)?.summaryData == nil)

            // The owner's devices summarise later; the copies carry the sender's summaries.
            f.o.a.startSummaries()
            await f.o.a.jobs.drain()
            #expect(f.o.a.recording(f.o.r1)?.storedSummary.isPresent == true)
            await f.o.a.sync.syncNow()
            await f.settleAll()
            let sent = try #require(f.copy(f.r, f.o.r1)?.summaryData)
            #expect(ShareCopyContent.readSentSummary(sent).isPresent)
            #expect(try f.r.store.receivedSummary(ownerKey: f.ownerKey, recordingID: f.o.r1)?.summaryData == mine)
            // No own summary of r2 while the sender's is here; Summarise Again of r1 still works.
            let r2 = try #require(f.copy(f.r, f.o.r2)).key
            #expect(f.r.jobs.makeOwnSummary(copyKey: r2) == .senderHasSummary)
            #expect(try await makeOwn(f, on: f.r, f.o.r1) == nil)
            #expect(try f.r.store.receivedSummary(ownerKey: f.ownerKey, recordingID: f.o.r1) != nil)
        }

        @Test func theFirstInICloudIsKept() async throws {
            let f = try await F.make(recipientSync: true)
            defer { f.cleanup() }
            f.r.startSummaries()
            f.s.startSummaries()
            #expect(try await makeOwn(f, on: f.r, f.o.r1) == nil)
            #expect(try await makeOwn(f, on: f.s, f.o.r1) == nil)
            guard case .ready(let fromR) = own(f, f.r, f.o.r1), case .ready(let fromS) = own(f, f.s, f.o.r1) else {
                Issue.record("both made one")
                return
            }
            #expect(fromR != fromS)
            await f.r.sync.syncNow()
            await settle(f.devices, account: F.recipient)
            #expect(own(f, f.r, f.o.r1) == .ready(fromR))
            #expect(own(f, f.s, f.o.r1) == .ready(fromR), "R's reached iCloud first")
            expectConverged(f.devices)
        }

        @Test func waitsForItsCopy() async throws {
            let f = try await F.make(accept: false, recipientSync: true)
            defer { f.cleanup() }
            try await f.accept(on: f.r)
            f.r.startSummaries()
            #expect(try await makeOwn(f, on: f.r, f.o.r1) == nil)
            // S gets R's summary through its library before it has fetched any copy.
            await settle(f.devices, account: F.recipient)
            #expect(f.s.shared.copies().isEmpty)
            #expect(f.hasOwnSummary(f.s, f.o.r1))
            // A relaunch (launch clean-up, whose fetch fails): it stays.
            await f.s.relaunch()
            await f.o.cloud.failNextShare(.fetchSharedDatabase, with: .networkUnavailable)
            try await f.s.startSharedWithMe().drain()
            #expect(f.s.shared.copies().isEmpty && f.hasOwnSummary(f.s, f.o.r1))
            // Sync is on there, so the next fetch finds the share this account accepted on R.
            await f.fetch([f.s])
            #expect(f.ids(f.s) == [f.o.r1, f.o.r2])
            #expect(f.hasOwnSummary(f.s, f.o.r1))
        }

        @Test func deletedOnlyWhenNoCopyOfTheOwnerRecordingRemains() async throws {
            // Sam is shared r1 twice: as Sam (transcript) and as Sam at work (summary), two zones.
            let f = try await F.make { o in
                try o.a.store.setShare(personID: o.sam, target: .recording(o.r1), level: .transcript)
            }
            defer { f.cleanup() }
            let work = try f.o.a.store.createPerson(label: "Sam at work", senderName: "Liam")
            try f.o.a.store.setShare(personID: work, target: .recording(f.o.r1), level: .summary)
            try await f.o.invite(work, accept: false)
            await f.o.settleSharing()
            let workZone = ShareZoneName.zoneName(personID: work)
            try await f.accept(on: f.r, zone: workZone)
            #expect(f.r.shared.copies().filter { $0.recordingID == f.o.r1 }.count == 2)
            try f.ownSummary(on: f.r, f.o.r1)

            await f.o.cloud.deleteShareZone(owner: OwnerFixture.account, zoneName: f.o.zone)
            await f.fetch([f.r])
            #expect(f.r.shared.copies().map(\.zoneName) == [workZone])
            #expect(f.hasOwnSummary(f.r, f.o.r1), "a copy of (owner, r1) is left")
            await f.o.cloud.deleteShareZone(owner: OwnerFixture.account, zoneName: workZone)
            await f.fetch([f.r])
            #expect(f.r.shared.copies().isEmpty)
            #expect(!f.hasOwnSummary(f.r, f.o.r1))
        }

        @Test func ownSummaryNeverUsesARemoteProvider() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            // S is a Mac with a model server's row at the top of its list: another person's transcript still only
            // goes to Apple’s model, and only while that row is in the list (`model-providers.md` §4 "Shared copies").
            let qwen = ModelKey.local(.ollama, "qwen3:14b")
            let local = FakeLocalModelSource(rows: [LocalRow(key: qwen, status: .ready, displayName: "qwen3:14b")])
            f.s.startSummaries(local: local)
            let ranking = f.s.jobs.ranking
            let selfID = ranking.selfID
            #expect(ranking.moveToTop(RowRef(device: selfID, key: qwen)) == .saved)
            let key = try #require(f.copy(f.s, f.o.r1)).key
            #expect(ranking.remove(RowRef(device: selfID, key: .apple)) == .saved)
            #expect(f.s.jobs.makeOwnSummary(copyKey: key) == .notOnDevice)
            await f.s.jobs.drain()
            #expect(await f.s.generator.requests.isEmpty)
            #expect(await local.fakeProvider(for: qwen)?.textGenerator.requests.isEmpty == true)
            #expect(!f.hasOwnSummary(f.s, f.o.r1))
            #expect(ranking.add(RowRef(device: selfID, key: .apple)) == .saved)
            // The model not here: refused too.
            f.s.provider!.setAvailability(.unavailable(.modelNotReady))
            #expect(f.s.jobs.makeOwnSummary(copyKey: key) == .unavailable(.modelNotReady))
            f.s.provider!.setAvailability(.available)
            // A summary level copy has no transcript to summarise.
            try f.o.a.store.setShare(personID: f.o.sam, target: .tag(f.o.work), level: .summary)
            await f.o.a.sync.syncNow()
            await f.settleAll()
            #expect(f.s.jobs.makeOwnSummary(copyKey: key) == .noTranscript)
            try f.o.a.store.setShare(personID: f.o.sam, target: .tag(f.o.work), level: .transcript)
            await f.o.a.sync.syncNow()
            await f.settleAll()
            // With the on-device provider it is made, by the on-device model.
            #expect(f.s.jobs.makeOwnSummary(copyKey: key) == nil)
            await f.s.jobs.drain()
            guard case .ready(let made) = own(f, f.s, f.o.r1) else {
                Issue.record("no own summary")
                return
            }
            #expect(made.by.provider == LanguageProviderKind.fake.rawValue)
            #expect(await !f.s.generator.requests.isEmpty)
        }

        /// The share is withdrawn while the model runs (no own summary yet, so the removal has nothing to delete): the
        /// finished summary is not written, so no `ReceivedSummary` is left without a copy.
        @Test func aShareWithdrawnWhileItIsMadeLeavesNoSummary() async throws {
            let f = try await F.make(recipientSync: true)
            defer { f.cleanup() }
            f.r.startSummaries()
            // `.critical` heat holds a job asked for by hand at its first model call, after the start's checks.
            let conditions = try #require(f.r.jobs.conditions as? FakeAlwaysOnConditions)
            conditions.thermal = .critical
            let key = try #require(f.copy(f.r, f.o.r1)).key
            #expect(f.r.jobs.makeOwnSummary(copyKey: key) == nil)
            await waitUntil("the job is held") { f.r.jobs.heldNow == .hot }
            #expect(await f.r.generator.requests.isEmpty)

            try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r1])
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            await f.fetch([f.r])
            #expect(f.copy(f.r, f.o.r1) == nil)

            conditions.thermal = .nominal
            f.r.jobs.pump()
            await f.r.jobs.drain()
            #expect(await !f.r.generator.requests.isEmpty, "the model ran to its end")
            #expect(!f.hasOwnSummary(f.r, f.o.r1), "nothing written for a copy that went")
            await settle(f.devices, account: F.recipient)
            #expect(!f.hasOwnSummary(f.s, f.o.r1))
        }

        @Test func aRemadeSummaryWaitsForItsDeleteToBeAcknowledged() async throws {
            let f = try await F.make(recipientSync: true)
            defer { f.cleanup() }
            f.r.startSummaries()
            #expect(try await makeOwn(f, on: f.r, f.o.r1) == nil)
            await settle(f.devices, account: F.recipient)
            #expect(f.hasOwnSummary(f.s, f.o.r1))
            let rowID = SyncRecordID(type: .receivedSummary,
                                     entityID: ReceivedSummaryID.id(ownerKey: f.ownerKey, recordingID: f.o.r1))

            // Withdrawn: R removes the copy and its summary; the delete is queued, not yet acknowledged.
            try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r1])
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            await f.fetch([f.r])
            #expect(f.copy(f.r, f.o.r1) == nil && !f.hasOwnSummary(f.r, f.o.r1))
            await f.r.sync.flushAndEnqueue()
            #expect(f.r.stateRow(rowID)?.pending == .delete)

            // Shared again before that delete went: the copy is back, but a new summary must wait.
            try f.o.a.store.addTag(f.o.work, toRecordings: [f.o.r1])
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            await f.fetch([f.r])
            let key = try #require(f.copy(f.r, f.o.r1)).key
            #expect(f.r.jobs.makeOwnSummary(copyKey: key) == .deletePending)
            await f.r.jobs.drain()
            #expect(!f.hasOwnSummary(f.r, f.o.r1))

            // Once the delete is acknowledged, the new summary is an ordinary create that reaches S.
            await f.r.sync.syncNow()
            #expect(f.r.stateRow(rowID) == nil)
            #expect(try await makeOwn(f, on: f.r, f.o.r1) == nil)
            guard case .ready(let remade) = own(f, f.r, f.o.r1) else {
                Issue.record("no remade summary")
                return
            }
            await settle(f.devices, account: F.recipient)
            #expect(own(f, f.s, f.o.r1) == .ready(remade))
            expectConverged(f.devices)
        }
    }
}
