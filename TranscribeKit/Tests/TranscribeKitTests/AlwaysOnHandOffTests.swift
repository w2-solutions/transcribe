import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

// MARK: - Test support

/// The fake engine, except that the microphone permission can be refused once (`denyPermissionOnce`), as a user who
/// turned access off in Settings would see at the recorder's next check, while always-on's capture still starts.
final class HandOffEngine: SpeechEngine, Sendable {
    let base: FakeSpeechEngine
    private let denyNext = Mutex(false)

    init(base: FakeSpeechEngine) { self.base = base }

    /// The next `microphonePermission()` reads `.denied`.
    func denyPermissionOnce() { denyNext.withLock { $0 = true } }

    var info: EngineInfo { base.info }
    func modelStatus() async -> ModelStatus { await base.modelStatus() }
    func prepareModels() async throws { try await base.prepareModels() }
    func prepareModels(onEvent: @escaping @Sendable (PrepareEvent) -> Void) async throws {
        try await base.prepareModels(onEvent: onEvent)
    }
    func microphonePermission() async -> MicPermission {
        if denyNext.withLock({ d in defer { d = false }; return d }) { return .denied }
        return await base.microphonePermission()
    }
    func requestMicrophonePermission() async -> Bool { await base.requestMicrophonePermission() }
    func startRecording(_ request: RecordingRequest) async throws -> any LiveRecording {
        try await base.startRecording(request)
    }
    func startAlwaysOn(_ request: AlwaysOnRequest) async throws -> any AlwaysOnCapture {
        try await base.startAlwaysOn(request)
    }
    func transcribe(_ audio: URL, language: LanguageHint, progress: @escaping @Sendable (Double) -> Void) async throws -> [TimedWord] {
        try await base.transcribe(audio, language: language, progress: progress)
    }
    func separateSpeakers(_ audio: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> SpeakerSeparation {
        try await base.separateSpeakers(audio, progress: progress)
    }
    func embedVoice(_ audio: URL, spans: [TimeRange]) async throws -> [VoiceVector] {
        try await base.embedVoice(audio, spans: spans)
    }
}

/// The fake engine, held weakly by the captures it makes (their calls go into its log).
final class WeakFakeEngine: Sendable {
    weak let engine: FakeSpeechEngine?
    init(_ engine: FakeSpeechEngine) { self.engine = engine }
}

/// A whole `AppEnvironment` over the fake engine (instant speed) whose always-on captures are
/// `ScriptedAlwaysOnCapture`s logging into the engine's `callLog` ("alwaysOn.stop", …), with a folder, a defaults suite
/// and nominal conditions of its own (UI-test runs otherwise share one folder and one suite per process).
@MainActor
final class AlwaysOnApp {
    let fake: FakeSpeechEngine
    let engine: HandOffEngine
    /// The conditions given to the environment; nil lets it choose (a test run's nominal conditions).
    let conditions: FakeAlwaysOnConditions?
    let captures = ScriptedCaptures()
    let root: URL
    let suite: String
    let defaults: UserDefaults
    let app: AppEnvironment

    /// `alwaysOn`: the `TRANSCRIBE_ALWAYS_ON` value ("on", "on,buffer:20", …); nil leaves it unset. `prepare` runs on
    /// the folder and the defaults before the environment is made (a buffer left by a last run, a saved setting).
    /// `now` freezes the environment's clock there (`TRANSCRIBE_NOW`, whole seconds). `stopHold`, when given, holds
    /// every scripted capture's `stop()` at its start until the gate opens ("alwaysOn.stop" is logged on arrival).
    init(alwaysOn: String? = "on", fact: String? = nil, uiTesting: Bool = true, scripted: Bool = true, now: Date? = nil,
         conditions: FakeAlwaysOnConditions? = FakeAlwaysOnConditions(), stopHold: AsyncGate? = nil,
         inThisBuild: Bool = true,
         prepare: (_ paths: AppPaths, _ defaults: UserDefaults) throws -> Void = { _, _ in }) async throws {
        var environment = [LaunchConfig.envSpeed: FakeSpeed.instant.rawValue]
        if let alwaysOn { environment[LaunchConfig.envAlwaysOn] = alwaysOn }
        if let fact { environment[LaunchConfig.envAlwaysOnFact] = fact }
        if let now { environment[LaunchConfig.envNow] = ISO8601DateFormatter().string(from: now) }
        var arguments = [LaunchConfig.argUseFakeEngine]
        if uiTesting { arguments.append(LaunchConfig.argUITesting) }
        let config = LaunchConfig(arguments: arguments, environment: environment)
        root = FileManager.default.temporaryDirectory.appendingPathComponent("alwayson-app-\(UUID().uuidString)",
                                                                             isDirectory: true)
        suite = "alwayson-app-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        let paths = AppPaths(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try prepare(paths, defaults)
        fake = FakeSpeechEngine(config: config, script: FakeScript.named(config.script))
        if scripted {
            let captures = self.captures
            let engineRef = WeakFakeEngine(fake)
            await fake.setAlwaysOnFactory { request in
                let capture = ScriptedAlwaysOnCapture(request: request, onCall: { call in
                    await engineRef.engine?.log("alwaysOn.\(call)")
                    if call == "stop", let stopHold { await stopHold.wait() }
                })
                captures.append(capture)
                return capture
            }
        }
        engine = HandOffEngine(base: fake)
        self.conditions = conditions
        app = try AppEnvironment(config: config, engine: engine, background: NoopBackgroundTaskBridge(),
                                 deviceIdentity: FixedDeviceIdentity("always-on-app"), seeder: nil,
                                 alwaysOnInThisBuild: inThisBuild, alwaysOnConditions: conditions,
                                 alwaysOnSeeder: { minutes, end, directory in
                                     try AlwaysOnSeed.writeBuffer(minutes: minutes, endingAt: end, directory: directory)
                                 },
                                 paths: paths, defaults: defaults)
    }

    var alwaysOn: AlwaysOnController { app.alwaysOn }
    var dir: URL { app.paths.alwaysOnDirectory }
    var segments: [BufferSegment] { BufferIndex.scan(dir).segments }
    var capture: ScriptedAlwaysOnCapture? { captures.last }

    func startCount() async -> Int { await fake.callCount("startAlwaysOn") }
    func callLog() async -> [String] { await fake.callLog }

    /// Launches and waits until always-on listens.
    func launchAndListen() async -> Bool {
        await app.onLaunch()
        return await waitFor { self.alwaysOn.status == .listening }
    }

    /// As long as `dictationWait`: under a full `swift test` run one hop to the fake engine can take a minute.
    func waitFor(_ condition: @MainActor () async -> Bool) async -> Bool {
        await wp3WaitFor(.seconds(600), condition)
    }

    /// Everything always-on queued has run.
    func settle() async {
        for _ in 0..<3 {
            await alwaysOn.settled()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        await alwaysOn.settled()
    }

    func recording(_ id: UUID?) throws -> Recording? {
        let all = try app.container.mainContext.fetch(FetchDescriptor<Recording>())
        return all.first { $0.id == id }
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

/// The last index of `entry` in `log`, or nil.
private func lastIndex(_ entry: String, in log: [String]) -> Int? { log.lastIndex(of: entry) }

// MARK: - Hand-off

@Suite("Always-on: hand-off to recordings and dictation")
@MainActor
struct AlwaysOnHandOffTests {
    @Test func aRecordingStopsListeningFirstAndListeningStartsAgainAfterIt() async throws {
        let h = try await AlwaysOnApp()
        defer { h.cleanUp() }
        #expect(await h.launchAndListen())
        #expect(await h.startCount() == 1)
        await h.capture?.push(seconds: 5)

        let id = try await h.app.recorder.start()
        let log = await h.callLog()
        let stop = try #require(lastIndex("alwaysOn.stop", in: log))
        let start = try #require(log.firstIndex(of: "startRecording"))
        #expect(stop < start, "the always-on capture is stopped before the recording opens the microphone: \(log)")
        #expect(h.app.recorder.isActive)
        #expect(h.alwaysOn.status == .paused(.recording))
        #expect(h.captures.open.isEmpty)
        #expect(h.app.player.isCaptureActive(), "the recording holds the session")

        #expect(try await h.app.recorder.stop() == id)
        #expect(await h.waitFor { h.alwaysOn.status == .listening })
        #expect(await h.startCount() == 2)
        #expect(h.captures.open.count == 1)
        #expect(!h.app.recorder.isActive)
    }

    /// Strict: while always-on's stop has not finished, the recorder never opens the microphone.
    @Test func aRecordingWaitsForListeningToFinishStopping() async throws {
        let hold = AsyncGate()
        let h = try await AlwaysOnApp(stopHold: hold)
        defer { h.cleanUp() }
        #expect(await h.launchAndListen())
        let recorder = h.app.recorder
        let start = Task { try await recorder.start() }
        #expect(await h.waitFor { hold.arrivals == 1 }, "the claim began always-on's stop")
        try await Task.sleep(for: .milliseconds(300))
        #expect(await h.fake.callCount("startRecording") == 0, "no recording opens the microphone before the stop ends")
        #expect(recorder.state == .starting)
        #expect(h.alwaysOn.holdsSession, "always-on still holds the session while it stops")
        hold.open()
        _ = try await start.value
        #expect(await h.fake.callCount("startRecording") == 1)
        #expect(!h.alwaysOn.holdsSession)
        #expect(recorder.isActive && h.alwaysOn.status == .paused(.recording))
        _ = try await recorder.stop()
        #expect(await h.waitFor { h.alwaysOn.status == .listening })
    }

    /// Strict: while always-on's stop has not finished, a dictation never opens the microphone.
    @Test func aDictationWaitsForListeningToFinishStopping() async throws {
        let hold = AsyncGate()
        let h = try await AlwaysOnApp(stopHold: hold)
        defer { h.cleanUp() }
        #expect(await h.launchAndListen())
        #expect(await h.waitFor { h.app.models.isReady })
        let clock = ManualClock()
        let app = h.app
        let dictation = DictationController(engine: app.engine, coordinator: app.coordinator, models: app.models,
                                            settings: app.settings, paths: app.paths, gate: app.captureGate,
                                            output: SpyOutput(), isMeetingActive: { app.recorder.isActive },
                                            now: { clock.now }, sleep: { try await clock.sleep($0) })
        dictation.handle(.holdPressed)
        #expect(await h.waitFor { hold.arrivals == 1 }, "the claim began always-on's stop")
        try await Task.sleep(for: .milliseconds(300))
        #expect(await h.fake.callCount("startRecording") == 0, "no dictation opens the microphone before the stop ends")
        if case .starting = dictation.phase {} else { Issue.record("still starting: \(dictation.phase)") }
        hold.open()
        #expect(await dictationWait {
            if case .listening = dictation.phase { return true }
            return false
        })
        #expect(await h.fake.callCount("startRecording") == 1)
        #expect(h.alwaysOn.status == .paused(.dictating))
        dictation.handle(.escape)
        #expect(await dictationWait { dictation.phase == .idle && app.captureGate.owner == nil })
        #expect(await h.waitFor { h.alwaysOn.status == .listening })
    }

    @Test func aRecordingRefusedForTheMicrophoneGivesListeningBack() async throws {
        let h = try await AlwaysOnApp()
        defer { h.cleanUp() }
        #expect(await h.launchAndListen())
        h.engine.denyPermissionOnce()
        await #expect(throws: EngineError.microphoneDenied) { try await h.app.recorder.start() }
        #expect(h.app.captureGate.owner == nil)
        #expect(!h.app.recorder.isActive)
        #expect(await h.waitFor { h.alwaysOn.status == .listening })
        #expect(await h.startCount() == 2, "stopped at the claim, started again at the release")
        #expect(await h.fake.callCount("startRecording") == 0)
    }

    @Test func aDictationStopsListeningFirstAndListeningStartsAgainAfterIt() async throws {
        let h = try await AlwaysOnApp()
        defer { h.cleanUp() }
        #expect(await h.launchAndListen())
        #expect(await h.waitFor { h.app.models.isReady })
        let output = SpyOutput()
        let clock = ManualClock()
        let app = h.app
        let dictation = DictationController(engine: app.engine, coordinator: app.coordinator, models: app.models,
                                            settings: app.settings, paths: app.paths, gate: app.captureGate,
                                            output: output, isMeetingActive: { app.recorder.isActive },
                                            now: { clock.now }, sleep: { try await clock.sleep($0) })
        dictation.handle(.holdPressed)
        #expect(await dictationWait {
            if case .listening = dictation.phase { return clock.hasSleeper(seconds: DictationLimits.minimumHold) }
            return false
        })
        let log = await h.callLog()
        let stop = try #require(lastIndex("alwaysOn.stop", in: log))
        let start = try #require(log.firstIndex(of: "startRecording"))
        #expect(stop < start, "the always-on capture is stopped before the dictation opens the microphone: \(log)")
        #expect(h.alwaysOn.status == .paused(.dictating))

        // A recording asked for during the dictation is refused, and listening stays paused.
        await #expect(throws: EngineError.failed(CaptureGate.dictationBusyMessage)) { try await app.recorder.start() }
        #expect(h.alwaysOn.status == .paused(.dictating))

        clock.advance(0.5)
        #expect(await dictationWait { await app.coordinator.exclusiveHoldCount == 1 })
        dictation.handle(.holdReleased)
        #expect(await dictationWait {
            guard dictation.phase == .idle, app.captureGate.owner == nil else { return false }
            return await app.coordinator.exclusiveHoldCount == 0
        })
        #expect(dictation.lastOutcome == .pasted)
        #expect(output.delivered.map(\.text) == [FakeScript.dictationSentence])
        #expect(await h.waitFor { h.alwaysOn.status == .listening })
        #expect(await h.startCount() == 2)
    }

    @Test func aDictationIsStillRefusedDuringAMeeting() async throws {
        let h = try await AlwaysOnApp()
        defer { h.cleanUp() }
        #expect(await h.launchAndListen())
        let app = h.app
        let dictation = DictationController(engine: app.engine, coordinator: app.coordinator, models: app.models,
                                            settings: app.settings, paths: app.paths, gate: app.captureGate,
                                            output: SpyOutput(), isMeetingActive: { app.recorder.isActive })
        _ = try await app.recorder.start()
        #expect(h.alwaysOn.status == .paused(.recording))
        dictation.handle(.holdPressed)
        #expect(dictation.phase == .idle && dictation.lastOutcome == .refusedMeeting)
        #expect(app.captureGate.owner == .meeting, "a refusal releases nothing, so listening stays paused")
        await h.settle()
        #expect(h.alwaysOn.status == .paused(.recording))
        #expect(await h.startCount() == 1)
        await app.recorder.discard()
        #expect(await h.waitFor { h.alwaysOn.status == .listening })
    }

    @Test func aSavedSpanProcessesWhileListeningButWaitsForAMeetingRecording() async throws {
        let h = try await AlwaysOnApp(alwaysOn: "on,buffer:10")
        defer { h.cleanUp() }
        #expect(await h.launchAndListen())
        #expect(await h.waitFor { h.app.models.isReady })
        let app = h.app

        // Listening never suspends processing: the saved span is processed to the end while it listens.
        let first = await h.alwaysOn.save(.last(minutes: 5))
        let firstID = try #require(first.recordingID)
        #expect(await h.waitFor { (try? h.recording(firstID)?.stage) == .ready })
        #expect(h.alwaysOn.status == .listening)
        #expect(!h.app.recorder.isActive)

        // A meeting recording does: a span saved during it waits for its turn as "paused for recording".
        _ = try await app.recorder.start()
        #expect(h.alwaysOn.status == .paused(.recording))
        let second = await h.alwaysOn.save(.last(minutes: 5))
        let secondID = try #require(second.recordingID)
        #expect(await h.waitFor { app.monitor.snapshot(for: secondID)?.phase == .queued(.pausedForRecording) })
        try? await Task.sleep(for: .milliseconds(300))
        #expect(try h.recording(secondID)?.stage != .ready, "processing waits while the meeting records")
        let meetingID = try await app.recorder.stop()
        #expect(await h.waitFor { (try? h.recording(secondID)?.stage) == .ready })
        #expect(await h.waitFor { (try? h.recording(meetingID)?.stage) == .ready })
        #expect(await h.waitFor { h.alwaysOn.status == .listening })
    }
}
