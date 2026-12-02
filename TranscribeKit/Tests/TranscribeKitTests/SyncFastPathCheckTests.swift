import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The random runs' fast-path check (`SyncRandomRun.flushAndCheck`) itself.
    @Suite("Sync: the random runs' fast-path check")
    @MainActor
    struct SyncFastPathCheckTests {
        /// A save that other work on the device makes while the flush hands its result to the transport (in the random
        /// runs, the audio loop's marker send applying a deletion or a merge) is not a fast-path miss: `didSave` has
        /// collected it and the next flush sends it. A check made after the hand-over reported such saves as misses
        /// (seed 4 of `randomRunWithAudioConverges` in full parallel runs, 2026-12-03).
        @Test func aSaveMadeWhileTheFlushHandsOverIsNotAMiss() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let b = t.b
            try b.store.rename(id: t.r1, title: "Standup")   // the operation the check is about
            #expect(b.sync.detector.hasCollected)
            var flushedFirst = false
            // Queued on the main actor now, so it runs at the check's first suspension: the hand-over to the transport.
            let other = Task { @MainActor in
                flushedFirst = !b.sync.detector.hasCollected   // the flush has taken the operation's save
                try b.store.rename(id: t.r2, title: "Call")
            }
            let misses = await SyncRandomRun.flushAndCheck(b)
            try await other.value
            #expect(flushedFirst, "the other save ran before the flush: this test no longer reaches the hand-over")
            #expect(misses.isEmpty, "\(misses)")
            #expect(b.stateRow(SyncRecordID(type: .recording, entityID: t.r1))?.pending == .save)
            // The other save was collected, and the next flush makes it pending.
            #expect(b.sync.detector.hasCollected)
            #expect(await SyncRandomRun.flushAndCheck(b).isEmpty)
            #expect(b.stateRow(SyncRecordID(type: .recording, entityID: t.r2))?.pending == .save)
            await settle([t.a, b])
            #expect(t.a.recording(t.r2)?.title == "Call")
        }

        /// A change the fast path really missed (saved while `didSave` was not observed) is still reported.
        @Test func aChangeTheFastPathMissedIsStillReported() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let b = t.b
            b.sync.detector.stopObserving()
            try b.store.rename(id: t.r1, title: "Standup")
            b.sync.detector.startObserving()
            let misses = await SyncRandomRun.flushAndCheck(b)
            #expect(misses == ["unsent change \(SyncRecordID(type: .recording, entityID: t.r1))"])
        }
    }
}
