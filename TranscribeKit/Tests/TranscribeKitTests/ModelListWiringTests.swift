import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// How the environment connects the model list (`model-providers.md` §4 "Wiring"): the Mac's sleep, wake and quit
/// write `away` (D8), the poll tick sends what the reporter held back, a round's end adopts the account's list once,
/// the server app answer is the per-Mac key, and the hardware name is cut to its family (D19).
@Suite("Model list wiring", .serialized)
@MainActor
struct ModelListWiringTests {
    static let willSleep = Notification.Name("test.willSleep")
    static let didWake = Notification.Name("test.didWake")

    func storedReport(_ s: SummaryApp) throws -> DeviceReport? {
        let id = try #require(s.store.deviceRecordID)
        return ModelRowCodec.decodeReport(try s.store.deviceRow(id)?.modelsData)
    }

    @Test func theMacsSleepWakeAndQuitWriteAway() async throws {
        let s = try SummaryApp(platform: .mac)
        defer { s.cleanUp() }
        await s.launch()
        #expect(try storedReport(s)?.away == false)
        let center = NotificationCenter()
        s.app.followSystemSleep(center: center, willSleep: Self.willSleep, didWake: Self.didWake)
        s.app.followSystemSleep(center: center, willSleep: Self.willSleep, didWake: Self.didWake)   // adds nothing
        // Alone (no sync, no other device): sleep, wake and quit write nothing, and the quit does not wait (D8).
        let id = try #require(s.store.deviceRecordID)
        let alone = try #require(try s.store.deviceRow(id)).activeAt
        s.clock.advance(5)
        center.post(name: Self.willSleep, object: nil)
        center.post(name: Self.didWake, object: nil)
        #expect(s.app.prepareToQuit() == nil)
        #expect(try storedReport(s)?.away == false && (try s.store.deviceRow(id))?.activeAt == alone)

        // Another device that may wait on this Mac: sync on, and its row came from the zone.
        s.app.heartbeat.sync = { HeartbeatSyncState(syncOn: true, account: "account", listReady: true) }
        let otherID = UUID()
        let other = LibraryDevice(id: otherID, kind: CaptureChannel.iphone, appVersion: "0.6.0", summarizerRaw: "ready",
                                  now: s.clock.date)
        s.context.insert(other)
        let state = SyncRecordState(recordName: SyncRecordID(type: .device, entityID: otherID).recordName, type: .device,
                                    entityID: otherID, now: s.clock.date)
        state.systemFields = Data([1])
        s.context.insert(state)
        try s.context.save()
        center.post(name: Self.willSleep, object: nil)
        #expect(try storedReport(s)?.away == true)
        center.post(name: Self.didWake, object: nil)
        #expect(try storedReport(s)?.away == false)
        // Quitting writes `away`, and the task ends once the send has ended (no sync here: at once).
        let quit = try #require(s.app.prepareToQuit())
        await quit.value
        #expect(try storedReport(s)?.away == true)
        // Already away: nothing written, quit at once.
        #expect(s.app.prepareToQuit() == nil)
    }

    /// With a clock that moves on every read (as the system clock does), a rebuild of the list with nothing new leaves
    /// it as it is, so the jobs' observation of the list does not wake itself: one `ranking.refresh()` and one pump
    /// cause a bounded number of `followSettings` runs, not an endless chain on the main actor.
    @Test func aMovingClockNeitherChangesTheListNorLoopsTheJobs() async throws {
        let d = try FakeDevice("moving", cloud: FakeCloud(), channel: CaptureChannel.mac, platform: .mac)
        defer { d.cleanup() }
        let moving = AppClock { Date() }
        let local = FakeLocalModelSource(rows: [LocalRow(key: .local(.ollama, "qwen3:14b"), status: .ready,
                                                         displayName: "qwen3:14b")])
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192)),
                                          local: local, platform: .mac)
        let heartbeat = DeviceHeartbeat(store: d.store, appVersion: "0.6.0")
        let ranking = ModelRanking(store: d.store, providers: providers, heartbeat: heartbeat, settings: d.settings,
                                   clock: moving)
        // No row of its own yet: the list is still the same at every rebuild.
        let first = ranking.effective
        #expect(first.rows.count == 2)
        try await Task.sleep(for: .milliseconds(20))
        ranking.refresh()
        #expect(ranking.effective == first)

        let jobs = SummaryJobs(store: d.store, settings: d.settings, ranking: ranking, sync: nil, clock: moving,
                               conditions: FakeAlwaysOnConditions(), platform: .mac)
        jobs.hashes.delay = .zero
        jobs.sleep = ManualSleeper().sleep
        jobs.launched()
        // Its row is written; a row turning ready later keeps the time it was first seen ready.
        heartbeat.noteLaunch()
        ranking.refresh()
        for _ in 0..<50 { await Task.yield() }
        let settled = ranking.effective
        let follows = jobs.settingsFollows
        try await Task.sleep(for: .milliseconds(20))
        ranking.refresh()
        jobs.pump()
        for _ in 0..<200 { await Task.yield() }
        #expect(ranking.effective == settled)
        #expect(jobs.settingsFollows - follows <= 1, "followSettings ran \(jobs.settingsFollows - follows) times")
        local.setStatus(.notRunning, of: .local(.ollama, "qwen3:14b"))
        local.setStatus(.ready, of: .local(.ollama, "qwen3:14b"))
        let back = ranking.effective
        try await Task.sleep(for: .milliseconds(20))
        ranking.refresh()
        #expect(ranking.effective == back)
    }

    @Test func quittingWaitsAtMostTheLimit() async {
        let never = Task<Void, Never> { _ = try? await Task.sleep(for: .seconds(60)) }
        defer { never.cancel() }
        let start = ContinuousClock.now
        await AppEnvironment.wait(for: never, atMost: .milliseconds(50))
        #expect(ContinuousClock.now - start < .seconds(5))
        let quick = Task {}
        await AppEnvironment.wait(for: quick, atMost: .seconds(60))
        #expect(AppEnvironment.quitSendLimit == .seconds(3))
    }

    @Test func theServerAppAnswerIsThePerMacKey() throws {
        let s = try SummaryApp(platform: .mac)
        defer { s.cleanUp() }
        #expect(s.jobs.serverAppAnswer(.ollama) == .ask)
        s.app.settings.serverApps = ["ollama": "open", "lmstudio": "never"]
        #expect(s.jobs.serverAppAnswer(.ollama) == .open && s.jobs.serverAppAnswer(.lmstudio) == .never)
        // No opener in a fake-engine or UI-test run unless one is passed.
        #expect(s.jobs.opener == nil)
        let opener = FakeServerAppOpener()
        let t = try SummaryApp(platform: .mac, opener: opener)
        defer { t.cleanUp() }
        #expect(t.jobs.opener != nil)
    }

    /// The poll tick sends what the reporter held back by its 60 s gap, then the heartbeat's tick.
    @Test func thePollTickFlushesTheReporter() async throws {
        let d = try FakeDevice("tick", cloud: FakeCloud(), channel: CaptureChannel.mac, platform: .mac)
        defer { d.cleanup() }
        let local = FakeLocalModelSource(rows: [LocalRow(key: .local(.ollama, "qwen3:14b"), status: .ready,
                                                         displayName: "qwen3:14b")])
        d.startSummaries(local: local)
        let id = try #require(d.store.deviceRecordID)
        func keys() -> [String] { ModelRowCodec.decodeReport((try? d.store.deviceRow(id))?.modelsData)?.rows.map(\.k) ?? [] }
        #expect(keys().contains(ModelKey.local(.ollama, "qwen3:14b").raw))
        d.clock.advance(10)
        local.setRows([])
        d.jobs.refreshCapability()
        #expect(keys().count == 2, "held back by the 60 s gap")
        d.clock.advance(ModelReporter.reportGap)
        d.sync.onPollTick?()
        #expect(keys() == ["apple"])
    }

    /// The device's label is read off the main actor and goes out with the next write.
    @Test func theDeviceNameReachesTheReport() async throws {
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting], environment: [:])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wiring-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let env = try AppEnvironment(config: config, engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                     background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("wiring"),
                                     seeder: nil, paths: AppPaths(root: root),
                                     defaults: UserDefaults(suiteName: "wiring-\(UUID().uuidString)")!, platform: .mac,
                                     languageProvider: FakeLanguageProvider(), deviceName: { "Mac mini" })
        #expect(await wp3WaitFor(.seconds(10)) { env.reporter?.name == "Mac mini" })
    }

    @Test func theHardwareNameIsCutToItsFamily() {
        #expect(HardwareName.family("MacBook Pro (14-inch, 2023)") == "MacBook Pro")
        #expect(HardwareName.family("Mac mini") == "Mac mini")
        #expect(HardwareName.family("  ") == nil)
        #expect(HardwareName.family(Data("iMac (24-inch, 2024)\u{0}junk".utf8)) == "iMac")
        #expect(HardwareName.family(String(repeating: "x", count: 60))?.count == 40)
    }
}
