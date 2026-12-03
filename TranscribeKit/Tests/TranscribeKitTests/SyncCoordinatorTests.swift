import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The hooks summaries and sharing build on (`summaries.md`): round observers, `isApplyingRemote` and
    /// `isSettled(recordingID:)`.
    @Suite("Sync: round observers and settled recordings")
    @MainActor
    struct SyncCoordinatorTests {
        /// Every kind of round end reaches the observers: a sync, the finished fetch inside it (in flight, so not
        /// settled), a send of local changes, the engine's own send and its own fetch, and a sync with sync off.
        @Test func roundObserversSeeEveryRoundEnd() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            var seen: [SyncRoundOutcome] = []
            t.a.sync.addRoundObserver { seen.append($0) }

            // A sync with nothing to send: the finished fetch (in flight), then the sync's own end, settled.
            await t.a.sync.syncNow()
            #expect(seen.contains(SyncRoundOutcome(fetched: true, sent: false, settled: false)))
            #expect(seen.last == SyncRoundOutcome(fetched: true, sent: false, settled: true))

            // A sync that sends: the send result, then the sync's end; both sent, the end settled.
            seen = []
            try t.a.store.rename(id: t.r1, title: "Sent by a sync")
            await t.a.sync.syncNow()
            #expect(seen.count >= 3)
            #expect(seen.contains { $0.sent && !$0.fetched })   // the send result
            #expect(seen.last == SyncRoundOutcome(fetched: true, sent: true, settled: true))

            // A local change sent by the debounce (`sendLocalChanges`), with no fetch.
            seen = []
            t.a.sync.debounce = .milliseconds(1)
            try t.a.store.rename(id: t.r1, title: "Sent by the debounce")
            try await eventually { seen.last == SyncRoundOutcome(fetched: false, sent: true, settled: true) }
            #expect(!seen.contains { $0.fetched })
            t.a.sync.debounce = .seconds(3600)

            // The engine's own send and its own fetch (no coordinator round around them).
            seen = []
            try t.a.store.rename(id: t.r1, title: "Sent by the engine")
            await t.a.sync.flushAndEnqueue()
            try await t.a.transport.sendChanges()
            #expect(seen == [SyncRoundOutcome(fetched: false, sent: true, settled: true)])
            seen = []
            try await t.a.transport.fetchChanges()
            #expect(seen == [SyncRoundOutcome(fetched: true, sent: false, settled: true)])

            // An unsent change: the round still ends, not settled.
            seen = []
            try t.a.store.rename(id: t.r1, title: "Waiting")
            await t.a.sync.flushAndEnqueue()
            try await t.a.transport.fetchChanges()
            #expect(seen == [SyncRoundOutcome(fetched: true, sent: false, settled: false)])

            // Sync off: a round still ends (audio's pump ran there before), never settled.
            try await t.a.sync.disable(removeCloudCopy: false)
            seen = []
            await t.a.sync.syncNow()
            #expect(seen == [SyncRoundOutcome(fetched: false, sent: false, settled: false)])
        }

        /// `isSettled` per recording: its record, its speakers and their linked profiles agreed with iCloud, and no
        /// fetch in flight; always true with sync off.
        @Test func isSettledPerRecording() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let a = t.a
            #expect(a.sync.isSettled(recordingID: t.r1) && a.sync.isSettled(recordingID: t.r2))

            // The recording's own record waits to go.
            try a.store.rename(id: t.r1, title: "Changed here")
            await a.sync.flushAndEnqueue()
            #expect(!a.sync.isSettled(recordingID: t.r1))
            #expect(a.sync.isSettled(recordingID: t.r2))
            await a.sync.syncNow()
            #expect(a.sync.isSettled(recordingID: t.r1))

            // A speaker of the recording waits to go (confirming "Is this Karan?" on r2).
            _ = try a.store.confirmSuggestion(recordingID: t.r2, key: "S1")
            await a.sync.flushAndEnqueue()
            #expect(!a.sync.isSettled(recordingID: t.r2))
            await a.sync.syncNow()
            #expect(a.sync.isSettled(recordingID: t.r2))

            // A profile one of its speakers is linked to waits to go: r1 (Liam speaks in it) is not settled.
            try a.store.renameProfile(profileID: t.liam, name: "Liam W")
            await a.sync.flushAndEnqueue()
            #expect(a.stateRow(SyncRecordID(type: .profile, entityID: t.liam))?.pending == .save)
            #expect(!a.sync.isSettled(recordingID: t.r1))
            await a.sync.syncNow()
            #expect(a.sync.isSettled(recordingID: t.r1))

            // A speaker with a link that has not resolved.
            let speaker = try #require(a.recording(t.r1)?.speaker("S1")?.id)
            let row = try #require(a.stateRow(SyncRecordID(type: .speaker, entityID: speaker)))
            row.unresolvedLinks = ["profileID": UUID().uuidString]
            #expect(!a.sync.isSettled(recordingID: t.r1))
            row.unresolvedLinks = [:]
            #expect(a.sync.isSettled(recordingID: t.r1))

            // A new recording sync has not sent yet: no system fields.
            let fresh = try a.record([SyncVoices.stranger(40)])
            await a.sync.flushAndEnqueue()
            #expect(!a.sync.isSettled(recordingID: fresh))
            await a.sync.syncNow()
            #expect(a.sync.isSettled(recordingID: fresh))

            // While a fetch is in flight (the finished fetch inside a sync), nothing is settled.
            var duringFetch: [Bool] = []
            a.sync.addRoundObserver { outcome in
                if outcome.fetched, !outcome.settled { duringFetch.append(a.sync.isSettled(recordingID: t.r1)) }
            }
            await a.sync.syncNow()
            #expect(duringFetch == [false])

            // Sync off: settled, whatever waits.
            try await a.sync.disable(removeCloudCopy: false)
            try a.store.rename(id: t.r1, title: "Sync is off")
            #expect(a.sync.isSettled(recordingID: t.r1))
            #expect(a.sync.isSettled(recordingID: UUID()))
        }

        /// `isApplyingRemote` is true for the saves a fetch makes and false for a local edit.
        @Test func isApplyingRemoteOnlyWhileApplyingWhatCameFromICloud() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            var saves: [Bool] = []
            let sync = t.a.sync
            let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: t.a.context,
                                                                  queue: nil) { _ in
                MainActor.assumeIsolated { saves.append(sync.isApplyingRemote) }
            }
            defer { NotificationCenter.default.removeObserver(observer) }

            try t.a.store.rename(id: t.r1, title: "Local")
            #expect(saves == [false])
            await t.a.sync.syncNow()
            saves = []
            try t.b.store.rename(id: t.r1, title: "From the Mac")
            await t.b.sync.syncNow()
            await t.a.sync.syncNow()
            #expect(t.a.recording(t.r1)?.title == "From the Mac")
            #expect(saves.contains(true))
            #expect(!sync.isApplyingRemote)
        }
    }
}
