import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// When the 60 s check runs (Liam, 2026-12-03): the Mac checks whenever sync runs, with no window and behind other
    /// apps (`pollsWhileRunning`); the iPhone only while in front. Never while sync is off, stopped or paused. Push
    /// registration follows the sync switch without a window.
    @Suite("Sync: the 60 s check and push registration")
    @MainActor
    struct SyncPollPolicyTests {
        /// The Mac: sync runs, the app never came to the front (no window) and then resigned active; a change made on
        /// the iPhone still arrives by the check, and every tick reaches the heartbeat hook.
        @Test func theMacKeepsCheckingBehindOtherApps() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let mac = t.b
            mac.sync.foregroundPollInterval = .milliseconds(40)
            mac.sync.minRefreshGap = .zero
            var ticks = 0
            mac.sync.onPollTick = { ticks += 1 }
            #expect(!mac.sync.isPolling)
            mac.sync.pollsWhileRunning = true
            #expect(mac.sync.isPolling)   // sync runs: the check starts without any setForeground
            defer { mac.sync.pollsWhileRunning = false }

            try t.a.store.rename(id: t.r1, title: "Renamed on the iPhone")
            await t.a.sync.syncNow()
            try await eventually { mac.recording(t.r1)?.title == "Renamed on the iPhone" }
            #expect(ticks > 0)

            // Behind other apps: resigning active changes only audio's state; the check carries on.
            mac.sync.setForeground(false)
            #expect(mac.sync.isPolling)
            let fetches = await mac.transport.fetchCount
            try t.a.store.rename(id: t.r1, title: "Renamed again")
            await t.a.sync.syncNow()
            try await eventually { mac.recording(t.r1)?.title == "Renamed again" }
            #expect(await mac.transport.fetchCount > fetches)

            // Coming to the front again keeps one check (no second loop) and fetches at once.
            mac.sync.setForeground(true)
            #expect(mac.sync.isPolling)
        }

        /// The Mac's check behind other apps is for records only (`audio-sync.md`: no audio timer or background
        /// polling): its rounds, and the finished fetches inside them, pump no audio. A push still does, and in front
        /// the check's rounds pump as before.
        @Test func theBackgroundCheckPumpsNoAudio() async throws {
            let cloud = FakeCloud()
            let mac = try FakeDevice("Mac", cloud: cloud, channel: CaptureChannel.mac, audio: true, platform: .mac)
            defer { mac.cleanup() }
            await mac.sync.enable()
            #expect(mac.sync.audioPumpCount > 0)   // the start's round pumps, as before
            mac.sync.foregroundPollInterval = .milliseconds(40)
            mac.sync.minRefreshGap = .zero
            var ticks = 0
            mac.sync.onPollTick = { ticks += 1 }
            mac.sync.pollsWhileRunning = true
            defer { mac.sync.pollsWhileRunning = false }
            #expect(mac.sync.isPolling)

            // Behind other apps (never in front): checks fetch, and pump nothing.
            let pumps = mac.sync.audioPumpCount
            let fetches = await mac.transport.fetchCount
            try await eventually { ticks >= 4 }
            try await Task.sleep(for: .milliseconds(30))   // the last tick's round ends
            #expect(await mac.transport.fetchCount >= fetches + 2)
            #expect(mac.sync.audioPumpCount == pumps)

            // A push behind other apps still pumps (an existing trigger).
            await mac.sync.remoteChangeNotified()
            #expect(mac.sync.audioPumpCount > pumps)

            // In front, the check's rounds pump as before.
            mac.sync.setForeground(true)
            try await eventually { ticks >= 6 }
            let inFront = mac.sync.audioPumpCount
            let seen = ticks
            try await eventually { ticks >= seen + 3 }
            #expect(mac.sync.audioPumpCount > inFront)

            // Behind other apps again: no pumps from the check.
            mac.sync.setForeground(false)
            try await Task.sleep(for: .milliseconds(30))
            let behind = mac.sync.audioPumpCount
            let seenBehind = ticks
            try await eventually { ticks >= seenBehind + 3 }
            try await Task.sleep(for: .milliseconds(30))
            #expect(mac.sync.audioPumpCount == behind)
        }

        /// Only the check's own rounds are records-only (M06 review): a local change sent while a check round out of the
        /// front is in flight still pumps audio, and so does the engine's own send of a new recording, so its audio
        /// does not wait for the front (`theBackgroundCheckPumpsNoAudio` covers the check's own rounds).
        @Test func aSendDuringABackgroundCheckStillPumpsAudio() async throws {
            let cloud = FakeCloud()
            let mac = try FakeDevice("Mac", cloud: cloud, channel: CaptureChannel.mac, audio: true, platform: .mac)
            defer { mac.cleanup() }
            await mac.sync.enable()
            #expect(!mac.sync.inFront)   // behind other apps: never came to the front
            let sync = mac.sync
            var inCheck = 0, afterLocal = 0, afterEngine = 0
            var local: UUID?, engine: UUID?
            await mac.transport.setFetchHook { @MainActor in
                // Inside the check round's fetch: a recording made now goes by the debounced send of local changes.
                inCheck = sync.audioPumpCount
                sync.debounce = .milliseconds(1)
                local = try? mac.record([SyncVoices.stranger(3)])
                try? await eventually { sync.audioPumpCount > inCheck }
                afterLocal = sync.audioPumpCount
                // The engine's own send of another new recording, still inside the check round.
                sync.debounce = .seconds(3600)
                engine = try? mac.record([SyncVoices.stranger(4)])
                await sync.flushAndEnqueue()
                try? await mac.transport.sendChanges()
                afterEngine = sync.audioPumpCount
            }
            await sync.sync(fullScan: false, backgroundCheck: true)
            let local1 = try #require(local), engine1 = try #require(engine)
            #expect(afterLocal > inCheck)        // the local send's round end and its result pumped
            #expect(afterEngine > afterLocal)    // the engine's send result saved a recording: pumped
            #expect(mac.stateRow(SyncRecordID(type: .recording, entityID: local1))?.systemFields != nil)
            #expect(mac.stateRow(SyncRecordID(type: .recording, entityID: engine1))?.systemFields != nil)
            // Both recordings' audio went up behind other apps, without the front or a later push.
            var waited = 0
            while await AudioScenario.markerIDs(cloud) != [local1, engine1], waited < 250 {
                try await Task.sleep(for: .milliseconds(20))
                waited += 1
            }
            #expect(await AudioScenario.markerIDs(cloud) == [local1, engine1])
            #expect(await AudioScenario.blobIDs(cloud) == [local1, engine1])
        }

        /// The Mac follows the app becoming and resigning active from the environment, not from a window
        /// (`followAppActivation`, M06 review): with the main window closed and another open, resigning still reaches
        /// sync, so the check's rounds behind other apps stay records-only.
        @Test func activationIsFollowedWithoutAWindow() async throws {
            let h = try Harness(platform: .mac)
            defer { h.cleanup() }
            let sync = try #require(h.app.sync)
            let center = NotificationCenter()
            let became = Notification.Name("test.becameActive"), resigned = Notification.Name("test.resignedActive")
            h.app.followAppActivation(center: center, becameActive: became, resignedActive: resigned)
            #expect(!sync.inFront)
            center.post(name: became, object: nil)
            try await eventually { sync.inFront }
            center.post(name: resigned, object: nil)
            try await eventually { !sync.inFront }
            // In UI tests sync never follows the front (as `syncForeground`).
            let ui = try Harness(platform: .mac, uiTesting: true)
            defer { ui.cleanup() }
            ui.app.followAppActivation(center: center, becameActive: became, resignedActive: resigned)
            center.post(name: became, object: nil)
            try await Task.sleep(for: .milliseconds(50))
            #expect(ui.app.sync?.inFront == false)
        }

        /// The iPhone: no check while sync runs out of the front; in front it checks; leaving the front stops it.
        @Test func theIPhoneStopsInTheBackground() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let phone = t.a
            phone.sync.foregroundPollInterval = .milliseconds(40)
            phone.sync.minRefreshGap = .zero
            #expect(!phone.sync.pollsWhileRunning)
            #expect(!phone.sync.isPolling)
            // A sync round while in the background starts no check.
            await phone.sync.syncNow()
            #expect(!phone.sync.isPolling)

            phone.sync.setForeground(true)
            #expect(phone.sync.isPolling)
            try t.b.store.rename(id: t.r1, title: "Renamed on the Mac")
            await t.b.sync.syncNow()
            try await eventually { phone.recording(t.r1)?.title == "Renamed on the Mac" }

            phone.sync.setForeground(false)
            #expect(!phone.sync.isPolling)
            // A round after leaving the front does not start it again.
            await phone.sync.syncNow()
            #expect(!phone.sync.isPolling)
            try await Task.sleep(for: .milliseconds(60))
            let fetches = await phone.transport.fetchCount
            try await Task.sleep(for: .milliseconds(250))
            #expect(await phone.transport.fetchCount == fetches)
        }

        /// The Mac's check stops when sync is turned off, while sync is paused (a full iCloud, a sign-out), and starts
        /// again when the pause ends or sync runs again.
        @Test func pollStopsWhenSyncStops() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let mac = t.b
            mac.sync.foregroundPollInterval = .milliseconds(40)
            mac.sync.minRefreshGap = .zero
            mac.sync.pollsWhileRunning = true
            defer { mac.sync.pollsWhileRunning = false }
            #expect(mac.sync.isPolling)

            // A full iCloud pauses sync: no check; the pause ending (Sync Now) starts it again.
            await t.cloud.setQuotaFull(true)
            try mac.store.rename(id: t.r1, title: "No room")
            await mac.sync.syncNow()
            #expect(mac.sync.status == .paused(.quotaFull))
            #expect(!mac.sync.isPolling)
            await t.cloud.setQuotaFull(false)
            await mac.sync.syncNow()
            #expect(!mac.sync.status.isPaused)
            #expect(mac.sync.isPolling)

            // Signed out: paused, no check; signed in again: it runs again.
            await mac.transport.signOut()
            #expect(mac.sync.status == .paused(.noAccount))
            #expect(!mac.sync.isPolling)
            await mac.transport.signIn("account-1")
            try await eventually { mac.sync.isPolling }

            // Sync off: the check stops and no tick follows (a stopped transport could never count a fetch, so the
            // ticks are what is counted).
            var ticks = 0
            mac.sync.onPollTick = { ticks += 1 }
            try await eventually { ticks > 0 }   // the hook is reached while the check runs
            try await mac.sync.disable(removeCloudCopy: false)
            #expect(!mac.sync.isPolling)
            mac.sync.setForeground(true)   // coming to the front with sync off starts nothing
            #expect(!mac.sync.isPolling)
            let stoppedAt = ticks
            try await Task.sleep(for: .milliseconds(250))
            #expect(ticks == stoppedAt)

            // Sync on again: the check is back.
            await mac.sync.enable()
            #expect(mac.sync.isPolling)
        }

        /// Push registration follows the switch with no window: on at the start registers once, turning it off
        /// registers nothing, turning it on again registers again. Without a sync coordinator, or in UI tests, it never
        /// registers.
        @Test func pushRegistrationFollowsTheSyncSwitch() async throws {
            let settings = AppSettings(defaults: UserDefaults(suiteName: "push-\(UUID().uuidString)")!)
            var registered = 0
            let registration = PushRegistration(settings: settings) { registered += 1 }
            registration.start()
            #expect(registered == 0)   // off: nothing registers with APNs

            settings.syncEnabled = true
            try await eventually { registered == 1 }
            settings.syncEnabled = false
            try await Task.sleep(for: .milliseconds(50))
            #expect(registered == 1)
            settings.syncEnabled = true
            try await eventually { registered == 2 }
            // A second start changes nothing.
            registration.start()
            try await Task.sleep(for: .milliseconds(50))
            #expect(registered == 2)

            // Already on when it starts: registers at once.
            let onAlready = AppSettings(defaults: UserDefaults(suiteName: "push-\(UUID().uuidString)")!)
            onAlready.syncEnabled = true
            var count = 0
            PushRegistration(settings: onAlready) { count += 1 }.start()
            #expect(count == 1)

            // The environment's gate: UI tests (a fake iCloud) and a build without sync never register.
            let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting], environment: [:])
            let app = try AppEnvironment(config: config, engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                         background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("ui-test"),
                                         seeder: nil, syncTransport: FakeTransport(cloud: FakeCloud()))
            defer { try? FileManager.default.removeItem(at: app.paths.root) }
            app.settings.syncEnabled = true
            defer { app.settings.syncEnabled = false }
            var appRegistered = 0
            app.followSyncSwitchForPushes { appRegistered += 1 }
            #expect(appRegistered == 0)
        }

        /// The environment registers for pushes outside UI tests, with a sync coordinator: at once when sync is on,
        /// once only for a second call, again each time sync is turned on; never while it is off; and never in a
        /// build without sync.
        @Test func theEnvironmentRegistersForPushesWhileSyncIsOn() async throws {
            let h = try Harness()
            defer { h.cleanup() }
            h.app.settings.syncEnabled = true
            var registered = 0
            h.app.followSyncSwitchForPushes { registered += 1 }
            #expect(registered == 1)
            h.app.followSyncSwitchForPushes { registered += 100 }   // a second call adds nothing
            #expect(registered == 1)
            h.app.settings.syncEnabled = false
            try await Task.sleep(for: .milliseconds(50))
            #expect(registered == 1)
            h.app.settings.syncEnabled = true
            try await eventually { registered == 2 }

            // Off at the start: nothing until it is turned on.
            let off = try Harness()
            defer { off.cleanup() }
            var offRegistered = 0
            off.app.followSyncSwitchForPushes { offRegistered += 1 }
            try await Task.sleep(for: .milliseconds(50))
            #expect(offRegistered == 0)
            off.app.settings.syncEnabled = true
            try await eventually { offRegistered == 1 }

            // A build without sync (no transport) never registers.
            let noSync = try Harness(transport: false)
            defer { noSync.cleanup() }
            #expect(noSync.app.sync == nil)
            noSync.app.settings.syncEnabled = true
            var noSyncRegistered = 0
            noSync.app.followSyncSwitchForPushes { noSyncRegistered += 1 }
            try await Task.sleep(for: .milliseconds(50))
            #expect(noSyncRegistered == 0)
        }

        /// The Mac's check runs whenever sync runs (`pollsWhileRunning`), set by the environment from the platform: on
        /// the Mac outside UI tests only.
        @Test func onlyTheMacPollsWhileRunning() throws {
            let mac = try Harness(platform: .mac)
            defer { mac.cleanup() }
            #expect(mac.app.sync?.pollsWhileRunning == true)
            let phone = try Harness(platform: .iPhone)
            defer { phone.cleanup() }
            #expect(phone.app.sync?.pollsWhileRunning == false)
            let iPad = try Harness(platform: .iPad)
            defer { iPad.cleanup() }
            #expect(iPad.app.sync?.pollsWhileRunning == false)
            let macUITest = try Harness(platform: .mac, uiTesting: true)
            defer { macUITest.cleanup() }
            #expect(macUITest.app.sync?.pollsWhileRunning == false)
        }

        /// The environment wires the heartbeat: launch writes this device's record, and the check's tick reaches it.
        @Test func theHeartbeatIsWiredAtLaunchAndAtTheTick() async throws {
            let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting], environment: [:])
            let app = try AppEnvironment(config: config, engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                         background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("ui-test"),
                                         seeder: nil, syncTransport: FakeTransport(cloud: FakeCloud()), appVersion: "9.9")
            defer { try? FileManager.default.removeItem(at: app.paths.root) }
            #expect(try app.container.mainContext.fetch(FetchDescriptor<LibraryDevice>()).isEmpty)
            await app.onLaunch()
            let rows = try app.container.mainContext.fetch(FetchDescriptor<LibraryDevice>())
            #expect(rows.count == 1 && rows.first?.appVersion == "9.9")
            let sync = try #require(app.sync)
            let row = try #require(rows.first)
            let now = app.clock.now
            /// The row was written just now (the environment's clock may run).
            func written() -> Bool { row.activeAt >= now.addingTimeInterval(-1) }

            // The check's tick: under an hour old, no write; over an hour, a write.
            row.activeAt = now.addingTimeInterval(-20 * 60)
            try app.container.mainContext.save()
            sync.onPollTick?()
            #expect(row.activeAt == now.addingTimeInterval(-20 * 60))
            row.activeAt = now.addingTimeInterval(-2 * 3600)
            try app.container.mainContext.save()
            sync.onPollTick?()
            #expect(written())

            // The Mac coming to the front (`syncForeground`): over 15 minutes old, a write; under, none.
            row.activeAt = now.addingTimeInterval(-10 * 60)
            try app.container.mainContext.save()
            app.syncForeground(true)
            #expect(row.activeAt == now.addingTimeInterval(-10 * 60))
            row.activeAt = now.addingTimeInterval(-20 * 60)
            try app.container.mainContext.save()
            app.syncForeground(true)
            #expect(written())
            row.activeAt = now.addingTimeInterval(-20 * 60)
            try app.container.mainContext.save()
            app.syncForeground(false)   // resigning writes nothing
            #expect(row.activeAt == now.addingTimeInterval(-20 * 60))

            // The iPhone coming to the front (`onPhase(.active)`): over 15 minutes old, a write.
            row.activeAt = now.addingTimeInterval(-20 * 60)
            try app.container.mainContext.save()
            await app.onPhase(.active)
            #expect(written())
            #expect(try app.container.mainContext.fetch(FetchDescriptor<LibraryDevice>()).count == 1)
        }

        /// A fake-engine environment outside UI tests (or in them), in a folder and defaults suite of its own, with a
        /// fake iCloud transport unless `transport` is false.
        @MainActor
        final class Harness {
            let app: AppEnvironment
            let root: URL
            let suite: String
            /// The fake iCloud transport (nil with `transport` false).
            let transport: FakeTransport?

            init(platform: DevicePlatform = .iPhone, uiTesting: Bool = false, transport: Bool = true) throws {
                var arguments = [LaunchConfig.argUseFakeEngine]
                if uiTesting { arguments.append(LaunchConfig.argUITesting) }
                let config = LaunchConfig(arguments: arguments, environment: [:])
                root = FileManager.default.temporaryDirectory.appendingPathComponent("poll-env-\(UUID().uuidString)",
                                                                                     isDirectory: true)
                suite = "poll-env-\(UUID().uuidString)"
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                let fake = transport ? FakeTransport(cloud: FakeCloud()) : nil
                self.transport = fake
                app = try AppEnvironment(config: config,
                                         engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                         background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("poll-env"),
                                         seeder: nil, syncTransport: fake,
                                         paths: AppPaths(root: root), defaults: UserDefaults(suiteName: suite)!,
                                         platform: platform)
            }

            func cleanup() {
                try? FileManager.default.removeItem(at: root)
                UserDefaults().removePersistentDomain(forName: suite)
            }
        }
    }
}
