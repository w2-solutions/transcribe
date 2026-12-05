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

            // A fetch that fails while sync runs: not fetched. (The change waiting above goes out in the same round.)
            seen = []
            await t.a.transport.failNextFetch()
            await t.a.sync.syncNow()
            #expect(!seen.contains { $0.fetched })
            #expect(seen.last == SyncRoundOutcome(fetched: false, sent: true, settled: true))

            // A send whose every record fails (iCloud full): nothing was sent, and sync pauses, so not settled.
            seen = []
            await t.cloud.setQuotaFull(true)
            try t.a.store.rename(id: t.r1, title: "No room")
            await t.a.sync.syncNow()
            #expect(t.a.sync.status == .paused(.quotaFull))
            #expect(!seen.isEmpty)
            #expect(!seen.contains { $0.sent })
            #expect(seen.last == SyncRoundOutcome(fetched: true, sent: false, settled: false))
            await t.cloud.setQuotaFull(false)
            await t.a.sync.syncNow()
            #expect(seen.last == SyncRoundOutcome(fetched: true, sent: true, settled: true))

            // Sync off: a round still ends (audio's pump ran there before), never settled.
            try await t.a.sync.disable(removeCloudCopy: false)
            seen = []
            await t.a.sync.syncNow()
            #expect(seen == [SyncRoundOutcome(fetched: false, sent: false, settled: false)])
        }

        /// The start's round reaches observers added before sync starts: turning sync on (a join) ends with a round
        /// that fetched and is settled. A start that ends without running (no account) still tells them.
        @Test func theStartsRoundReachesTheObservers() async throws {
            let t = try await TwoDevices.make(syncB: false)
            defer { t.cleanup() }
            var seen: [SyncRoundOutcome] = []
            t.b.sync.addRoundObserver { seen.append($0) }
            await t.b.sync.enable()
            #expect(t.b.recording(t.r1) != nil)
            #expect(seen.last == SyncRoundOutcome(fetched: true, sent: false, settled: true))

            let signedOut = try FakeDevice("C", cloud: t.cloud, channel: CaptureChannel.mac, account: nil)
            defer { signedOut.cleanup() }
            var seenC: [SyncRoundOutcome] = []
            var settledThen: [Bool] = []
            signedOut.sync.addRoundObserver { [sync = signedOut.sync] in
                seenC.append($0)
                settledThen.append(sync.isSettled(recordingID: t.r1))
            }
            await signedOut.sync.enable()
            #expect(signedOut.sync.status == .paused(.noAccount))
            #expect(seenC == [SyncRoundOutcome(fetched: false, sent: false, settled: false)])
            #expect(settledThen == [true])   // the start has ended: nothing to wait for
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

            // A new recording sync has not sent yet (no system fields): only its own unsent changes are pending, so
            // it is settled (final review: a recording made offline is summarised at once), but a speaker's
            // unresolved link still holds it back, and so does a fetch in flight (below).
            let fresh = try a.record([SyncVoices.stranger(40)])
            await a.sync.flushAndEnqueue()
            let freshRow = try #require(a.stateRow(SyncRecordID(type: .recording, entityID: fresh)))
            #expect(freshRow.systemFields == nil && freshRow.pending == .save)
            #expect(a.sync.isSettled(recordingID: fresh))
            let freshSpeaker = try #require(a.recording(fresh)?.speakers.first?.id)
            let freshSpeakerRow = try #require(a.stateRow(SyncRecordID(type: .speaker, entityID: freshSpeaker)))
            #expect(freshSpeakerRow.pending == .save)
            freshSpeakerRow.unresolvedLinks = ["profileID": UUID().uuidString]
            #expect(!a.sync.isSettled(recordingID: fresh))
            freshSpeakerRow.unresolvedLinks = [:]
            await a.sync.syncNow()
            #expect(a.sync.isSettled(recordingID: fresh))

            // While a fetch is in flight (the finished fetch inside a sync), nothing is settled.
            var duringFetch: [Bool] = []
            a.sync.addRoundObserver { outcome in
                if outcome.fetched, !outcome.settled { duringFetch.append(a.sync.isSettled(recordingID: t.r1)) }
            }
            await a.sync.syncNow()
            #expect(duringFetch == [false])

            // Paused with sync still running (a full iCloud): nothing goes or arrives until the pause ends, so a
            // recording waiting to go does not hold anything back.
            await t.cloud.setQuotaFull(true)
            try a.store.rename(id: t.r1, title: "No room")
            await a.sync.syncNow()
            #expect(a.sync.status == .paused(.quotaFull))
            #expect(a.stateRow(SyncRecordID(type: .recording, entityID: t.r1))?.pending == .save)
            #expect(a.sync.isSettled(recordingID: t.r1))
            await t.cloud.setQuotaFull(false)
            await a.sync.syncNow()
            #expect(!a.sync.status.isPaused)
            #expect(a.sync.isSettled(recordingID: t.r1))

            // Sync off: settled, whatever waits.
            try await a.sync.disable(removeCloudCopy: false)
            try a.store.rename(id: t.r1, title: "Sync is off")
            #expect(a.sync.isSettled(recordingID: t.r1))
            #expect(a.sync.isSettled(recordingID: UUID()))
        }

        /// `isSettled` while sync starts: false until it runs (the account check and the first fetch are on their way),
        /// even for a recording sync has never seen.
        @Test func nothingIsSettledWhileSyncStarts() async throws {
            let t = try await TwoDevices.make(syncB: false)
            defer { t.cleanup() }
            let b = t.b
            let local = try b.record([SyncVoices.stranger(41)])
            #expect(b.sync.isSettled(recordingID: local))   // sync off
            // Sync on but not started yet (a launch before its start task runs, a sign-in before its start): not
            // settled either (M06 review).
            b.settings.syncEnabled = true
            #expect(!b.sync.running)
            #expect(!b.sync.isSettled(recordingID: local))
            var duringStart: [Bool] = []
            let sync = b.sync
            let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: b.context,
                                                                  queue: nil) { _ in
                MainActor.assumeIsolated {
                    if !sync.running { duringStart.append(sync.isSettled(recordingID: local)) }
                }
            }
            await b.sync.enable()
            NotificationCenter.default.removeObserver(observer)
            #expect(!duringStart.isEmpty)
            #expect(!duringStart.contains(true))
            #expect(b.sync.isSettled(recordingID: local))   // sent and agreed once it runs
        }

        /// A launch with sync on: nothing is settled before the launch (sync on, not started), nor in the same stretch
        /// as the start task's creation (the launch-end trigger), until the launch's start has run; a sign-out pause
        /// then settles everything, and signing in again unsettles it until its start runs (M06 review).
        @Test func nothingIsSettledAtLaunchUntilSyncStarts() async throws {
            let h = try SyncPollPolicyTests.Harness(platform: .mac)
            defer { h.cleanup() }
            h.app.settings.syncEnabled = true
            let sync = try #require(h.app.sync)
            let transport = try #require(h.transport)
            let any = UUID()
            #expect(!sync.isSettled(recordingID: any))   // sync on, launch has not run
            // The launch's last synchronous stretch (where the launch-end trigger runs): `isLaunched` turns true right
            // after the start task is created and before it has run. Read there, synchronously, as the trigger would.
            var atLaunchEnd: (running: Bool, starting: Bool, settled: Bool)?
            withObservationTracking { _ = h.app.isLaunched } onChange: {
                MainActor.assumeIsolated {
                    atLaunchEnd = (sync.running, sync.isStarting, sync.isSettled(recordingID: any))
                }
            }
            await h.app.onLaunch()
            let seen = try #require(atLaunchEnd)
            #expect(!seen.running && !seen.starting)   // the start task has not run yet
            #expect(!seen.settled)
            await h.app.syncLaunch?.value
            #expect(sync.running)
            #expect(await transport.fetchCount > 0)

            // Signed out: paused, so nothing waits on sync. Signed in again: not settled until the start has run.
            await transport.signOut()
            #expect(sync.status == .paused(.noAccount))
            #expect(sync.isSettled(recordingID: any))
            await transport.signIn("account-1")
            #expect(!sync.isSettled(recordingID: any))
            try await eventually { sync.running }
        }

        /// A mass-delete hold pauses sync while it still runs: nothing goes or arrives until the user answers, so a
        /// recording sync has not sent yet is settled meanwhile.
        @Test func aMassDeleteHoldSettlesEveryRecording() async throws {
            let cloud = FakeCloud()
            let a = try FakeDevice("A", cloud: cloud)
            defer { a.cleanup() }
            var ids: [UUID] = []
            for i in 0..<30 {
                ids.append(try a.record([SyncVoices.stranger(i % 20, 0.6)]))
                a.clock.advance(10)
            }
            await a.sync.enable()
            await settle([a])
            try await a.sync.disable(removeCloudCopy: false)
            a.settings.syncEnabled = true
            for id in ids.prefix(26) { try a.store.delete(id: id) }
            await a.relaunch()
            await a.sync.start()
            #expect(a.sync.status == .paused(.massDelete))
            let fresh = try a.record([SyncVoices.stranger(45)])
            #expect(a.sync.isSettled(recordingID: fresh))
            await a.sync.resolveMassDelete(confirm: true)
            #expect(!a.sync.status.isPaused)
            await a.sync.flushAndEnqueue()
            await a.sync.syncNow()
            #expect(a.sync.isSettled(recordingID: fresh))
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

            // A local edit while a sync's send is in flight (outside any apply) is local; the send result that follows
            // is applied as remote.
            var inHook = false
            var hookSaves: [Bool] = []
            let hookObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: t.a.context,
                                                                      queue: nil) { _ in
                MainActor.assumeIsolated { if inHook { hookSaves.append(sync.isApplyingRemote) } }
            }
            defer { NotificationCenter.default.removeObserver(hookObserver) }
            let a = t.a
            await t.a.transport.setSendHook { @MainActor in
                inHook = true
                try? a.store.rename(id: t.r2, title: "Renamed during the send")
                inHook = false
            }
            try t.a.store.rename(id: t.r1, title: "Sent by a sync")
            saves = []
            await t.a.sync.syncNow()
            #expect(hookSaves == [false])
            #expect(saves.contains(true))   // the send result
            #expect(!sync.isApplyingRemote)

            // A send result's merge (the server changed the record meanwhile) saves as remote. The Mac changes another
            // group (favourite) than the iPhone (title), so the merge visibly takes the Mac's favourite and keeps the
            // iPhone's title; every save it makes reads as remote (M06 review: a system-field save alone would also
            // have read true).
            await t.a.sync.syncNow()
            #expect(t.a.recording(t.r1)?.isFavourite == false)
            try t.b.store.setFavourite(id: t.r1, true)
            await t.b.sync.syncNow()
            try t.a.store.rename(id: t.r1, title: "iPhone second")
            await t.a.sync.flushAndEnqueue()
            // Saves that change library data (not only sync's own bookkeeping, such as the engine state a
            // `.stateUpdate` writes after every send), and whether each read as remote.
            var librarySaves: [Bool] = []
            let bookkeeping: Set<String> = ["SyncAccountState", "SyncRecordState"]
            let libraryObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave,
                                                                         object: t.a.context, queue: nil) { note in
                let keys = [ModelContext.NotificationKey.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
                let ids = keys.flatMap { note.userInfo?[$0.rawValue] as? [PersistentIdentifier] ?? [] }
                let library = ids.contains { !bookkeeping.contains($0.entityName) }
                MainActor.assumeIsolated { if library { librarySaves.append(sync.isApplyingRemote) } }
            }
            defer { NotificationCenter.default.removeObserver(libraryObserver) }
            try await t.a.transport.sendChanges()   // the engine's own send meets the server's newer copy
            #expect(t.a.recording(t.r1)?.isFavourite == true)   // merged in from the server's copy
            #expect(t.a.recording(t.r1)?.title == "iPhone second")
            #expect(!librarySaves.isEmpty)                 // the merge wrote the recording
            #expect(!librarySaves.contains(false))         // and every such save read as remote
            #expect(!sync.isApplyingRemote)
        }
    }
}
