import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

@Suite("Always-on: the app environment and its launch hooks")
@MainActor
struct AlwaysOnEnvironmentTests {
    /// The setting on and its consent seen, as a user who turned it on in an earlier run left them.
    static func turnedOn(_ paths: AppPaths, _ defaults: UserDefaults) {
        let settings = AppSettings(defaults: defaults)
        settings.alwaysOn = true
        settings.alwaysOnConsentShown = true
    }

    // MARK: Launch

    /// A frozen clock, in whole seconds (`TRANSCRIBE_NOW` has no fractions), so the reach is exact.
    static func frozenNow() -> Date { Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)) }

    @Test func launchKeepsTheLastHourAndDeletesOlderSegments() async throws {
        var old: [BufferSegment] = []
        var recent: [BufferSegment] = []
        let now = Self.frozenNow()
        let h = try await AlwaysOnApp(alwaysOn: nil, now: now) { paths, defaults in
            Self.turnedOn(paths, defaults)
            old = try AlwaysOnSeed.writeBuffer(minutes: 3, endingAt: now.addingTimeInterval(-2 * 3_600),
                                               directory: paths.alwaysOnDirectory)
            recent = try AlwaysOnSeed.writeBuffer(minutes: 10, endingAt: now, directory: paths.alwaysOnDirectory)
        }
        defer { h.cleanUp() }
        #expect(h.segments.count == 13)
        #expect(await h.launchAndListen())
        // By start, run, seq and frames, not by name: the Mac compresses closed segments at launch, which renames them
        // (`ao1_….wav` to `ao2_….m4a`).
        func identity(_ s: BufferSegment) -> String { SegmentName.compressedName(for: s) }
        let kept = Set(h.segments.map(identity))
        #expect(kept.isDisjoint(with: old.map(identity)), "segments that ended over an hour ago are deleted at launch")
        #expect(Set(recent.map(identity)).isSubset(of: kept), "the last hour survives a relaunch")
        #expect(h.alwaysOn.saveChoices == [.last(minutes: 5), .all(minutes: 10)])
    }

    @Test func launchWithTheSettingOffDeletesTheFolder() async throws {
        let h = try await AlwaysOnApp(alwaysOn: nil) { paths, _ in
            try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: Date(), directory: paths.alwaysOnDirectory)
        }
        defer { h.cleanUp() }
        #expect(FileManager.default.fileExists(atPath: h.dir.path))
        await h.app.onLaunch()
        #expect(h.app.launchError == nil)
        #expect(!FileManager.default.fileExists(atPath: h.dir.path))
        #expect(h.alwaysOn.status == .off)
        #expect(await h.startCount() == 0)
    }

    /// A Debug build without always-on shares the container and the defaults with the installed app: launch leaves
    /// that app's buffer and Keep going exactly as they are.
    @Test func aBuildWithoutAlwaysOnLeavesTheBufferAlone() async throws {
        let keepFrom = Date().addingTimeInterval(-2 * 3_600)
        let h = try await AlwaysOnApp(alwaysOn: nil, inThisBuild: false) { paths, defaults in
            Self.turnedOn(paths, defaults)
            AppSettings(defaults: defaults).alwaysOnKeepFrom = keepFrom
            try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: Date().addingTimeInterval(-3 * 3_600),
                                         directory: paths.alwaysOnDirectory)
            try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: Date(), directory: paths.alwaysOnDirectory)
        }
        defer { h.cleanUp() }
        let before = Set(h.segments.map(\.name))
        #expect(before.count == 4)
        await h.app.onLaunch()
        await h.settle()
        #expect(Set(h.segments.map(\.name)) == before, "not even the old segments are pruned")
        #expect(h.app.settings.alwaysOnKeepFrom == keepFrom)
        #expect(h.alwaysOn.status == .unavailable(.debugBuild))
        #expect(await h.startCount() == 0)
    }

    @Test func theBufferHookSeedsTheRunsOwnFolderEndingNow() async throws {
        let now = Self.frozenNow()
        let h = try await AlwaysOnApp(alwaysOn: "on,buffer:20", now: now)
        defer { h.cleanUp() }
        #expect(h.app.settings.alwaysOn && h.app.settings.alwaysOnConsentShown, "`on` in a UI-test run")
        #expect(await h.launchAndListen())
        let seeded = h.segments.filter { $0.frames == AlwaysOnBuffer.segmentFrames }
        #expect(seeded.count == 20)
        let end = try #require(seeded.map(\.end).max())
        #expect(abs(end.timeIntervalSince(now)) < 0.001, "ending at the clock's now")
        // Exact under a frozen clock; with a running one the reach is 20 min plus the time since launch: "All 21 min".
        #expect(h.alwaysOn.saveChoices == [.last(minutes: 5), .last(minutes: 15), .all(minutes: 20)])
        let toast = await h.alwaysOn.save(.last(minutes: 5))
        #expect(toast.recordingID != nil)
    }

    @Test func theConsentHookStartsOffWithTheConsentUnseen() async throws {
        let h = try await AlwaysOnApp(alwaysOn: "consent") { paths, defaults in Self.turnedOn(paths, defaults) }
        defer { h.cleanUp() }
        #expect(!h.app.settings.alwaysOn && !h.app.settings.alwaysOnConsentShown)
        await h.app.onLaunch()
        #expect(h.alwaysOn.status == .off)
    }

    @Test func aPlainFakeEngineRunNeverChangesTheSettings() async throws {
        let on = try await AlwaysOnApp(alwaysOn: "on", uiTesting: false)
        defer { on.cleanUp() }
        #expect(!on.app.settings.alwaysOn && !on.app.settings.alwaysOnConsentShown)
        // A setting a fake run saved earlier (under its own keys) is still read.
        let consent = try await AlwaysOnApp(alwaysOn: "consent", uiTesting: false) { _, defaults in
            let fake = AppSettings(defaults: defaults, fakeKeyPrefix: AppSettings.fakeKeyPrefix)
            fake.alwaysOn = true
            fake.alwaysOnConsentShown = true
        }
        defer { consent.cleanUp() }
        #expect(consent.app.settings.alwaysOn && consent.app.settings.alwaysOnConsentShown)
    }

    /// A plain fake-engine run (a Debug build with `-useFakeEngine -alwaysOnDebug`) shares this Mac's defaults with the
    /// installed app, but keeps its always-on keys apart: its switch, consent and Keep going never change the installed
    /// app's, which would otherwise delete its buffer (Keep going's audio included) at its next launch.
    @Test func aPlainFakeEngineRunKeepsItsAlwaysOnKeysApart() async throws {
        let keepFrom = Date().addingTimeInterval(-2 * 3_600)
        let h = try await AlwaysOnApp(alwaysOn: nil, uiTesting: false) { paths, defaults in
            let installed = AppSettings(defaults: defaults)
            installed.alwaysOn = true
            installed.alwaysOnConsentShown = true
            installed.alwaysOnKeepFrom = keepFrom
        }
        defer { h.cleanUp() }
        let installed = { AppSettings(defaults: h.defaults) }
        #expect(!h.app.settings.alwaysOn && h.app.settings.alwaysOnKeepFrom == nil, "the installed app's keys are not read")
        await h.app.onLaunch()
        await h.alwaysOn.enable()
        #expect(await h.waitFor { h.alwaysOn.status == .listening })
        await h.alwaysOn.setKeepGoing(true)
        #expect(h.app.settings.alwaysOnKeepFrom != nil)
        #expect(installed().alwaysOnKeepFrom == keepFrom)
        await h.alwaysOn.setKeepGoing(false)
        await h.alwaysOn.disable()
        await h.settle()
        #expect(!h.app.settings.alwaysOn)
        #expect(installed().alwaysOn && installed().alwaysOnConsentShown, "the installed app's setting is unchanged")
        #expect(installed().alwaysOnKeepFrom == keepFrom, "and so is its Keep going")
    }

    // MARK: Wiring

    @Test func thePlayerSeesAlwaysOnHoldingTheSession() async throws {
        let h = try await AlwaysOnApp()
        defer { h.cleanUp() }
        #expect(!h.app.player.isCaptureActive())
        #expect(await h.launchAndListen())
        #expect(h.alwaysOn.holdsSession)
        #expect(h.app.player.isCaptureActive(), "the player never deactivates a session always-on holds")
        #expect(!h.app.recorder.isActive, "listening is not the recorder")
        await h.alwaysOn.disable()
        #expect(!h.alwaysOn.holdsSession)
        #expect(!h.app.player.isCaptureActive())
    }

    @Test func theGatesStandbyIsTheEnvironmentsController() async throws {
        let h = try await AlwaysOnApp()
        defer { h.cleanUp() }
        #expect(h.app.captureGate.standby === h.alwaysOn)
        #expect(h.alwaysOn.inThisBuild)
        let notInBuild = try AppEnvironment(config: LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine,
                                                                             LaunchConfig.argUITesting],
                                                                 environment: [:]),
                                            engine: h.fake, background: NoopBackgroundTaskBridge(),
                                            deviceIdentity: FixedDeviceIdentity("always-on-app"), seeder: nil,
                                            alwaysOnInThisBuild: false, alwaysOnConditions: FakeAlwaysOnConditions(),
                                            paths: AppPaths(root: h.root.appendingPathComponent("second")),
                                            defaults: h.defaults)
        #expect(!notInBuild.alwaysOn.inThisBuild)
    }

    @Test func theOtherCopyFactLeavesTheBufferAlone() async throws {
        let h = try await AlwaysOnApp(fact: "otherCopy") { paths, defaults in
            try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: Date().addingTimeInterval(-3 * 3_600),
                                         directory: paths.alwaysOnDirectory)
        }
        defer { h.cleanUp() }
        await h.app.onLaunch()
        #expect(h.alwaysOn.status == .unavailable(.otherCopy))
        #expect(h.segments.count == 2, "another copy's buffer is never pruned, even its old segments")
        await h.settle()
        #expect(await h.startCount() == 0)
    }

    @Test func theMacAppsOtherCopyCheckReachesAlwaysOn() async throws {
        let h = try await AlwaysOnApp()
        defer { h.cleanUp() }
        var running = true
        h.app.otherCopyRunning = { running }
        await h.app.onLaunch()
        #expect(h.alwaysOn.status == .unavailable(.otherCopy))
        running = false
        h.alwaysOn.otherCopyMayHaveQuit()
        #expect(await h.waitFor { h.alwaysOn.status == .listening })
    }

    @Test func theFakeEngineTakesItsFactFromTheConfig() async throws {
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine],
                                  environment: [LaunchConfig.envAlwaysOnFact: "call"])
        #expect(await FakeSpeechEngine(config: config, script: FakeScript.named(config.script)).alwaysOnFact == "call")
        #expect(await FakeSpeechEngine(config: config, script: FakeScript.named(config.script),
                                       alwaysOnFact: "hot").alwaysOnFact == "hot")
        let plain = LaunchConfig(arguments: [], environment: [LaunchConfig.envAlwaysOnFact: "call"])
        #expect(await FakeSpeechEngine(config: plain, script: FakeScript.named(plain.script)).alwaysOnFact == nil)
    }

    @Test func aTestRunWithoutConditionsIsNominalUntilItsConditionFactPlays() async throws {
        let quiet = try await AlwaysOnApp(conditions: nil)
        defer { quiet.cleanUp() }
        #expect(await quiet.launchAndListen())
        let h = try await AlwaysOnApp(fact: "lowPower", conditions: nil)
        defer { h.cleanUp() }
        // The fact plays 1 s after the environment is made, which under load can be before the launch has finished.
        await h.app.onLaunch()
        #expect(await h.waitFor { h.alwaysOn.status == .paused(.lowPower) })
        // The status changes at once; the stop (or a start already in flight, stopped as stale) runs on the chain.
        #expect(await h.waitFor { h.captures.open.isEmpty })
        #expect(quiet.alwaysOn.status == .listening)
    }

    @Test(arguments: [("hot", AlwaysOnStatus.PauseKind.hot), ("storage", .storage)])
    func theTestRunsConditionsPlayHeatAndStorage(_ fact: String, _ pause: AlwaysOnStatus.PauseKind) async throws {
        let conditions = TestRunAlwaysOnConditions(fact: fact, after: 0.05)
        #expect(!conditions.lowPower && conditions.thermal == .nominal && conditions.freeBytes(at: URL(fileURLWithPath: "/")) == nil)
        let fired = await wp3WaitFor(.seconds(10)) {
            pause == .hot ? conditions.thermal == .serious : conditions.freeBytes(at: URL(fileURLWithPath: "/")) != nil
        }
        #expect(fired)
        if pause == .storage {
            #expect(conditions.freeBytes(at: URL(fileURLWithPath: "/")) == TestRunAlwaysOnConditions.storageFactFree)
        }
    }

    /// Only a test run (DEBUG, where `swift test` runs) plays conditions; a plain launch reads the device's.
    @Test func onlyATestRunGetsTheTestRunsConditions() {
        let plain = LaunchConfig(arguments: [], environment: [:])
        #expect(AppEnvironment.alwaysOnConditions(config: plain) is LiveAlwaysOnConditions)
        for args in [[LaunchConfig.argUseFakeEngine], [LaunchConfig.argUITesting]] {
            let run = LaunchConfig(arguments: args, environment: [LaunchConfig.envAlwaysOnFact: "storage"])
            #expect(AppEnvironment.alwaysOnConditions(config: run) is TestRunAlwaysOnConditions)
        }
    }

    // MARK: LaunchConfig

    @Test func theAlwaysOnHooksAreReadOnlyInTestRuns() {
        let env = [LaunchConfig.envAlwaysOn: "on,consent,buffer:20", LaunchConfig.envAlwaysOnFact: "lowPower"]
        let real = LaunchConfig(arguments: [], environment: env)
        #expect(!real.alwaysOnOn && !real.alwaysOnConsent && real.alwaysOnBuffer == nil && real.alwaysOnFact == nil)

        let fake = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine], environment: env)
        #expect(!fake.alwaysOnOn, "`on` is honoured in UI tests only")
        #expect(fake.alwaysOnConsent && fake.alwaysOnBuffer == 20 && fake.alwaysOnFact == "lowPower")

        let ui = LaunchConfig(arguments: [LaunchConfig.argUITesting], environment: env)
        #expect(ui.alwaysOnOn && ui.alwaysOnConsent && ui.alwaysOnBuffer == 20 && ui.alwaysOnFact == "lowPower")
    }

    @Test(arguments: [
        ("on", true, false, nil as Int?),
        (" On , BUFFER:5 ", true, false, 5),
        ("buffer:1", false, false, 1),
        ("buffer:120", false, false, 120),
        ("buffer:0", false, false, nil),
        ("buffer:121", false, false, nil),
        ("buffer:ten,consent", false, true, nil),
        ("off,whatever", false, false, nil),
        ("", false, false, nil),
    ])
    func theAlwaysOnValueIsACommaList(_ raw: String, _ on: Bool, _ consent: Bool, _ buffer: Int?) {
        let config = LaunchConfig(arguments: [LaunchConfig.argUITesting], environment: [LaunchConfig.envAlwaysOn: raw])
        #expect(config.alwaysOnOn == on)
        #expect(config.alwaysOnConsent == consent)
        #expect(config.alwaysOnBuffer == buffer)
    }

    @Test func theFactIsOneTheFakesKnow() {
        #expect(LaunchConfig.alwaysOnFacts == Set(FakeAlwaysOnFact.allCases.map(\.rawValue)))
        for fact in FakeAlwaysOnFact.allCases {
            let config = LaunchConfig(arguments: [LaunchConfig.argUITesting],
                                      environment: [LaunchConfig.envAlwaysOnFact: " \(fact.rawValue) "])
            #expect(config.alwaysOnFact == fact.rawValue)
        }
        let unknown = LaunchConfig(arguments: [LaunchConfig.argUITesting], environment: [LaunchConfig.envAlwaysOnFact: "flood"])
        #expect(unknown.alwaysOnFact == nil)
        #expect(LaunchConfig(arguments: [LaunchConfig.argUITesting], environment: [:]).alwaysOnFact == nil)
    }

    @Test func theDebugArgumentsAreReadOnlyInDebugBuilds() {
        let args = [LaunchConfig.argAlwaysOnDebug, LaunchConfig.argAlwaysOnSessionMode, "default"]
        let config = LaunchConfig(arguments: args, environment: [:])
        #if DEBUG
        #expect(config.alwaysOnDebug)
        #expect(config.alwaysOnSessionMode == CaptureDetail.SessionMode.default)
        #expect(LaunchConfig(arguments: [LaunchConfig.argAlwaysOnSessionMode, "Measurement"], environment: [:])
            .alwaysOnSessionMode == CaptureDetail.SessionMode.measurement)
        #expect(LaunchConfig(arguments: [LaunchConfig.argAlwaysOnSessionMode, "voiceChat"], environment: [:])
            .alwaysOnSessionMode == nil)
        #expect(LaunchConfig(arguments: [LaunchConfig.argAlwaysOnSessionMode], environment: [:]).alwaysOnSessionMode == nil)
        #else
        #expect(!config.alwaysOnDebug)
        #expect(config.alwaysOnSessionMode == nil)
        #endif
        let plain = LaunchConfig(arguments: [], environment: [:])
        #expect(!plain.alwaysOnDebug && plain.alwaysOnSessionMode == nil)
    }
}
