import Foundation
import Observation
import os
import SwiftData
import TranscribeCore

/// A Summarise Again by hand that this device's model declined over a ready summary: why, and the provenance of the
/// ready summary it was declined over. The Summary section shows the declined line only while that summary is the one
/// on screen (`SummarySectionModel.make`), never under a later one written here or arriving through sync.
public struct SummaryAskedDecline: Equatable, Sendable {
    public var reason: RecordingSummary.DeclineReason
    public var over: RecordingSummary.Provenance

    public init(reason: RecordingSummary.DeclineReason, over: RecordingSummary.Provenance) {
        self.reason = reason; self.over = over
    }
}

/// Makes, remakes, holds and reports the summaries of this device's library (`summaries-engine.md` "Decisions: the
/// jobs"). Owned by `AppEnvironment`, modelled on `AudioSync`: the backlog is derived from the store on every pass and
/// never stored, one job runs at a time, and it runs with sync off. It never takes the processing coordinator's
/// exclusive engine: it waits for the device to be free instead (`isBusy`), and a capture claim cancels its job.
///
/// What it knows lives in the store (the summary, `summaryDeclinedHere`); everything else (the inputs hashes and the
/// changes seen, the backoff, the requests by hand, the transcripts opened) is in memory and forgotten at relaunch.
@MainActor @Observable
public final class SummaryJobs {
    /// Bumps whenever anything a status reads may have changed. Views that show a summary read it.
    public internal(set) var revision = 0
    /// The job in flight's progress, by recording.
    public internal(set) var progress: [UUID: ChunkedSummariser.Progress] = [:]
    /// Summarise Again by hand that this device's model declined over a ready summary (the ready one is kept; the
    /// view shows the failure line under that summary only). Cleared by the next request for it and by a summary
    /// written here; one that arrives through sync is told apart by `SummaryAskedDecline.over`.
    public internal(set) var askedDeclined: [UUID: SummaryAskedDecline] = [:]
    /// What this device can do about summaries now: its `Device` record says so (`DeviceHeartbeat.setSummarizer`).
    public internal(set) var localCapability: SummarizerState = .unsupported
    /// Chat answers being made now (chat sets it): automatic jobs wait while any runs, and go on when the last ends.
    public private(set) var chatsResponding = 0 {
        didSet { if chatsResponding < oldValue { pump() } }
    }

    /// Every `chatStarted()` so far (tests only): a hold taken and released between two looks at `chatsResponding`
    /// still counts here.
    @ObservationIgnored private(set) var chatStarts = 0

    /// A chat began making an answer (`TranscriptChat.send`) or preparing (`TranscriptChat.prepare`): automatic jobs
    /// hold until it ends.
    public func chatStarted() {
        chatStarts += 1
        chatsResponding += 1
    }

    /// A chat's answer ended (finished, failed, stopped or the chat was dropped); the jobs go on after the last.
    public func chatEnded() { chatsResponding = max(0, chatsResponding - 1) }

    // MARK: Set by `AppEnvironment` (defaults suit tests)

    /// A recording, processing, the speech models' setup or a dictation runs.
    @ObservationIgnored public var isBusy: @MainActor () -> Bool = { false }
    /// Who holds the microphone (a recording or a dictation), if anyone.
    @ObservationIgnored public var captureOwner: @MainActor () -> CaptureGate.Owner? = { nil }
    /// The app is in front (the Mac always is).
    @ObservationIgnored public var isInFront: @MainActor () -> Bool = { true }
    @ObservationIgnored public var background: (any BackgroundTaskBridge)?
    /// Called when `localCapability` or the model id changes (the heartbeat writes the device record).
    @ObservationIgnored public var onCapabilityChange: (@MainActor (SummarizerState, String?) -> Void)?
    /// Reads a shared copy for the recipient's own summary (`SharedWithMeCoordinator.summarySource`); nil without the
    /// recipient coordinator (`makeOwnSummary` then refuses every copy).
    @ObservationIgnored public var sharedSource: (@MainActor (String) -> SharedSummarySource?)?

    // MARK: Tests

    /// The wake task's sleep.
    @ObservationIgnored var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    /// The summariser's wait before its retry after `timeout` or `busy`.
    @ObservationIgnored var retryWait: ChunkedSummariser.Wait = { try await Task.sleep(for: $0) }

    @ObservationIgnored let store: LibraryStore
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored public let providers: LanguageProviders
    @ObservationIgnored weak var sync: SyncCoordinator?
    @ObservationIgnored let clock: AppClock
    @ObservationIgnored let conditions: any AlwaysOnConditions
    @ObservationIgnored let platform: DevicePlatform
    @ObservationIgnored let hashes: SummaryHashCache
    @ObservationIgnored let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "summary")

    // MARK: Memory (forgotten at relaunch)

    @ObservationIgnored var launched = false
    @ObservationIgnored var launchedAt = Date.distantPast
    /// Summarise Again / Summarise / Try Again, oldest first.
    @ObservationIgnored var asked: [UUID] = []
    /// The recipient's own summaries asked for (`makeOwnSummary`), by copy key, oldest first.
    @ObservationIgnored var askedShared: [String] = []
    /// Transcripts opened this run: first in line, and on the iPhone outside the 30-day window too.
    @ObservationIgnored var opened: Set<UUID> = []
    /// Transient failures in a row, when the next automatic try may run, and what the view says meanwhile.
    @ObservationIgnored var failures: [UUID: Int] = [:]
    @ObservationIgnored var retryAt: [UUID: Date] = [:]
    @ObservationIgnored var lastFailure: [UUID: SummaryFailure] = [:]
    /// The model id of the provider in use while it is available.
    @ObservationIgnored var modelID: String?
    @ObservationIgnored var capabilityKey: String?
    @ObservationIgnored var chosenKind: LanguageProviderKind

    // The loop
    @ObservationIgnored var loopTask: Task<Void, Never>?
    @ObservationIgnored var loopID = 0
    @ObservationIgnored var rerun = false
    @ObservationIgnored var current: Running?
    @ObservationIgnored var jobToken = 0
    @ObservationIgnored var backgroundToken: BackgroundToken?
    /// Recordings this pass already ran automatically (a pass never runs one twice).
    @ObservationIgnored var attempted: Set<UUID> = []
    /// The remake budget, kept across passes (a pass starts at every trigger, and each remake's own write is one):
    /// when the first remake of the window started, and how many started since. At most `SummaryPolicy.remakesPerPass`
    /// start in any `SummaryPolicy.remakePassGap`.
    @ObservationIgnored var remakeWindowStart: Date?
    @ObservationIgnored var remakesInWindow = 0
    /// Tests: the recordings whose jobs started, in order (the last 100).
    @ObservationIgnored var startedJobs: [UUID] = []
    /// What holds the job in flight at its gate, if anything.
    @ObservationIgnored var heldNow: SummaryHold?
    /// Tests: how many times the loop or a job's gate looked at what holds work (proof that a hold was looked at
    /// again after a change, rather than a wait that may have been too short).
    @ObservationIgnored var holdChecks = 0
    @ObservationIgnored var waiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored var wakeTask: Task<Void, Never>?
    @ObservationIgnored var wakeAt: Date?
    /// Tests: how many jobs ran, and the most that ran at once.
    @ObservationIgnored var jobsRun = 0
    @ObservationIgnored var maxConcurrentJobs = 0
    @ObservationIgnored var runningJobs = 0
    /// Views' hashing of recordings with no cached hash (`viewStatus(of:)`), one task per recording.
    @ObservationIgnored var viewHashing: [UUID: Task<Void, Never>] = [:]

    public init(store: LibraryStore, settings: AppSettings, providers: LanguageProviders, sync: SyncCoordinator?,
                clock: AppClock, conditions: any AlwaysOnConditions, platform: DevicePlatform) {
        self.store = store
        self.settings = settings
        self.providers = providers
        self.sync = sync
        self.clock = clock
        self.conditions = conditions
        self.platform = platform
        self.chosenKind = providers.chosenKind
        let hashes = SummaryHashCache(store: store, clock: clock)
        self.hashes = hashes
        hashes.isRemote = { [weak sync] in sync?.isApplyingRemote ?? false }
        hashes.onRecomputed = { [weak self] in self?.pump() }
        hashes.startObserving()
        conditions.setOnChange { [weak self] in
            Task { @MainActor in self?.pump() }
        }
        providers.addAvailabilityObserver { [weak self] in
            self?.refreshCapability()
            self?.pump()
        }
        sync?.addRoundObserver { [weak self] _ in self?.pump() }
        followSettings()
    }

    // MARK: Triggers

    /// Launch has ended (after the speech models' prepare started): jobs may run from now on.
    public func launched(now: Date? = nil) {
        guard !launched else { return }
        launched = true
        launchedAt = now ?? clock.now
        pump()
    }

    /// The transcript is on screen: its summary comes first, and on the iPhone it is made even when older than 30 days.
    public func transcriptOpened(_ id: UUID) {
        opened.insert(id)
        pump()
    }

    /// Summarise, Try Again or Summarise Again: needs this device's provider available; ignores the switch, the
    /// handoff wait, Low Power Mode and `.serious` heat; pre-empts an automatic job; runs even when the summary is
    /// current.
    public func summariseNow(_ id: UUID) {
        if !asked.contains(id) { asked.append(id) }
        askedDeclined[id] = nil
        failures[id] = nil
        retryAt[id] = nil
        lastFailure[id] = nil
        if let c = current, c.job.how == .auto { cancelCurrent(.preempted) }
        revision += 1
        pump()
    }

    /// The app came to the front (`.active`) or left it (`.background`). iPhone: a job in flight when the app leaves
    /// holds a short background task, and is cancelled (it runs again later) when that time ends.
    public func appPhase(_ phase: AppPhase) {
        switch phase {
        case .active: pump()
        case .background: holdBackgroundTime()
        case .inactive: break
        }
    }

    /// A recording or a dictation claimed the microphone: the job in flight stops at once (it runs again later).
    public func captureClaimed() {
        if current != nil { cancelCurrent(.capture) }
        revision += 1
    }

    /// Something a job waits on may have changed: wakes a job held at its gate, and starts the loop when work may run.
    public func pump() {
        resumeWaiters()
        guard launched else { return }
        refreshCapability()
        revision += 1
        guard loopTask == nil else { rerun = true; return }
        loopID += 1
        let id = loopID
        rerun = false
        loopTask = Task { [weak self] in
            await self?.loop(id: id)
            self?.loopEnded(id)
        }
    }

    // MARK: Capability

    /// What this device can do about summaries: the hosted-model stub chosen → unsupported; available → ready
    /// (switch on) or off; Apple Intelligence off; the model not ready → preparing; anything else → unsupported. A
    /// model server on this Mac that is not running, or lacks its model, is unsupported too: another device's wait
    /// wording is about Apple Intelligence, which would be wrong for it.
    public nonisolated static func capability(kind: LanguageProviderKind, availability: LanguageAvailability,
                                  autoSummaries: Bool) -> SummarizerState {
        switch kind {
        case .remoteAPI: return .unsupported
        case .localServer: return availability.isAvailable ? (autoSummaries ? .ready : .off) : .unsupported
        case .apple, .fake: break
        }
        switch availability {
        case .available: return autoSummaries ? .ready : .off
        case .unavailable(.appleIntelligenceOff): return .appleIntelligenceOff
        case .unavailable(.modelNotReady): return .preparing
        case .unavailable: return .unsupported
        }
    }

    /// Reads the capability again and tells the heartbeat when it, the provider or its model changed (`force`: tell
    /// it anyway, as at launch, once the heartbeat is wired).
    public func refreshCapability(force: Bool = false) {
        let kind = providers.chosenKind
        let provider = providers.current
        let availability = provider.availability()
        let state = Self.capability(kind: kind, availability: availability, autoSummaries: settings.autoSummaries)
        // The provider itself is part of the key: the local server's is replaced when its address or model changes,
        // and the model's name must then be read again even when it is as available as the last one.
        let key = "\(kind.rawValue)|\(availability)|\(state.rawValue)|\(ObjectIdentifier(provider).hashValue)"
        guard key != capabilityKey || force else { return }
        capabilityKey = key
        modelID = availability.isAvailable ? (try? provider.generator())?.info.modelID : nil
        localCapability = state
        revision += 1
        log.notice("Summaries here: \(state.rawValue, privacy: .public)")
        // Before launch only the launch's forced call reports it (the device record is written from launch on).
        if launched || force { onCapabilityChange?(state, modelID) }
    }

    /// Follows the switch and the provider choice: turning the switch off drops an automatic job, a provider change
    /// drops any job (neither counts as a failure).
    private func followSettings() {
        let snapshot = withObservationTracking {
            (settings.autoSummaries, providers.chosenKind)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followSettings() }
        }
        settingsChanged(autoSummaries: snapshot.0, kind: snapshot.1)
    }

    private func settingsChanged(autoSummaries: Bool, kind: LanguageProviderKind) {
        if let c = current {
            if kind != chosenKind {
                cancelCurrent(.dropped)
            } else if !autoSummaries, c.job.how == .auto {
                cancelCurrent(.dropped)
            }
        }
        chosenKind = kind
        refreshCapability()
        pump()
    }

    // MARK: Status

    /// This device's id as a summary's `by.device` names it (`LibraryStore.deviceRecordID`): the Summary section's
    /// "Made on this Mac" reads it. Nil while the install id is not known.
    public var deviceID: UUID? { store.deviceRecordID }

    /// What the recording's summary section shows (`SummaryStatus.resolve`).
    public func status(of r: Recording) -> SummaryStatus {
        status(of: r, entry: hashes.entryNow(r))
    }

    /// What a view shows, without ever hashing on the main actor (`SummaryHashCache.entryNow`): `status(of:)` from the
    /// cached hash when there is one. Without one (no pass has hashed the recording yet, as just after it arrived or
    /// while automatic work is held), the hash is computed off the main actor and `revision` bumps when it lands;
    /// meanwhile a stored summary shows as it is (not yet known to be stale) and a recording without one shows no
    /// section (nil), since whether it is too short needs the hash.
    public func viewStatus(of r: Recording) -> SummaryStatus? {
        _ = revision
        if let entry = hashes.entry(r.id) { return status(of: r, entry: entry) }
        hashForView(r)
        guard r.storedSummary.isPresent else {
            // No speech or not ready reads as no section either way.
            return nil
        }
        return status(of: r, entry: nil)
    }

    /// Hashes one recording off the main actor for a view (once at a time per recording), then bumps `revision`.
    private func hashForView(_ r: Recording) {
        // A recording waiting to be hashed again is left to that recompute, which pumps (and so bumps) when it ends.
        guard viewHashing[r.id] == nil, !hashes.isDirty(r.id) else { return }
        viewHashing[r.id] = Task { [weak self] in
            guard let self else { return }
            await self.hashes.ensure([r])
            self.viewHashing[r.id] = nil
            self.revision += 1
        }
    }

    /// Tests: waits until every view's hashing has ended.
    func settleViewHashing() async {
        while let task = viewHashing.values.first { await task.value }
    }

    /// `entry` nil: the hash is not known yet, so the summary reads as not stale and the planner is not asked (only a
    /// recording with a stored summary gets here, and its status never reads the planner's decision).
    private func status(of r: Recording, entry: SummaryHashCache.Entry?) -> SummaryStatus {
        _ = revision
        let now = clock.now
        let stored = r.storedSummary
        guard let entry else {
            // A stored summary resolves before the wait, the hold, the planner or eligibility is read, and reads as
            // not stale, so none of them is gathered here.
            let running = current?.job.id == r.id ? (progress[r.id] ?? .preparing) : nil
            return SummaryStatus.resolve(SummaryStatus.Facts(
                ready: r.stage == .ready, noSpeech: r.noSpeech, stored: stored,
                eligibility: r.noSpeech ? .noSpeech : .eligible, stale: false, running: running,
                here: localCapability, available: providers.current.availability().isAvailable))
        }
        let stale = stored.summary.map {
            SummaryPlanner.isStale($0, currentHash: entry.hash, changeSeen: hashes.change(r.id) != nil)
        } ?? false
        let running = current?.job.id == r.id ? (progress[r.id] ?? .preparing) : nil
        let here = localCapability
        let wait: SummaryWait = here == .ready ? .here
            : ((try? store.summaryWait(here: here, syncOn: settings.syncEnabled)) ?? .noDevice)
        let channels = (try? store.readySummarizerChannels(syncOn: settings.syncEnabled)) ?? []
        let decision = SummaryPlanner.decide(facts(r, entry: entry, channels: channels, now: now, gates: true))
        let failure = (retryAt[r.id].map { $0 > now } ?? false) ? lastFailure[r.id] : nil
        return SummaryStatus.resolve(SummaryStatus.Facts(
            ready: r.stage == .ready, noSpeech: r.noSpeech, stored: stored, eligibility: eligibility(r, entry),
            stale: stale, running: running, here: here, available: providers.current.availability().isAvailable,
            wait: wait, decision: decision, hold: hashes.isDirty(r.id) ? .namesChanging : automaticHold(),
            failure: failure, serverDown: serverDown()))
    }

    /// Why the chosen model server cannot run now, when that is what holds summaries here.
    private func serverDown() -> LanguageUnavailableReason? {
        guard providers.chosenKind == .localServer else { return nil }
        switch providers.current.availability().unavailableReason {
        case .serverNotRunning: return .serverNotRunning
        case .modelNotDownloaded: return .modelNotDownloaded
        default: return nil
        }
    }

    /// What holds automatic jobs on this device now, if anything.
    func automaticHold() -> SummaryHold? {
        if platform != .mac, !isInFront() { return .inFrontOnly }
        if let heldNow { return heldNow }
        if isBusy() || chatsResponding > 0 { return .busy }
        if conditions.lowPower { return .lowPower }
        if conditions.thermal >= .serious { return .hot }
        return nil
    }

    func eligibility(_ r: Recording, _ e: SummaryHashCache.Entry) -> SummaryEligibility {
        if r.noSpeech { return .noSpeech }
        return e.words < SummaryEligibility.minimumWords ? .tooShort : .eligible
    }

    /// The planner's facts for a recording. `gates: false` reads settled and backfill as passed (the loop asks them
    /// only for a recording that would otherwise run, since `isSettled` reads state rows).
    func facts(_ r: Recording, entry: SummaryHashCache.Entry, channels: Set<String>, now: Date,
               gates: Bool) -> SummaryPlanner.Facts {
        SummaryPlanner.Facts(
            ready: r.stage == .ready, eligibility: eligibility(r, entry), stored: r.storedSummary,
            currentHash: entry.hash, declinedHere: r.summaryDeclinedHere, here: localCapability,
            providerKind: providers.chosenKind.rawValue, modelID: modelID,
            settled: gates ? (sync?.isSettled(recordingID: r.id) ?? true) : true,
            awaitsBackfill: gates ? (sync?.awaitsBackfill ?? false) : false,
            own: r.captureChannel == nil || r.captureChannel == store.localChannel,
            createdAt: r.createdAt, duration: r.duration,
            otherReadyDeviceOfChannel: r.captureChannel.map(channels.contains) ?? false,
            otherReadyDevice: !channels.isEmpty,
            platform: platform, opened: opened.contains(r.id), inputChange: hashes.change(r.id),
            launchedAt: launchedAt, retryAt: retryAt[r.id], now: now)
    }

    // MARK: Tests

    /// Until no runnable job is left: settles the hashes, starts the loop and waits until it (and any rerun) ended.
    func drain() async {
        await hashes.settle()
        pump()
        while let task = loopTask { await task.value }
    }
}
