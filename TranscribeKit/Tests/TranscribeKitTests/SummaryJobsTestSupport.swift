import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// A sleep the test ends by hand (`fire()`), for the summary jobs' wake task. A cancelled sleep throws at once.
final class ManualSleeper: Sendable {
    private struct State {
        var next = 0
        var waiters: [Int: CheckedContinuation<Void, any Error>] = [:]
        var requests: [Duration] = []
    }
    private let state = Mutex(State())

    /// Every duration asked for, in order.
    var requests: [Duration] { state.withLock { $0.requests } }
    /// Sleeps not ended yet.
    var pending: Int { state.withLock { $0.waiters.count } }

    var sleep: @Sendable (Duration) async throws -> Void { { [self] d in try await self.wait(d) } }

    private func wait(_ d: Duration) async throws {
        let id = state.withLock { s -> Int in
            s.next += 1
            s.requests.append(d)
            return s.next
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                let cancelled = state.withLock { s -> Bool in
                    if Task.isCancelled { return true }
                    s.waiters[id] = c
                    return false
                }
                if cancelled { c.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let c = state.withLock { $0.waiters.removeValue(forKey: id) }
            c?.resume(throwing: CancellationError())
        }
    }

    /// Ends every pending sleep.
    func fire() {
        let all = state.withLock { s -> [CheckedContinuation<Void, any Error>] in
            defer { s.waiters = [:] }
            return Array(s.waiters.values)
        }
        for c in all { c.resume() }
    }
}

/// A gate that holds every waiter until the test opens it, and stays open after.
final class OpenLatch: Sendable {
    private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let open = state.withLock { s -> Bool in
                if !s.open { s.waiters.append(c) }
                return s.open
            }
            if open { c.resume() }
        }
    }

    func open() {
        let all = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            s.open = true
            defer { s.waiters = [] }
            return s.waiters
        }
        for c in all { c.resume() }
    }
}

/// A count shared between a notification handler and the test.
final class SharedCount: Sendable {
    private let value = Mutex(0)
    var value_: Int { value.withLock { $0 } }
    func add() { value.withLock { $0 += 1 } }
}

/// Counts the saves of a context that touched an entity.
@MainActor
final class SaveCounter {
    private let count = SharedCount()
    private var observer: (any NSObjectProtocol)?
    var saves: Int { count.value_ }

    init(context: ModelContext, entity: String) {
        let key = ModelContext.NotificationKey.self
        let count = self.count
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context,
                                                          queue: nil) { note in
            let info = note.userInfo ?? [:]
            let ids = (info[key.insertedIdentifiers.rawValue] as? [PersistentIdentifier] ?? [])
                + (info[key.updatedIdentifiers.rawValue] as? [PersistentIdentifier] ?? [])
            if ids.contains(where: { $0.entityName == entity }) { count.add() }
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}

/// A duration in milliseconds.
func milliseconds(_ d: Duration) -> Double {
    Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
}

/// A background bridge whose short tasks the test ends (`expire()`), as iOS ends one.
final class SummaryTaskBridge: BackgroundTaskBridge, Sendable {
    private let state = Mutex<(names: [String], expiries: [@Sendable () -> Void], ended: Int)>(([], [], 0))
    var names: [String] { state.withLock { $0.names } }
    var ended: Int { state.withLock { $0.ended } }

    func begin(recordingID: UUID, title: String, onExpire: @escaping @Sendable () -> Void) async -> BackgroundToken? { nil }
    func update(_ token: BackgroundToken, fraction: Double, subtitle: String) async {}
    func end(_ token: BackgroundToken, success: Bool) async { state.withLock { $0.ended += 1 } }
    func beginShortTask(name: String, onExpire: @escaping @Sendable () -> Void) async -> BackgroundToken? {
        state.withLock {
            $0.names.append(name)
            $0.expiries.append(onExpire)
        }
        return BackgroundToken()
    }

    /// Ends every short task's time, as the system does.
    func expire() {
        let all = state.withLock { s -> [@Sendable () -> Void] in
            defer { s.expiries = [] }
            return s.expiries
        }
        for e in all { e() }
    }
}

/// A flag a scripted reply can set from the generator's actor and a gate can read on the main actor.
final class JobFlag: Sendable {
    private let value = Mutex(false)
    var isOn: Bool { value.withLock { $0 } }
    func set(_ on: Bool) { value.withLock { $0 = on } }
}

/// A fake-engine `AppEnvironment` (in-memory store, UI-test defaults of its own) with the scripted language provider,
/// a clock the test moves, conditions it sets, a short-task bridge it expires and a wake sleep it fires.
@MainActor
final class SummaryApp {
    let clock = TestClock()
    let conditions = FakeAlwaysOnConditions()
    let provider: FakeLanguageProvider
    let bridge = SummaryTaskBridge()
    let sleeper = ManualSleeper()
    let app: AppEnvironment
    let suite: String
    /// Builds recordings through the store API on the app's own container (this device's channel).
    let harness: WP3Harness
    /// The same, on another device's channel.
    let otherHarness: WP3Harness

    var jobs: SummaryJobs { app.summaries! }
    var ranking: ModelRanking { app.ranking! }
    /// This device's row of `key` (Apple's unless given).
    func row(_ key: ModelKey = .apple) -> RowRef { RowRef(device: ranking.selfID, key: key) }
    /// The key of a recording's failures on one of this device's rows (Apple's unless given).
    func failureKey(_ id: UUID, _ key: ModelKey = .apple) -> RowFailureKey { RowFailureKey(recordingID: id, row: row(key)) }
    var generator: ScriptedTextGenerator { provider.textGenerator }
    var store: LibraryStore { jobs.store }
    var context: ModelContext { app.container.mainContext }

    init(platform: DevicePlatform = .mac, provider: FakeLanguageProvider? = nil, arguments: [String] = [],
         syncTransport: (any SyncTransport)? = nil, phased: Bool = false, installID: String = "summary-app",
         beforePrepareStage: (@Sendable (PrepareStage) async -> Void)? = nil,
         localModelSource: FakeLocalModelSource? = nil, opener: (any ServerAppOpening)? = nil,
         defaults: UserDefaults? = nil, hostedModelSource: FakeHostedModelSource? = nil) throws {
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting] + arguments,
                                  environment: [:])
        let provider = provider ?? FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        self.provider = provider
        suite = "summary-jobs-\(UUID().uuidString)"
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("summary-jobs-\(UUID().uuidString)", isDirectory: true))
        var phase: (@MainActor () -> AppPhase)?
        if phased { phase = { @MainActor in AppPhase.active } }
        let app = try AppEnvironment(config: config,
                                     engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script),
                                                              beforeStage: beforePrepareStage),
                                     background: bridge, deviceIdentity: FixedDeviceIdentity(installID), seeder: nil,
                                     syncTransport: syncTransport, activityPhase: phase,
                                     alwaysOnInThisBuild: false, paths: paths,
                                     defaults: defaults ?? UserDefaults(suiteName: suite)!,
                                     platform: platform, languageProvider: provider,
                                     localModelSource: localModelSource, hostedModelSource: hostedModelSource,
                                     serverAppOpener: opener,
                                     summaryConditions: conditions,
                                     clock: clock.appClock)
        self.app = app
        guard let jobs = app.summaries else { throw CocoaError(.featureUnsupported) }
        let channel = jobs.store.localChannel
        harness = try WP3Harness(container: app.container, paths: app.paths, channel: channel)
        otherHarness = try WP3Harness(container: app.container, paths: app.paths,
                                      channel: channel == CaptureChannel.mac ? CaptureChannel.iphone : CaptureChannel.mac)
        jobs.sleep = sleeper.sleep
        jobs.retryWait = { _ in }
        jobs.hashes.delay = .zero
    }

    /// Launches and waits until the speech models are ready (their setup counts as busy).
    func launch() async {
        await app.onLaunch()
        #expect(await wp3WaitFor(.seconds(600)) { self.app.models.status == .ready })
        await jobs.hashes.settle()
    }

    /// A finished two-speaker recording (conversation B), Liam named, made `ago` seconds before the test clock's now.
    @discardableResult
    func record(other: Bool = false, ago: TimeInterval = 60) throws -> UUID {
        let h = other ? otherHarness : harness
        let id = try h.readyRecording(turns: SeedContent.conversationB,
                                      drafts: [WP3Docs.draft("S1", 1, clean: 12, vector: nil),
                                               WP3Docs.draft("S2", 2, clean: 8, vector: nil)],
                                      createdAt: clock.date.addingTimeInterval(-ago))
        _ = try h.store.nameSpeaker(recordingID: id, key: "S1", as: .newPerson(name: "Liam"), remember: false)
        return id
    }

    func recording(_ id: UUID) throws -> Recording { try store.recording(id) }
    func stored(_ id: UUID) throws -> StoredSummary { try recording(id).storedSummary }
    func hash(_ id: UUID) throws -> String { SummaryInputs.make(try recording(id)).hash }

    /// Renames speaker S2 (a local input change).
    func rename(_ id: UUID, to name: String) throws {
        let r = try recording(id)
        if let s = r.speaker("S2"), s.label == .named {
            s.nameSnapshot = name
            try context.save()
        } else {
            _ = try store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: name), remember: false)
        }
    }

    /// A summary as another device made it, for the current inputs (or `inputs`).
    func foreignSummary(_ id: UUID, provider: String = "apple", model: String = "apple.core3", declined: Bool = false,
                        inputs: String? = nil, inputsVersion: Int = SummaryInput.version,
                        title: String = "From elsewhere") throws -> RecordingSummary {
        let by = RecordingSummary.Provenance(device: UUID(), channel: CaptureChannel.iphone, provider: provider,
                                             model: model, inputs: try inputs ?? hash(id), inputsVersion: inputsVersion,
                                             promptVersion: 1, madeAt: clock.date, how: .auto)
        return declined ? .declined(.refused, method: .structured, by: by)
            : .ready(title: title, overview: "Made elsewhere.", method: .structured, by: by)
    }

    /// Stores `summary` as if it had arrived.
    func store(_ summary: RecordingSummary, on id: UUID) throws {
        let r = try recording(id)
        r.summaryData = try summary.encode()
        r.autoTitle = RecordingSummary.read(r.summaryData).autoTitle
        try context.save()
    }

    /// The generator's requests when the hold was queued.
    private var holdBase = 0

    /// The next model call holds until its job is cancelled.
    func enqueueHold() async {
        holdBase = await generator.requests.count
        await generator.enqueue(.hold)
    }

    /// Waits until the job of `id` runs and a model call took the hold (not just until the job started: a job
    /// cancelled before its first call would leave the hold queued for the next job).
    func holding(_ id: UUID) async -> Bool {
        let base = holdBase
        return await wp3WaitFor(.seconds(600)) {
            guard self.jobs.current?.job.id == id else { return false }
            return await self.generator.requests.count > base
        }
    }

    /// What the jobs and the busy facts are now, for a failure message.
    func diagnostics() -> String {
        let j = jobs
        let ready = ((try? store.readyRecordings()) ?? []).map { r in
            "\(r.id.uuidString.prefix(4)) stage=\(r.stage) dirty=\(j.hashes.isDirty(r.id)) entry=\(j.hashes.entry(r.id) != nil) summary=\(r.summaryData != nil) settled=\(j.sync?.isSettled(recordingID: r.id) ?? true)"
        }
        return "loop=\(j.loopTask != nil) rerun=\(j.rerun) current=\(String(describing: j.current?.job)) held=\(String(describing: j.heldNow)) "
            + "busy=\(j.isBusy()) recorder=\(app.recorder.state) processing=\(app.monitor.isProcessing) owner=\(String(describing: app.captureGate.owner)) "
            + "models=\(app.models.status) cap=\(j.localCapability) hold=\(String(describing: j.automaticHold())) runs=\(j.jobsRun) "
            + "waiters=\(j.waiters.count) failures=\(j.failures) all=\(((try? context.fetch(FetchDescriptor<Recording>())) ?? []).map { "\($0.id.uuidString.prefix(4)):\($0.stage)" }) ready=\(ready)"
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: app.paths.root)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

/// Summary jobs over a `FakeDevice` (sync tests): the device's store, settings, sync and clock, with a model list read
/// through a heartbeat of its own (its sync state the device's), and no reporter (nothing is written to the device record).
@MainActor
func summaryJobs(on device: FakeDevice, provider: FakeLanguageProvider? = nil,
                 platform: DevicePlatform = .mac, local: FakeLocalModelSource? = nil,
                 opener: (any ServerAppOpening)? = nil) -> SummaryJobs {
    let provider = provider ?? FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
    let providers = LanguageProviders(onDevice: provider, local: local, platform: platform)
    let heartbeat = DeviceHeartbeat(store: device.store, appVersion: "0.5.0")
    heartbeat.sync = { [weak sync = device.sync] in sync?.heartbeatState ?? .off }
    let ranking = ModelRanking(store: device.store, providers: providers, heartbeat: heartbeat,
                               settings: device.settings, clock: device.clock.appClock)
    let jobs = SummaryJobs(store: device.store, settings: device.settings, ranking: ranking, sync: device.sync,
                           clock: device.clock.appClock, conditions: FakeAlwaysOnConditions(), platform: platform)
    jobs.opener = opener
    jobs.hashes.delay = .zero
    jobs.retryWait = { _ in }
    jobs.sleep = ManualSleeper().sleep
    jobs.launched()
    return jobs
}
