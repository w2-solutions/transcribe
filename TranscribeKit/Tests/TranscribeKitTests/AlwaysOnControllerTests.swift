import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

// MARK: - Test support

/// Every scripted always-on capture the fake engine made, in order.
final class ScriptedCaptures: Sendable {
    private let items = Mutex<[ScriptedAlwaysOnCapture]>([])
    func append(_ c: ScriptedAlwaysOnCapture) { items.withLock { $0.append(c) } }
    var all: [ScriptedAlwaysOnCapture] { items.withLock { $0 } }
    var last: ScriptedAlwaysOnCapture? { all.last }
    var count: Int { all.count }
    /// Captures that are neither stopped nor ended.
    var open: [ScriptedAlwaysOnCapture] { all.filter { !$0.isFinished } }
}

/// One ordered log several parties write to (a capture's calls, the test's own marks).
final class OrderLog: Sendable {
    private let items = Mutex<[String]>([])
    func append(_ s: String) { items.withLock { $0.append(s) } }
    var all: [String] { items.withLock { $0 } }
}

/// Counts short background tasks begun and ended (and writes "shortTask.begin" / "shortTask.end" into `log`).
final class ShortTaskBridge: BackgroundTaskBridge, Sendable {
    private let state = Mutex((begun: 0, ended: 0))
    let log: OrderLog?
    init(log: OrderLog? = nil) { self.log = log }
    var begun: Int { state.withLock { $0.begun } }
    var ended: Int { state.withLock { $0.ended } }
    func begin(recordingID: UUID, title: String, onExpire: @escaping @Sendable () -> Void) async -> BackgroundToken? { nil }
    func update(_ token: BackgroundToken, fraction: Double, subtitle: String) async {}
    func end(_ token: BackgroundToken, success: Bool) async {
        state.withLock { $0.ended += 1 }
        log?.append("shortTask.end")
    }
    private let beginDelay = Mutex<Duration>(.zero)
    /// Makes every later `beginShortTask` take this long, as the system's grant can.
    func setBeginDelay(_ delay: Duration) { beginDelay.withLock { $0 = delay } }
    func beginShortTask(name: String, onExpire: @escaping @Sendable () -> Void) async -> BackgroundToken? {
        let delay = beginDelay.withLock { $0 }
        if delay > .zero { try? await Task.sleep(for: delay) }
        state.withLock { $0.begun += 1 }
        log?.append("shortTask.begin")
        return BackgroundToken()
    }
}

/// The fake notifier, also writing "notice.<kind>" into an order log when a notification is added.
@MainActor final class OrderedNotifier: AlwaysOnNotifying {
    let base: FakeAlwaysOnNotifier
    let order: OrderLog
    init(base: FakeAlwaysOnNotifier, order: OrderLog) { self.base = base; self.order = order }
    func requestPermission() async -> Bool { await base.requestPermission() }
    func schedule(_ kind: AlwaysOnNotice.Kind, after: TimeInterval) async {
        order.append("notice.\(kind.rawValue)")
        await base.schedule(kind, after: after)
    }
    func clear() { base.clear() }
    func permissionDenied() async -> Bool? { await base.permissionDenied() }
}

/// The fake engine, except that `startAlwaysOn` can be made to throw (`failNextStarts`), as the real engine does for
/// a call ('!pri'), a background start ('!rec') or a missing microphone.
final class AlwaysOnTestEngine: SpeechEngine, Sendable {
    let base: FakeSpeechEngine
    private let failures = Mutex<[AlwaysOnFailure]>([])
    private let failed = Mutex(0)
    private let micRequests = Mutex(0)
    private let refuseMic = Mutex(false)

    init(base: FakeSpeechEngine) { self.base = base }

    /// The next starts throw these, in order.
    func failNextStarts(_ list: [AlwaysOnFailure]) { failures.withLock { $0 += list } }
    /// Starts that threw.
    var failedStarts: Int { failed.withLock { $0 } }
    /// Microphone permission requests made.
    var microphoneRequests: Int { micRequests.withLock { $0 } }
    /// Every later microphone request is refused, without changing what the fake reports.
    func refuseMicrophoneRequests() { refuseMic.withLock { $0 = true } }

    var info: EngineInfo { base.info }
    func modelStatus() async -> ModelStatus { await base.modelStatus() }
    func prepareModels() async throws { try await base.prepareModels() }
    func microphonePermission() async -> MicPermission { await base.microphonePermission() }
    func requestMicrophonePermission() async -> Bool {
        micRequests.withLock { $0 += 1 }
        if refuseMic.withLock({ $0 }) { return false }
        return await base.requestMicrophonePermission()
    }
    func startRecording(_ request: RecordingRequest) async throws -> any LiveRecording {
        try await base.startRecording(request)
    }
    func startAlwaysOn(_ request: AlwaysOnRequest) async throws -> any AlwaysOnCapture {
        if let failure = failures.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) {
            failed.withLock { $0 += 1 }
            await base.log("startAlwaysOn.failed")
            throw failure
        }
        return try await base.startAlwaysOn(request)
    }
    func transcribe(_ audio: URL, language: LanguageHint, progress: @escaping @Sendable (Double) -> Void) async throws -> [TimedWord] {
        try await base.transcribe(audio, language: language, progress: progress)
    }
    func separateSpeakers(_ audio: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> SpeakerSeparation {
        try await base.separateSpeakers(audio, progress: progress)
    }
    func embedVoice(_ audio: URL, spans: [TimeRange]) async throws -> [VoiceVector] { try await base.embedVoice(audio, spans: spans) }
}

/// An `AlwaysOnController` over an in-memory store, the real `ProcessingCoordinator` over the fake engine (whose
/// always-on captures are `ScriptedAlwaysOnCapture`s), a `TestClock`, manual timers, fake conditions, a fake notifier
/// and a bridge that counts short tasks. `makeController()` builds a new controller over the same defaults, folder and
/// store (a relaunch).
@MainActor
final class AlwaysOnRig {
    let clock: TestClock
    let paths: AppPaths
    let container: ModelContainer
    let store: LibraryStore
    let defaults: UserDefaults
    /// The defaults suite's name, so `cleanUp()` can remove its plist.
    let suite: String
    let settings: AppSettings
    let fake: FakeSpeechEngine
    let engine: AlwaysOnTestEngine
    let monitor = ProcessingMonitor()
    let coordinator: ProcessingCoordinator
    let gate = CaptureGate()
    let timers = ManualAlwaysOnTimers()
    let conditions = FakeAlwaysOnConditions()
    let notifier = FakeAlwaysOnNotifier()
    let order = OrderLog()
    let background: ShortTaskBridge
    let captures = ScriptedCaptures()
    let platform: DevicePlatform
    let published = SnapshotLog()
    /// What the injected `inFront` reads (the controller also follows `appPhase`).
    var front = true
    /// What the injected `isPlaying` reads; `pausePlayback` sets it false and counts.
    var playing = false
    private(set) var pauses = 0
    private(set) var controller: AlwaysOnController!

    init(platform: DevicePlatform = .iPhone, inThisBuild: Bool = true, modelsReady: Bool = false,
         mic: MicPermission = .granted, script: FakeScriptName = .newVoices, clock: TestClock = TestClock(),
         paths: AppPaths? = nil, store: LibraryStore? = nil, container: ModelContainer? = nil,
         settings: AppSettings? = nil, stopHold: AsyncGate? = nil) async throws {
        self.platform = platform
        self.clock = clock
        background = ShortTaskBridge(log: order)
        let paths = paths ?? AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("alwayson-\(UUID().uuidString)", isDirectory: true))
        self.paths = paths
        try paths.prepare()
        let container = try container ?? ModelContainerFactory.make(inMemory: true, url: nil)
        self.container = container
        self.store = store ?? LibraryStore(context: container.mainContext, paths: paths,
                                           deviceIdentity: FixedDeviceIdentity("always-on-test"), clock: clock.appClock,
                                           localChannel: platform == .mac ? CaptureChannel.mac : CaptureChannel.iphone)
        suite = "alwayson-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        self.settings = settings ?? AppSettings(defaults: defaults)
        var env = [LaunchConfig.envMic: mic.rawValue, LaunchConfig.envScript: script.rawValue,
                   LaunchConfig.envSpeed: FakeSpeed.instant.rawValue]
        if !modelsReady { env[LaunchConfig.envModels] = FakeModelState.missing.rawValue }
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting], environment: env)
        let captures = self.captures, order = self.order
        fake = FakeSpeechEngine(config: config, script: FakeScript.named(config.script), alwaysOnFactory: { request in
            let capture = ScriptedAlwaysOnCapture(request: request, onCall: { call in
                order.append("alwaysOn.\(call)")
                if call == "stop", let stopHold { await stopHold.wait() }
            })
            captures.append(capture)
            return capture
        })
        if modelsReady { try await fake.prepareModels() }
        engine = AlwaysOnTestEngine(base: fake)
        coordinator = ProcessingCoordinator(engine: fake, store: self.store, monitor: monitor, settings: self.settings,
                                            paths: paths, background: NoopBackgroundTaskBridge())
        let published = self.published
        await coordinator.setPublishObserver { s in published.append(s) }
        controller = makeController(inThisBuild: inThisBuild)
    }

    @discardableResult
    func makeController(inThisBuild: Bool = true, otherCopy: @escaping @MainActor () -> Bool = { false }) -> AlwaysOnController {
        let c = AlwaysOnController(engine: engine, store: store, coordinator: coordinator, paths: paths, settings: settings,
                                   clock: clock.appClock, gate: gate, background: background, conditions: conditions,
                                   timers: timers, platform: platform, inThisBuild: inThisBuild,
                                   inFront: { [weak self] in self?.front ?? true },
                                   otherCopyRunning: otherCopy,
                                   pausePlayback: { [weak self] in
                                       self?.pauses += 1; self?.playing = false; self?.order.append("pausePlayback")
                                   },
                                   isPlaying: { [weak self] in self?.playing ?? false },
                                   notifier: platform == .mac ? nil : notifier)
        controller = c
        return c
    }

    var capture: ScriptedAlwaysOnCapture? { captures.last }
    var dir: URL { paths.alwaysOnDirectory }
    var segments: [BufferSegment] { BufferIndex.scan(dir).segments }

    /// Launch in front, then Turn On, and wait until it listens. A listen that never gets there fails here, at its
    /// cause, not at a later assertion over a capture that does not exist.
    func listen(sourceLocation: SourceLocation = #_sourceLocation) async {
        controller.prepareOnLaunch(otherCopyRunning: false)
        await controller.launched(inBackground: false)
        await controller.enable()
        await settle()
        let listening = await waitFor { self.controller.status == .listening }
        #expect(listening, "listen() never reached Listening (status \(String(describing: self.controller.status)))",
                sourceLocation: sourceLocation)
    }

    /// Everything queued has run, and the events sent so far have reached the controller.
    func settle() async {
        for _ in 0..<3 {
            await controller.settled()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        await controller.settled()
    }

    /// Pushes `minutes` of audio a minute at a time, advancing the clock with it, then settles.
    func pushMinutes(_ minutes: Int) async {
        guard let capture else { return }
        for _ in 0..<minutes {
            await capture.push(seconds: 60)
            clock.advance(60)
        }
        await settle()
    }

    /// Pushes `seconds` of audio and advances the clock by as much.
    func push(_ seconds: Double) async {
        await capture?.push(seconds: seconds)
        clock.advance(seconds)
        await settle()
    }

    func waitFor(_ condition: @MainActor () async -> Bool) async -> Bool {
        await wp3WaitFor(.seconds(30), condition)
    }

    func startCount() async -> Int { await fake.callCount("startAlwaysOn") }

    func recordings() throws -> [Recording] { try container.mainContext.fetch(FetchDescriptor<Recording>()) }

    func audioFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: paths.audioDirectory.path)) ?? [])
            .filter { $0.hasSuffix(".wav") || $0.hasSuffix(".m4a") }
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: paths.root)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

// MARK: - Controller

@Suite("Always-on: controller")
@MainActor
struct AlwaysOnControllerTests {
    @Test func enablingInFrontStartsOnceAndListens() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        #expect(rig.controller.status == .off)
        #expect(!rig.controller.holdsSession)
        await rig.listen()
        #expect(await rig.startCount() == 1)
        #expect(rig.controller.status == .listening)
        #expect(rig.controller.holdsSession)
        #expect(rig.settings.alwaysOn && rig.settings.alwaysOnConsentShown)
        #expect(FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(rig.notifier.permissionRequests == 1)
    }

    @Test func refusedNotificationsAreReadAgainAtLaunchAndInFront() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        rig.notifier.granted = false
        await rig.listen()
        #expect(rig.controller.notificationsDenied, "Turn On's refused request")
        // Allowed later in Settings: coming back to the front reads it again.
        rig.notifier.denied = false
        rig.controller.appPhase(.background)
        rig.controller.appPhase(.active)
        #expect(await rig.waitFor { !rig.controller.notificationsDenied })
        // Turned off in Settings, then a relaunch: read at launch, with no new request.
        _ = await rig.controller.disable()
        rig.notifier.denied = true
        let relaunched = rig.makeController()
        relaunched.prepareOnLaunch(otherCopyRunning: false)
        #expect(!relaunched.notificationsDenied)
        await relaunched.launched(inBackground: false)
        #expect(relaunched.notificationsDenied)
        #expect(rig.notifier.permissionRequests == 1)
        // Not known (never asked): the last answer stays.
        rig.notifier.denied = nil
        relaunched.appPhase(.active)
        await rig.settle()
        #expect(relaunched.notificationsDenied)
    }

    @Test func theMacNeverReadsNotificationPermission() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.controller.notifier = rig.notifier
        rig.notifier.denied = true
        await rig.listen()
        rig.controller.appPhase(.active)
        await rig.settle()
        #expect(!rig.controller.notificationsDenied)
        #expect(rig.notifier.permissionRequests == 0)
    }

    @Test func anHourOfListeningKeepsOnlyTheLastHour() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(1)
        let first = try #require(rig.segments.first?.name)
        await rig.pushMinutes(60)
        rig.controller.heartbeat()
        let left = rig.segments
        #expect(!left.map(\.name).contains(first), "the first segment ended over an hour ago")
        let seconds = left.reduce(0) { $0 + $1.seconds }
        #expect(seconds <= 61 * 60 + 0.5)
        #expect(seconds >= 59 * 60)
        #expect(rig.controller.bufferedSeconds == AlwaysOnBuffer.window)
        #expect(rig.controller.saveChoices == [.last(minutes: 5), .last(minutes: 15), .last(minutes: 60)])
        #expect(try rig.recordings().isEmpty)
    }

    @Test func aClockSetBackWhileListeningKeepsWhatItHearsAfterwards() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(2)
        // The clock is set back 30 min: what was heard before now reads as future-dated and goes (by design), but the
        // live run starts again at the corrected time, so what it hears from now on is kept.
        rig.clock.set(rig.clock.date.addingTimeInterval(-1_800))
        await rig.pushMinutes(3)
        rig.controller.heartbeat()
        let left = rig.segments
        let seconds = left.reduce(0) { $0 + $1.seconds }
        #expect(seconds >= 3 * 60 - 0.5, "every segment closed after the change is still on disk")
        #expect(left.allSatisfy { $0.start <= rig.clock.date.addingTimeInterval(AlwaysOnBuffer.futureTolerance) })
        rig.controller.refreshBuffer()
        let choice = try #require(rig.controller.saveChoices.first)
        #expect(rig.controller.saveChoices.count == 1, "under 5 min of reach: All N min only")
        let toast = await rig.controller.save(choice)
        let id = try #require(toast.recordingID)
        let saved = try #require(try rig.recordings().first { $0.id == id })
        #expect(saved.duration >= 3 * 60 - 1)
    }

    @Test func refreshingCountsTheOpenSegmentBeforeAnyCloses() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.push(30)
        #expect(!rig.segments.isEmpty)
        #expect(rig.controller.saveChoices.isEmpty, "no segment has closed yet")
        rig.controller.refreshBuffer()
        #expect(rig.controller.saveChoices == [.all(minutes: 1)])
        #expect(abs(rig.controller.bufferedSeconds - 30) < 0.5)
        #expect(rig.captures.open.count == 1, "refreshing never rolls or prunes the open segment")
        let toast = await rig.controller.save(.all(minutes: 1))
        #expect(toast.recordingID != nil)
    }

    @Test func anEmptySegmentWhileListeningIsKeptAsThePossiblyOpenFile() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.push(5)
        // A run opened after the wall clock went back 10 min: it starts before the capture did, and its file holds
        // only the header for a moment.
        let start = SegmentName.canonical(rig.clock.date.addingTimeInterval(-600))
        let name = SegmentName.make(start: start, run: SegmentName.randomRun(), seq: 0)
        try Data(count: AlwaysOnBuffer.headerBytes).write(to: rig.dir.appendingPathComponent(name))
        rig.controller.heartbeat()
        #expect(rig.segments.contains { $0.name == name }, "never pruned under a writer")
        // Once no capture exists, an empty segment is junk again.
        #expect(rig.gate.claim(.meeting))
        await rig.gate.awaitMicrophone()
        rig.controller.heartbeat()
        #expect(!rig.segments.contains { $0.name == name })
        rig.gate.release(.meeting)
    }

    // MARK: Hand-off

    @Test(arguments: [CaptureGate.Owner.meeting, .dictation])
    func aClaimStopsListeningBeforeTheOwnerGetsTheMicrophone(_ owner: CaptureGate.Owner) async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.push(5)
        let first = try #require(rig.capture)
        #expect(rig.gate.claim(owner))
        #expect(rig.controller.status == (owner == .meeting ? .paused(.recording) : .paused(.dictating)))
        await rig.gate.awaitMicrophone()
        rig.order.append("awaited")
        let log = rig.order.all
        #expect(log.firstIndex(of: "alwaysOn.stop")! < log.firstIndex(of: "awaited")!)
        #expect(first.isFinished)
        #expect(!rig.controller.holdsSession)
        #expect(rig.segments.contains { $0.frames > 0 }, "the segment was closed, not lost")
        // Nothing starts while the owner holds the gate, whatever else happens.
        rig.controller.heartbeat()
        rig.timers.fire(atOrBefore: 60)
        await rig.settle()
        #expect(await rig.startCount() == 1)
        rig.gate.release(owner)
        _ = await rig.waitFor { rig.controller.status == .listening }
        #expect(await rig.startCount() == 2)
        #expect(rig.captures.open.count == 1)
    }

    @Test(arguments: [CaptureGate.Owner.meeting, .dictation])
    func aStartInFlightIsAwaitedThenStopped(_ owner: CaptureGate.Owner) async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        let hold = AsyncGate()
        await rig.fake.setAlwaysOnBeforeStart { await hold.wait() }
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.controller.enable()
        #expect(await rig.waitFor { hold.arrivals == 1 })
        #expect(rig.controller.status == .starting)
        #expect(rig.gate.claim(owner))
        let done = OrderLog()
        let waiter = Task { @MainActor in
            await rig.gate.awaitMicrophone()
            done.append("done")
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(done.all.isEmpty, "the owner waits for the start in flight")
        hold.open()
        await waiter.value
        #expect(rig.captures.count == 1)
        #expect(rig.captures.open.isEmpty, "the late capture was stopped")
        #expect(!rig.controller.holdsSession)
        rig.gate.release(owner)
        _ = await rig.waitFor { rig.controller.status == .listening }
        #expect(rig.captures.open.count == 1)
    }

    @Test func aStaleStartResultIsStopped() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        let hold = AsyncGate()
        await rig.fake.setAlwaysOnBeforeStart { await hold.wait() }
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.controller.enable()
        #expect(await rig.waitFor { hold.arrivals == 1 })
        // A claim and a release while the first start is held: a second attempt is queued behind it.
        #expect(rig.gate.claim(.meeting))
        rig.gate.release(.meeting)
        hold.open()
        await rig.settle()
        _ = await rig.waitFor { rig.controller.status == .listening }
        #expect(rig.captures.count == 2)
        #expect(rig.captures.all[0].isFinished, "the first attempt's result was stale")
        #expect(!rig.captures.all[1].isFinished)
        #expect(rig.controller.holdsSession)
    }

    @Test func holdsSessionFollowsTheCapture() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        #expect(!rig.controller.holdsSession)
        await rig.listen()
        #expect(rig.controller.holdsSession)
        #expect(rig.gate.claim(.meeting))
        await rig.gate.awaitMicrophone()
        #expect(!rig.controller.holdsSession)
        rig.gate.release(.meeting)
        _ = await rig.waitFor { rig.controller.holdsSession }
        _ = await rig.controller.disable()
        #expect(!rig.controller.holdsSession)
    }

    // MARK: iPhone interruptions

    @Test func anInterruptionInTheBackgroundSchedulesTheNoticeAndResumes() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.push(3)
        rig.front = false
        rig.controller.appPhase(.background)
        rig.notifier.reset()
        rig.controller.notifier = OrderedNotifier(base: rig.notifier, order: rig.order)
        rig.background.setBeginDelay(.milliseconds(100))
        let capture = try #require(rig.capture)
        await capture.send(.interrupted)
        #expect(await rig.waitFor { rig.controller.status == .paused(.call) })
        #expect(await rig.waitFor { rig.background.ended == 1 })
        #expect(rig.background.begun == 1)
        let log = rig.order.all
        let begin = try #require(log.firstIndex(of: "shortTask.begin"))
        let notice = try #require(log.firstIndex(of: "notice.call"))
        let end = try #require(log.firstIndex(of: "shortTask.end"))
        #expect(begin < notice && notice < end, "the short task covers the notification's add")
        #expect(rig.notifier.scheduled.map(\.kind) == [.call])
        #expect(rig.notifier.scheduled.first?.after == AlwaysOnNotice.callDelay)
        // Any recommendation: always-on tries to resume.
        await capture.send(.interruptionEnded(shouldResume: false))
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(capture.calls.contains("resume"))
        await rig.settle()
        #expect(rig.notifier.pending == nil, "listening again clears the notice")
        #expect(await rig.startCount() == 1)
    }

    @Test func aResumeRefusedInTheBackgroundWaitsForTheUser() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        rig.front = false
        rig.controller.appPhase(.background)
        let capture = try #require(rig.capture)
        await capture.send(.interrupted)
        #expect(await rig.waitFor { rig.controller.status == .paused(.call) })
        capture.failNextResume(.needsForeground)
        await capture.send(.interruptionEnded(shouldResume: true))
        #expect(await rig.waitFor { rig.controller.status == .needsYou(.call) })
        await rig.settle()
        #expect(capture.isFinished)
        rig.timers.fire(atOrBefore: 60)
        await rig.settle()
        #expect(await rig.startCount() == 1, "no start from the background")
        #expect(rig.notifier.pending == .call)
        // Opening the app starts again and clears the notice.
        rig.front = true
        rig.controller.appPhase(.active)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        await rig.settle()
        #expect(await rig.startCount() == 2)
        #expect(rig.notifier.pending == nil)
    }

    /// iPhone in the background: a resume refused for a call still tearing down ('!pri') is tried once more 1 s later,
    /// which brings listening back without the user.
    @Test func aResumeRefusedForACallInTheBackgroundIsRetriedOnce() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        rig.front = false
        rig.controller.appPhase(.background)
        let capture = try #require(rig.capture)
        await capture.send(.interrupted)
        #expect(await rig.waitFor { rig.controller.status == .paused(.call) })
        capture.failNextResume(.callInProgress)
        await capture.send(.interruptionEnded(shouldResume: true))
        #expect(await rig.waitFor { capture.calls.filter { $0 == "resume" }.count == 1 })
        await rig.settle()
        #expect(rig.controller.status == .paused(.call), "waiting for the one retry")
        #expect(!capture.isFinished)
        #expect(rig.timers.fire(delay: AlwaysOnController.backgroundRetryDelay) == 1)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        await rig.settle()
        #expect(capture.calls.filter { $0 == "resume" }.count == 2)
        #expect(await rig.startCount() == 1, "the same capture resumed")
        #expect(rig.notifier.pending == nil)
    }

    /// iPhone in the background: when the one retry is refused too, always-on waits for the user, with the call notice.
    @Test func aResumeRefusedTwiceInTheBackgroundWaitsForTheUser() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        rig.front = false
        rig.controller.appPhase(.background)
        let capture = try #require(rig.capture)
        await capture.send(.interrupted)
        #expect(await rig.waitFor { rig.controller.status == .paused(.call) })
        capture.failNextResume(.callInProgress)
        await capture.send(.interruptionEnded(shouldResume: true))
        #expect(await rig.waitFor { capture.calls.filter { $0 == "resume" }.count == 1 })
        await rig.settle()
        capture.failNextResume(.callInProgress)
        #expect(rig.timers.fire(delay: AlwaysOnController.backgroundRetryDelay) == 1)
        #expect(await rig.waitFor { rig.controller.status == .needsYou(.call) })
        await rig.settle()
        #expect(capture.calls.filter { $0 == "resume" }.count == 2)
        #expect(capture.isFinished)
        #expect(rig.notifier.pending == .call)
        rig.timers.fire(atOrBefore: 60)
        await rig.settle()
        #expect(await rig.startCount() == 1, "no start from the background")
        #expect(capture.calls.filter { $0 == "resume" }.count == 2, "no third try")
    }

    /// In front: a refused resume is the call pause, retried on the backoff.
    @Test func aResumeRefusedInFrontIsRetriedOnTheBackoff() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        let capture = try #require(rig.capture)
        await capture.send(.interrupted)
        #expect(await rig.waitFor { rig.controller.status == .paused(.call) })
        capture.failNextResume(.callInProgress)
        await capture.send(.interruptionEnded(shouldResume: true))
        #expect(await rig.waitFor { capture.calls.filter { $0 == "resume" }.count == 1 })
        await rig.settle()
        #expect(rig.controller.status == .paused(.call))
        #expect(rig.timers.pending.contains(AlwaysOnRetry.delay(0)))
        #expect(rig.timers.fire(delay: AlwaysOnRetry.delay(0)) >= 1)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        await rig.settle()
        #expect(capture.calls.filter { $0 == "resume" }.count == 2)
        #expect(await rig.startCount() == 1)
    }

    @Test func comingToTheFrontResumesAnInterruptedCapture() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        rig.front = false
        rig.controller.appPhase(.background)
        let capture = try #require(rig.capture)
        await capture.send(.interrupted)
        #expect(await rig.waitFor { rig.controller.status == .paused(.call) })
        rig.front = true
        rig.controller.appPhase(.active)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(capture.calls.contains("resume"))
        await rig.settle()
        #expect(rig.notifier.pending == nil)
        #expect(await rig.startCount() == 1)
    }

    /// A call that interrupts while the app is in front (answered from its banner, or full screen while the app is only
    /// inactive): no notice in front, then the call notice 10 s ahead once the app leaves it, under a short task.
    @Test func anInterruptionInFrontGetsItsNoticeWhenTheAppLeavesTheFront() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        let capture = try #require(rig.capture)
        await capture.send(.interrupted)
        #expect(await rig.waitFor { rig.controller.status == .paused(.call) })
        rig.controller.appPhase(.inactive)
        await rig.settle()
        #expect(rig.notifier.scheduled.isEmpty, "no notice in front")
        #expect(rig.background.begun == 0)
        rig.front = false
        rig.controller.appPhase(.background)
        #expect(await rig.waitFor { rig.background.ended == 1 })
        await rig.settle()
        #expect(rig.background.begun == 1)
        #expect(rig.notifier.scheduled.map(\.kind) == [.call])
        #expect(rig.notifier.scheduled.first?.after == AlwaysOnNotice.callDelay)
        #expect(rig.notifier.pending == .call)
        // The interruption ends: listening again clears it.
        await capture.send(.interruptionEnded(shouldResume: true))
        #expect(await rig.waitFor { rig.controller.status == .listening })
        await rig.settle()
        #expect(rig.notifier.pending == nil)
        #expect(await rig.startCount() == 1)
    }

    @Test func aCallInFrontPausesAndRetriesOnTheBackoff() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        rig.engine.failNextStarts([.callInProgress, .callInProgress, .callInProgress])
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.controller.enable()
        await rig.settle()
        #expect(rig.controller.status == .paused(.call))
        #expect(rig.timers.isPending(1))
        for delay in [1.0, 2.0] {
            #expect(rig.timers.fire(delay: delay) == 1)
            await rig.settle()
            #expect(rig.controller.status == .paused(.call))
        }
        #expect(rig.timers.fire(delay: 5) == 1)
        await rig.settle()
        #expect(rig.controller.status == .listening)
        #expect(rig.engine.failedStarts == 3)
        #expect(rig.timers.history.filter { $0 != AlwaysOnController.heartbeatInterval } == [1, 2, 5])
        #expect(rig.notifier.scheduled.isEmpty, "never a notice in front")
    }

    // MARK: Conditions

    enum Condition: String, CaseIterable { case lowPower, hot, storage }

    func set(_ c: Condition, _ on: Bool, _ rig: AlwaysOnRig) {
        switch c {
        case .lowPower: rig.conditions.lowPower = on
        case .hot: rig.conditions.thermal = on ? .serious : .nominal
        case .storage: rig.conditions.free = on ? 500_000_000 : 5_000_000_000
        }
    }

    func pause(_ c: Condition) -> AlwaysOnStatus {
        switch c {
        case .lowPower: .paused(.lowPower)
        case .hot: .paused(.hot)
        case .storage: .paused(.storage)
        }
    }

    @Test(arguments: Condition.allCases)
    func aConditionPausesAndInFrontResumes(_ c: Condition) async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        rig.playing = true
        set(c, true, rig)
        rig.controller.conditionsChanged()
        #expect(rig.controller.status == pause(c))
        #expect(rig.pauses == 1, "in-app playback is paused before the session goes")
        await rig.settle()
        #expect(rig.captures.open.isEmpty)
        set(c, false, rig)
        rig.controller.conditionsChanged()
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(await rig.startCount() == 2)
        #expect(rig.notifier.scheduled.isEmpty)
    }

    @Test(arguments: Condition.allCases)
    func aConditionInTheBackgroundIsFinalUntilTheFront(_ c: Condition) async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        rig.front = false
        rig.controller.appPhase(.background)
        set(c, true, rig)
        rig.conditions.changed()   // the notification, delivered through the handler
        #expect(await rig.waitFor { rig.controller.status == pause(c) })
        await rig.settle()
        #expect(rig.captures.open.isEmpty)
        let kind: AlwaysOnNotice.Kind = switch c { case .lowPower: .lowPower; case .hot: .hot; case .storage: .storage }
        #expect(rig.notifier.scheduled.map(\.kind) == [kind])
        #expect(rig.notifier.scheduled.first?.after == 0)
        set(c, false, rig)
        rig.controller.conditionsChanged()
        #expect(rig.controller.status == .needsYou(.condition))
        rig.controller.heartbeat()
        rig.timers.fire(atOrBefore: 60)
        await rig.settle()
        #expect(await rig.startCount() == 1, "clearing in the background starts nothing")
        #expect(rig.notifier.scheduled.count == 1)
        rig.front = true
        rig.controller.appPhase(.active)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(await rig.startCount() == 2)
    }

    nonisolated static let involuntaryStops: [AlwaysOnEvent] = [.stalled, .inputLost, .ended(.failed("io")), .ended(.mediaServicesReset)]

    /// iPhone: every stop deactivates the shared session, so a playing transcript is paused before it, not only for a
    /// voluntary stop (else the player sees its audio end and rewinds to 0:00).
    @Test(arguments: involuntaryStops)
    func anInvoluntaryStopPausesPlaybackFirst(_ event: AlwaysOnEvent) async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        let first = try #require(rig.capture)
        rig.playing = true
        await first.send(event)
        #expect(await rig.waitFor { first.isFinished })
        await rig.settle()
        #expect(rig.pauses == 1)
        let log = rig.order.all
        let pause = try #require(log.firstIndex(of: "pausePlayback"))
        let stop = try #require(log.firstIndex(of: "alwaysOn.stop"))
        #expect(pause < stop, "playback is paused before the capture tears the session down")
    }

    @Test func theMacNeverPausesPlaybackForAStop() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        let first = try #require(rig.capture)
        rig.playing = true
        await first.send(.stalled)
        #expect(await rig.waitFor { first.isFinished })
        await rig.settle()
        #expect(rig.pauses == 0)
    }

    /// While a start is activating the session it is already always-on's: a player that pauses or ends then must not
    /// deactivate it (`player.isCaptureActive` reads `holdsSession`).
    @Test func holdsSessionWhileAStartIsInFlight() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        let hold = AsyncGate()
        await rig.fake.setAlwaysOnBeforeStart { await hold.wait() }
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        #expect(!rig.controller.holdsSession)
        await rig.controller.enable()
        #expect(await rig.waitFor { hold.arrivals == 1 })
        #expect(rig.controller.status == .starting)
        #expect(rig.controller.holdsSession, "the start in flight holds the session")
        hold.open()
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(rig.controller.holdsSession)
        _ = await rig.controller.disable()
        #expect(!rig.controller.holdsSession)
    }

    @Test func aFailedStartGivesTheSessionBack() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        rig.engine.failNextStarts([.cannotMix])
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.controller.enable()
        await rig.settle()
        #expect(rig.engine.failedStarts == 1)
        #expect(!rig.controller.holdsSession)
    }

    @Test func playbackIsNotPausedWhenNothingPlays() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        rig.conditions.lowPower = true
        rig.controller.conditionsChanged()
        await rig.settle()
        #expect(rig.pauses == 0)
    }

    // MARK: Mac

    @Test func theMacStopsForSleepAndStartsTwoSecondsAfterWaking() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.push(5)
        rig.controller.systemWillSleep()
        #expect(rig.controller.status == .paused(.asleep))
        await rig.settle()
        #expect(rig.captures.open.isEmpty)
        let closed = try #require(rig.segments.last)
        #expect(abs(closed.seconds - 5) < 0.2, "the open segment was closed at sleep")
        rig.controller.systemDidWake()
        await rig.settle()
        #expect(rig.controller.status == .paused(.asleep))
        #expect(await rig.startCount() == 1)
        #expect(rig.timers.fire(delay: AlwaysOnController.wakeSettle) == 1)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(await rig.startCount() == 2)
    }

    @Test func anotherUserInFrontPausesTheMac() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        rig.controller.sessionActive(false)
        #expect(rig.controller.status == .paused(.userSwitched))
        await rig.settle()
        #expect(rig.captures.open.isEmpty)
        rig.controller.sessionActive(true)
        #expect(await rig.waitFor { rig.controller.status == .listening })
    }

    @Test func aSilentMicrophonePausesAndIsRetriedOnTheHeartbeat() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.capture?.send(.silent)
        #expect(await rig.waitFor { rig.controller.status == .paused(.micSilent) })
        await rig.settle()
        #expect(rig.captures.open.isEmpty)
        #expect(AlwaysOnCopy.statusNote(rig.controller.status, platform: .mac) != nil)
        // Not on a plain fact change; on the heartbeat (and a screen change).
        rig.controller.conditionsChanged()
        await rig.settle()
        #expect(await rig.startCount() == 1)
        rig.controller.heartbeat()
        await rig.settle()
        #expect(await rig.startCount() == 2)
        // The restart is a probe: never "Listening" until it has run long enough to have heard 10 s of zeros again.
        #expect(rig.controller.status == .paused(.micSilent))
        #expect(rig.timers.fire(delay: AlwaysOnController.silenceProbe) == 1)
        #expect(rig.controller.status == .listening)
        await rig.capture?.send(.silent)
        #expect(await rig.waitFor { rig.controller.status == .paused(.micSilent) })
        await rig.settle()
        rig.controller.screenChanged()
        await rig.settle()
        #expect(await rig.startCount() == 3)
        #expect(rig.controller.status == .paused(.micSilent))
        #expect(rig.timers.fire(delay: AlwaysOnController.silenceProbe) == 1)
        #expect(rig.controller.status == .listening)
    }

    /// Over a microphone that stays silent (a closed lid), every heartbeat's restart is silent again: the status never
    /// reads Listening, and a plain fact change during the probe keeps its capture.
    @Test func aMicrophoneThatStaysSilentNeverReadsAsListening() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        var seen: [AlwaysOnStatus] = []
        for round in 1...3 {
            await rig.capture?.send(.silent)
            #expect(await rig.waitFor { rig.controller.status == .paused(.micSilent) })
            await rig.settle()
            #expect(rig.captures.open.isEmpty)
            rig.controller.heartbeat()
            await rig.settle()
            #expect(await rig.startCount() == round + 1)
            #expect(rig.captures.open.count == 1, "the probe's capture runs")
            rig.controller.conditionsChanged()
            await rig.settle()
            #expect(rig.captures.open.count == 1, "a fact change keeps the probe")
            seen.append(rig.controller.status)
        }
        #expect(seen == [.paused(.micSilent), .paused(.micSilent), .paused(.micSilent)])
        // Sound came back during the last probe (no `.silent` within it): listening.
        #expect(rig.timers.fire(delay: AlwaysOnController.silenceProbe) == 1)
        #expect(rig.controller.status == .listening)
    }

    /// A capture that starts and then fails at once moves along the backoff (1, 2, 5 s); one that stayed live for
    /// `stableLive` starts it again from 1 s.
    @Test func aCaptureThatKeepsFailingSoonAfterStartingBacksOff() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        for (delay, next) in [(1.0, 2.0), (2.0, 5.0), (5.0, 10.0)] {
            await rig.capture?.send(.stalled)
            #expect(await rig.waitFor { rig.controller.status == .paused(.retrying) })
            await rig.settle()
            #expect(rig.timers.isPending(delay), "retry after \(delay) s")
            #expect(!rig.timers.isPending(next))
            rig.clock.advance(delay)
            #expect(rig.timers.fire(delay: delay) == 1)
            #expect(await rig.waitFor { rig.controller.status == .listening })
            rig.clock.advance(3)
        }
        // Live long enough this time: the next failure retries after 1 s again.
        rig.clock.advance(AlwaysOnController.stableLive)
        await rig.capture?.send(.stalled)
        #expect(await rig.waitFor { rig.controller.status == .paused(.retrying) })
        await rig.settle()
        #expect(rig.timers.isPending(1))
        #expect(!rig.timers.isPending(10))
    }

    /// iPhone: a start refused in front (a call, or any other failure) that is still paused when the app leaves the
    /// front can never retry there, so it waits for the user with its notice at once.
    @Test(arguments: [AlwaysOnFailure.callInProgress, .other("busy")])
    func aPauseInFrontWaitsForTheUserOnceTheAppLeaves(_ failure: AlwaysOnFailure) async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        rig.engine.failNextStarts([failure])
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.controller.enable()
        await rig.settle()
        let isCall = failure == .callInProgress
        #expect(rig.controller.status == (isCall ? .paused(.call) : .paused(.retrying)))
        #expect(rig.notifier.scheduled.isEmpty)
        rig.front = false
        rig.controller.appPhase(.background)
        await rig.settle()
        #expect(rig.controller.status == .needsYou(isCall ? .call : .stopped))
        #expect(rig.notifier.scheduled.map(\.kind) == [isCall ? .call : .stopped])
        #expect(rig.notifier.scheduled.first?.after == 0)
        #expect(!rig.timers.isPending(1), "the retry is cancelled")
        rig.controller.heartbeat()
        await rig.settle()
        #expect(await rig.startCount() == 0)
        // Opening the app listens again and clears the notice.
        rig.front = true
        rig.controller.appPhase(.active)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        await rig.settle()
        #expect(rig.notifier.pending == nil)
    }

    /// `cannotMix` is never retried by itself: each try activates sessions that interrupt other apps' audio.
    @Test func cannotMixIsNotRetriedOnTheHeartbeatOrInFront() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        rig.engine.failNextStarts([.cannotMix])
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.controller.enable()
        await rig.settle()
        #expect(rig.controller.status == .unavailable(.cannotMix))
        #expect(rig.engine.failedStarts == 1)
        rig.controller.heartbeat()
        rig.controller.heartbeat()
        rig.controller.appPhase(.background)
        rig.controller.appPhase(.active)
        await rig.settle()
        #expect(rig.engine.failedStarts == 1)
        #expect(await rig.startCount() == 0)
        #expect(rig.controller.status == .unavailable(.cannotMix))
        // Turning it on again tries again.
        await rig.controller.enable()
        #expect(await rig.waitFor { rig.controller.status == .listening })
    }

    /// Turned on again while the switch-off's stop still runs: the new capture's folder is not deleted under it.
    @Test func turningOnAgainWhileTurningOffKeepsTheNewCapturesFolder() async throws {
        let hold = AsyncGate()
        let rig = try await AlwaysOnRig(platform: .mac, stopHold: hold)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.push(2)
        let controller = rig.controller!
        let off = Task { await controller.disable() }
        #expect(await rig.waitFor { hold.arrivals == 1 }, "the switch-off's stop has begun")
        await controller.enable()
        hold.open()
        _ = await off.value
        await rig.settle()
        #expect(rig.settings.alwaysOn)
        #expect(controller.status == .listening)
        #expect(FileManager.default.fileExists(atPath: rig.dir.path), "the folder is kept")
        #expect(rig.captures.open.count == 1)
        await rig.pushMinutes(1)
        #expect(rig.segments.contains { $0.frames > 0 }, "the new capture writes into the folder")
    }

    /// The setting on, its consent given, and the permission undetermined (a restore to a new device, a privacy
    /// reset): in front, the microphone is asked for as Turn On does, instead of reading as denied.
    @Test func anUndeterminedMicrophoneIsAskedForInFront() async throws {
        let rig = try await AlwaysOnRig(mic: .undetermined)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.settle()
        #expect(rig.engine.microphoneRequests == 1)
        #expect(await rig.waitFor { rig.controller.status == .listening })
    }

    @Test func anUndeterminedMicrophoneThatIsRefusedIsUnavailable() async throws {
        let rig = try await AlwaysOnRig(mic: .undetermined)
        defer { rig.cleanUp() }
        rig.engine.refuseMicrophoneRequests()
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.settle()
        #expect(rig.engine.microphoneRequests == 1)
        #expect(rig.controller.status == .unavailable(.micDenied))
        #expect(await rig.startCount() == 0)
    }

    /// A background launch never asks; the next return to the front does.
    @Test func anUndeterminedMicrophoneIsNotAskedForInTheBackground() async throws {
        let rig = try await AlwaysOnRig(mic: .undetermined)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        rig.front = false
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: true)
        await rig.settle()
        #expect(rig.engine.microphoneRequests == 0)
        rig.front = true
        rig.controller.appPhase(.active)
        #expect(await rig.waitFor { rig.engine.microphoneRequests == 1 })
        #expect(await rig.waitFor { rig.controller.status == .listening })
    }

    @Test(arguments: [AlwaysOnEvent.stalled, .inputLost, .ended(.failed("WriteError"))])
    func aCaptureThatFailsRestartsOnTheBackoff(_ event: AlwaysOnEvent) async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        let first = try #require(rig.capture)
        await first.send(event)
        #expect(await rig.waitFor { rig.controller.status == .paused(.retrying) })
        await rig.settle()
        #expect(first.isFinished)
        #expect(rig.timers.isPending(1))
        #expect(rig.timers.fire(delay: 1) == 1)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(await rig.startCount() == 2)
        #expect(rig.captures.open.count == 1)
    }

    @Test func aFailureInTheBackgroundOnTheIPhoneNotifiesAtOnce() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        rig.front = false
        rig.controller.appPhase(.background)
        await rig.capture?.send(.inputLost)
        #expect(await rig.waitFor { rig.controller.status == .needsYou(.stopped) })
        await rig.settle()
        #expect(rig.notifier.scheduled.map(\.kind) == [.stopped])
        rig.timers.fire(atOrBefore: 60)
        await rig.settle()
        #expect(await rig.startCount() == 1)
    }

    @Test func aMediaServicesResetInTheBackgroundGetsOneAttemptAndOneRetry() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        rig.front = false
        rig.controller.appPhase(.background)
        rig.engine.failNextStarts([.other("busy"), .other("busy")])
        await rig.capture?.send(.ended(.mediaServicesReset))
        await rig.settle()
        #expect(rig.engine.failedStarts == 1)
        #expect(rig.timers.fire(delay: AlwaysOnController.backgroundRetryDelay) == 1)
        await rig.settle()
        #expect(rig.engine.failedStarts == 2)
        #expect(rig.controller.status == .needsYou(.stopped))
        #expect(rig.notifier.pending == .stopped)
    }

    /// The capture's own 150 MB floor ends it with `.ended(.lowStorage)`: the storage pause at once (never Listening over
    /// a capture that writes nothing), held until the free space is back at 1.2 GB.
    @Test(arguments: [DevicePlatform.mac, .iPhone])
    func theCapturesStorageFloorPausesUntilThereIsRoomAgain(platform: DevicePlatform) async throws {
        let rig = try await AlwaysOnRig(platform: platform)
        defer { rig.cleanUp() }
        await rig.listen()
        let capture = try #require(rig.capture)
        await capture.send(.ended(.lowStorage))
        #expect(await rig.waitFor { rig.controller.status == .paused(.storage) })
        await rig.settle()
        #expect(capture.isFinished)
        #expect(rig.captures.open.isEmpty)
        #expect(!rig.controller.holdsSession)
        // Unknown free space keeps the pause; 1.1 GB is still under the resume mark.
        rig.controller.heartbeat()
        await rig.settle()
        rig.conditions.free = AlwaysOnConditionsGate.storageResumeAt - 100_000_000
        rig.controller.heartbeat()
        await rig.settle()
        #expect(rig.controller.status == .paused(.storage))
        #expect(await rig.startCount() == 1)
        rig.conditions.free = AlwaysOnConditionsGate.storageResumeAt
        rig.controller.heartbeat()
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(await rig.startCount() == 2)
    }

    /// On the Mac, and on the iPhone in front, a media-services reset restarts once.
    @Test(arguments: [DevicePlatform.mac, .iPhone])
    func aMediaServicesResetInFrontRestartsOnce(platform: DevicePlatform) async throws {
        let rig = try await AlwaysOnRig(platform: platform)
        defer { rig.cleanUp() }
        await rig.listen()
        let first = try #require(rig.capture)
        await first.send(.ended(.mediaServicesReset))
        #expect(await rig.waitFor { await rig.startCount() == 2 })
        #expect(await rig.waitFor { rig.controller.status == .listening })
        await rig.settle()
        #expect(first.isFinished)
        #expect(await rig.startCount() == 2)
        #expect(rig.captures.open.count == 1)
    }

    @Test func aStartAfterTheGateFreesInTheBackgroundIsAllowed() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        #expect(rig.gate.claim(.meeting))
        await rig.gate.awaitMicrophone()
        rig.front = false
        rig.controller.appPhase(.background)
        rig.gate.release(.meeting)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(await rig.startCount() == 2)
    }

    // MARK: Launch

    @Test func aBackgroundLaunchOnTheIPhoneStartsNothingAndNotifiesOncePerEpisode() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        rig.front = false
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: true)
        await rig.settle()
        #expect(await rig.startCount() == 0)
        #expect(rig.controller.status == .needsYou(.relaunched))
        #expect(rig.notifier.scheduled.map(\.kind) == [.relaunched])
        // A second background launch in the same off episode: no second notice.
        let again = rig.makeController()
        again.prepareOnLaunch(otherCopyRunning: false)
        await again.launched(inBackground: true)
        await rig.settle()
        #expect(rig.notifier.scheduled.count == 1)
        #expect(await rig.startCount() == 0)
        // Opening the app listens, which ends the episode.
        rig.front = true
        again.appPhase(.active)
        #expect(await rig.waitFor { again.status == .listening })
        #expect(!rig.settings.alwaysOnOffNoticeSent)
        _ = await again.disable()   // not part of the check: just stop the capture of this launch
        await rig.settle()
        await again.enable()
        await rig.settle()
        let third = rig.makeController()
        third.prepareOnLaunch(otherCopyRunning: false)
        await third.launched(inBackground: true)
        await rig.settle()
        #expect(rig.notifier.scheduled.map(\.kind) == [.relaunched, .relaunched])
    }

    @Test func theMacArmsAtEveryLaunch() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: true)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(await rig.startCount() == 1)
    }

    @Test func launchRepairsALeftoverWithAZeroHeader() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        try rig.paths.prepareAlwaysOn()
        let start = SegmentName.canonical(rig.clock.date.addingTimeInterval(-30))
        let name = SegmentName.make(start: start, run: SegmentName.randomRun(), seq: 0)
        let url = rig.dir.appendingPathComponent(name)
        let writer = try WAVFileWriter(url: url, sampleRate: AlwaysOnBuffer.sampleRate)
        try writer.append([Float](repeating: 0.25, count: 16_000))
        try writer.finish()
        // A crash before the header was written: both sizes are zero.
        let handle = try FileHandle(forWritingTo: url)
        for offset in [UInt64(4), 40] {
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: Data(count: 4))
        }
        try handle.close()
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        let data = try Data(contentsOf: url)
        let dataSize = data[40..<44].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(UInt32(littleEndian: dataSize) == 32_000)
        #expect(rig.segments.map(\.name) == [name])
    }

    @Test func launchWithTheSettingOffDeletesTheBuffer() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        try AlwaysOnSeed.writeBuffer(minutes: 3, endingAt: rig.clock.date, directory: rig.dir)
        let c = rig.makeController()
        c.prepareOnLaunch(otherCopyRunning: false)
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(rig.settings.alwaysOnKeepFrom == nil)
        #expect(c.keepGoingFrom == nil)
        #expect(c.status == .off)
    }

    /// The setting off with Keep going still holding (an Off whose Keep going save failed): the launch saves what it
    /// held, as Keep going's Off does (decision 1), then deletes the buffer and ends Keep going. Nothing listens.
    @Test func launchWithTheSettingOffSavesWhatKeepGoingHeldThenDeletesTheBuffer() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        try AlwaysOnSeed.writeBuffer(minutes: 3, endingAt: rig.clock.date, directory: rig.dir)
        rig.settings.alwaysOnKeepFrom = rig.clock.date.addingTimeInterval(-180)
        let c = rig.makeController()
        #expect(c.keepGoingFrom != nil)
        c.prepareOnLaunch(otherCopyRunning: false)
        await c.savesSettled()
        #expect(rig.settings.alwaysOnKeepFrom == nil)
        let rows = try rig.recordings()
        #expect(rows.count == 1)
        #expect(abs((rows.first?.duration ?? 0) - 180) < 1)
        #expect(c.lastToast?.kind == .keepGoingEnded && c.lastToast?.recordingID == rows.first?.id)
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(c.keepGoingFrom == nil)
        #expect(!rig.settings.alwaysOn)
        #expect(c.status == .off)
        #expect(await rig.startCount() == 0)
    }

    /// A menu (or the panel, or Settings) opened before launch has asked about another copy (the Mac's relaunch waits
    /// up to 10 s for the old copy, which may still be writing): refreshing touches nothing, not even an empty segment
    /// that copy has just opened, or a segment over an hour old.
    @Test func refreshingBeforeLaunchTouchesNothing() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: rig.clock.date.addingTimeInterval(-7200), directory: rig.dir)
        try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: rig.clock.date, directory: rig.dir)
        let open = SegmentName.make(start: SegmentName.canonical(rig.clock.date), run: SegmentName.randomRun(), seq: 0)
        let writer = try WAVFileWriter(url: rig.dir.appendingPathComponent(open), sampleRate: AlwaysOnBuffer.sampleRate)
        try writer.finish()
        let before = try FileManager.default.contentsOfDirectory(atPath: rig.dir.path).sorted()
        let c = rig.makeController()
        c.refreshBuffer()
        #expect(try FileManager.default.contentsOfDirectory(atPath: rig.dir.path).sorted() == before)
        #expect(before.contains(open))
        #expect(c.saveChoices.isEmpty && c.bufferedSeconds == 0)
    }

    @Test func anotherCopyRunningLeavesTheBufferAlone() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        // An old segment, a recent one and an unknown old file: all the other copy's.
        try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: rig.clock.date.addingTimeInterval(-7200), directory: rig.dir)
        try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: rig.clock.date, directory: rig.dir)
        let junk = rig.dir.appendingPathComponent("newer-format.bin")
        try Data([1, 2, 3]).write(to: junk)
        try FileManager.default.setAttributes([.modificationDate: rig.clock.date.addingTimeInterval(-7200)],
                                              ofItemAtPath: junk.path)
        let before = try FileManager.default.contentsOfDirectory(atPath: rig.dir.path).sorted()
        var other = true
        let c = rig.makeController(otherCopy: { other })
        c.prepareOnLaunch(otherCopyRunning: true)
        await c.launched(inBackground: false)
        c.heartbeat()
        _ = await c.save(.all(minutes: 2))
        await rig.settle()
        #expect(c.status == .unavailable(.otherCopy))
        #expect(await rig.startCount() == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: rig.dir.path).sorted() == before)
        #expect(try rig.recordings().isEmpty)
        // When it quits, this copy repairs, prunes and arms.
        other = false
        c.otherCopyMayHaveQuit()
        #expect(await rig.waitFor { c.status == .listening })
        #expect(!FileManager.default.fileExists(atPath: junk.path))
        #expect(rig.segments.count == 2, "the old segments were pruned")
    }

    @Test func notInThisBuildIsUnavailableAndNeverCaptures() async throws {
        let rig = try await AlwaysOnRig(platform: .mac, inThisBuild: false)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        rig.settings.alwaysOnKeepFrom = rig.clock.date.addingTimeInterval(-7_200)
        try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: rig.clock.date.addingTimeInterval(-3 * 3_600),
                                     directory: rig.dir)
        let before = try FileManager.default.contentsOfDirectory(atPath: rig.dir.path).sorted()
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        // A Debug build shares the container and the defaults with the installed app: its buffer and Keep going are
        // never touched, not even old segments.
        #expect(try FileManager.default.contentsOfDirectory(atPath: rig.dir.path).sorted() == before)
        #expect(rig.settings.alwaysOnKeepFrom == rig.clock.date.addingTimeInterval(-7_200))
        await rig.controller.launched(inBackground: false)
        await rig.controller.enable()
        rig.controller.heartbeat()
        rig.timers.fire(atOrBefore: 60)
        await rig.settle()
        #expect(rig.controller.status == .unavailable(.debugBuild))
        #expect(await rig.startCount() == 0)
        #expect(!rig.controller.holdsSession)
        #expect(try FileManager.default.contentsOfDirectory(atPath: rig.dir.path).sorted() == before)
    }

    /// The switches (Settings, the panel, the menu bar) must not change the shared setting where this copy has no buffer
    /// of its own: turned off there, the installed app would delete its buffer and Keep going unsaved at its next launch.
    @Test func onlyACopyThatOwnsTheBufferMayChangeTheSetting() async throws {
        let debug = try await AlwaysOnRig(platform: .mac, inThisBuild: false)
        defer { debug.cleanUp() }
        // Off: a Debug build still says why its switch is disabled; the panel's line (on only) says nothing.
        #expect(!debug.controller.mayChangeSetting)
        #expect(debug.controller.unavailableFootnote(whileOff: true)
                == AlwaysOnCopy.unavailableFootnote(.debugBuild, platform: .mac))
        #expect(debug.controller.unavailableFootnote(whileOff: false) == nil)
        debug.settings.alwaysOn = true
        debug.settings.alwaysOnConsentShown = true
        debug.controller.prepareOnLaunch(otherCopyRunning: false)
        await debug.controller.launched(inBackground: false)
        await debug.settle()
        #expect(debug.controller.status == .unavailable(.debugBuild))
        #expect(!debug.controller.mayChangeSetting)
        #expect(debug.controller.unavailableFootnote(whileOff: false)
                == AlwaysOnCopy.unavailableFootnote(.debugBuild, platform: .mac))

        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        #expect(rig.controller.mayChangeSetting, "off, in a build with always-on")
        #expect(rig.controller.unavailableFootnote(whileOff: true) == nil)
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        var other = true
        let c = rig.makeController(otherCopy: { other })
        c.prepareOnLaunch(otherCopyRunning: true)
        await c.launched(inBackground: false)
        await rig.settle()
        #expect(c.status == .unavailable(.otherCopy))
        #expect(!c.mayChangeSetting, "the other copy owns the buffer")
        #expect(c.unavailableFootnote(whileOff: true) == AlwaysOnCopy.unavailableFootnote(.otherCopy, platform: .mac))
        other = false
        c.otherCopyMayHaveQuit()
        #expect(await rig.waitFor { c.status == .listening })
        #expect(c.mayChangeSetting)
        #expect(c.unavailableFootnote(whileOff: true) == nil)
        await c.disable()
        await rig.settle()
    }

    /// The setting is shared with the other copy: turned off there, this copy must not start listening when it quits.
    @Test func whenTheOtherCopyQuitsTheSettingIsReadAgain() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: rig.clock.date, directory: rig.dir)
        var other = true
        let c = rig.makeController(otherCopy: { other })
        c.prepareOnLaunch(otherCopyRunning: true)
        await c.launched(inBackground: false)
        await rig.settle()
        #expect(c.status == .unavailable(.otherCopy))
        // In the other copy: Turn Off Always-On (it writes the shared key and deletes the buffer), then it quits.
        AppSettings(defaults: rig.defaults).alwaysOn = false
        rig.paths.removeAlwaysOn()
        other = false
        c.otherCopyMayHaveQuit()
        await rig.settle()
        #expect(!rig.settings.alwaysOn)
        #expect(c.status == .off)
        #expect(await rig.startCount() == 0)
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))

        // And the other way round: turned on there, this copy listens once it quits.
        let rig2 = try await AlwaysOnRig(platform: .mac)
        defer { rig2.cleanUp() }
        var other2 = true
        let c2 = rig2.makeController(otherCopy: { other2 })
        c2.prepareOnLaunch(otherCopyRunning: true)
        await c2.launched(inBackground: false)
        let there = AppSettings(defaults: rig2.defaults)
        there.alwaysOn = true
        there.alwaysOnConsentShown = true
        other2 = false
        c2.otherCopyMayHaveQuit()
        #expect(await rig2.waitFor { c2.status == .listening })
        #expect(rig2.timers.isPending(AlwaysOnController.heartbeatInterval), "the heartbeat runs")
        await c2.disable()
        await rig2.settle()
    }

    @Test func noBuiltInMicrophoneIsUnavailableAndRetriedOnTheHeartbeat() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.engine.failNextStarts([.noBuiltInMic])
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.controller.enable()
        await rig.settle()
        #expect(rig.controller.status == .unavailable(.noBuiltInMic))
        #expect(!rig.timers.isPending(1), "no backoff for an unavailable cause")
        rig.controller.heartbeat()
        #expect(await rig.waitFor { rig.controller.status == .listening })
    }

    @Test func aDeniedMicrophoneIsUnavailable() async throws {
        let rig = try await AlwaysOnRig(mic: .denied)
        defer { rig.cleanUp() }
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.controller.enable()
        await rig.settle()
        #expect(rig.controller.status == .unavailable(.micDenied))
        #expect(await rig.startCount() == 0)
    }

    // MARK: Off

    @Test func disablingDeletesTheBufferAtOnceAndClearsTheNotifier() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(2)
        #expect(!rig.segments.isEmpty)
        let toast = await rig.controller.disable()
        #expect(toast == nil, "nothing to save without Keep going")
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(rig.controller.status == .off)
        #expect(!rig.settings.alwaysOn)
        #expect(!rig.controller.holdsSession)
        #expect(rig.captures.open.isEmpty)
        await rig.settle()
        #expect(rig.notifier.calls.last == .clear)
        #expect(rig.controller.saveChoices.isEmpty && rig.controller.bufferedSeconds == 0)
        #expect(try rig.recordings().isEmpty)
    }

    @Test func theMenuInputFollowsTheController() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(6)
        let input = rig.controller.menuInput
        #expect(input.status == .listening && input.enabled && !input.keepGoingOn)
        // Six minutes and the first chunk's length: All rounds up.
        #expect(input.choices == [.last(5), .all(7)])
        #expect(AlwaysOnCopy.status(input.status, keepGoing: false, keptSeconds: 0, bufferedSeconds: input.bufferedSeconds,
                                    platform: .mac) == "Listening · last 6 min")
        let state = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true, alwaysOn: input)
        #expect(state.icon == .listening)
    }

    /// An iPhone Debug build installed over a build that listened keeps the container: it never captures, but it still
    /// prunes the buffer it inherited, so old sound never outlives the hour (Keep going's hold is honoured).
    @Test func anIPhoneBuildWithoutAlwaysOnStillPrunesTheBufferItInherited() async throws {
        let rig = try await AlwaysOnRig(platform: .iPhone, inThisBuild: false)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        let now = rig.clock.date
        let old = try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: now.addingTimeInterval(-2 * 3_600), directory: rig.dir)
        let recent = try AlwaysOnSeed.writeBuffer(minutes: 10, endingAt: now, directory: rig.dir)
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        await rig.settle()
        #expect(Set(rig.segments.map(\.name)) == Set(recent.map(\.name)), "the 2 h old sound is gone, the recent kept")
        #expect(!old.contains { rig.segments.map(\.name).contains($0.name) })
        #expect(rig.controller.status == .unavailable(.debugBuild))
        #expect(rig.controller.saveChoices.isEmpty)
        #expect(await rig.startCount() == 0)
        // An hour and more later, the heartbeat prunes the rest.
        rig.clock.advance(3_600 + 60)
        rig.controller.heartbeat()
        #expect(rig.segments.isEmpty)
        #expect(await rig.startCount() == 0)
    }

    @Test func anIPhoneBuildWithoutAlwaysOnHonoursKeepGoingsHold() async throws {
        let rig = try await AlwaysOnRig(platform: .iPhone, inThisBuild: false)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        let now = rig.clock.date
        rig.settings.alwaysOnKeepFrom = now.addingTimeInterval(-3 * 3_600)
        let held = try AlwaysOnSeed.writeBuffer(minutes: 5, endingAt: now.addingTimeInterval(-2 * 3_600), directory: rig.dir)
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        #expect(Set(rig.segments.map(\.name)) == Set(held.map(\.name)))
        #expect(try rig.recordings().isEmpty, "a build without always-on saves nothing")
    }

    @Test func aMacBuildWithoutAlwaysOnLeavesTheBufferAlone() async throws {
        let rig = try await AlwaysOnRig(platform: .mac, inThisBuild: false)
        defer { rig.cleanUp() }
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        let old = try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: rig.clock.date.addingTimeInterval(-2 * 3_600),
                                               directory: rig.dir)
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.launched(inBackground: false)
        rig.controller.heartbeat()
        #expect(Set(rig.segments.map(\.name)) == Set(old.map(\.name)), "the container is /Applications/Transcribe.app's")
    }
}
