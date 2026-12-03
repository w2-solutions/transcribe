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

            // Sync off: the check stops and no fetch follows.
            try await mac.sync.disable(removeCloudCopy: false)
            #expect(!mac.sync.isPolling)
            mac.sync.setForeground(true)   // coming to the front with sync off starts nothing
            #expect(!mac.sync.isPolling)
            try await Task.sleep(for: .milliseconds(60))
            let fetches = await mac.transport.fetchCount
            try await Task.sleep(for: .milliseconds(250))
            #expect(await mac.transport.fetchCount == fetches)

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
            #expect(sync.onPollTick != nil)
            let activeAt = try #require(rows.first?.activeAt)
            sync.onPollTick?()   // under an hour old: no write
            #expect(rows.first?.activeAt == activeAt)
        }
    }
}
