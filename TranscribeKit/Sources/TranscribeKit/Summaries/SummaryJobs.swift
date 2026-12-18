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

/// "Summarise again with" a model that was not ready when the job was picked (`SummaryJobs.summariseNow(_:with:)`):
/// the job ended without using any other model, since the user chose this one. The Summary section names the model
/// ("qwen3:14b isn't ready. Pick another model or try again.") only while the summary on screen is the one it was asked
/// over (`over`, nil when there was no ready summary), like `SummaryAskedDecline`.
public struct SummaryPinMiss: Equatable, Sendable {
    /// The row the user chose (Try Again asks for it again).
    public var row: RowRef
    /// The model as the list names it ("qwen3:14b", "Apple's model").
    public var model: String
    public var over: RecordingSummary.Provenance?

    public init(row: RowRef, model: String, over: RecordingSummary.Provenance?) {
        self.row = row; self.model = model; self.over = over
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
    /// Summarise again with a chosen model whose row was not ready when its job was picked (nothing else ran). Cleared
    /// by the next request for the recording and by a summary written here.
    public internal(set) var pinMissed: [UUID: SummaryPinMiss] = [:]
    /// The model the last request by hand for a recording chose ("Summarise again with"), kept after its job ends so
    /// that Try again on its failure or decline asks for that model again (`SummarySectionModel.make`'s `lastPin`).
    /// Replaced by the next request (nil when unpinned), cleared by a summary written here and by an automatic job
    /// starting for the recording (whose failure is then the one shown).
    public internal(set) var lastPinned: [UUID: RowRef] = [:]
    /// What this device can do about summaries now, as V9 devices read it in its `Device` record (`summarizer`, §4 "The
    /// legacy Device fields"): from this device's rows in the list and the switch (`legacyState`).
    public internal(set) var localCapability: SummarizerState = .unsupported
    /// A server app the jobs would open, asked about once per app kind (D23): the Mac shows the question while
    /// Transcribe is in front and not recording. Set only by `nextJob`, never by a status read.
    public internal(set) var serverAppQuestion: ServerKind?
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
    /// Transcribe is the active app (on the Mac, the frontmost one; `AppEnvironment.syncForeground` sets it). The
    /// question about opening a server's app (D23) is asked only then.
    @ObservationIgnored public var appIsActive = true
    @ObservationIgnored public var background: (any BackgroundTaskBridge)?
    /// Publishes this device's rows, its switch and the legacy values in its `Device` record (`refreshCapability`); a
    /// job's report goes through it too (D30). nil: nothing is reported (tests that read no device record).
    @ObservationIgnored public var reporter: ModelReporter?
    /// Opens a model server's app (D23); nil: no row is ever openable.
    @ObservationIgnored public var opener: (any ServerAppOpening)?
    /// The answer kept for a server app kind (D23; the Settings key comes with the wiring): `ask` when unknown.
    @ObservationIgnored public var serverAppAnswer: @MainActor (ServerKind) -> ServerAppAnswer = { _ in .ask }
    /// Reads a shared copy for the recipient's own summary (`SharedWithMeCoordinator.summarySource`); nil without the
    /// recipient coordinator (`makeOwnSummary` then refuses every copy).
    @ObservationIgnored public var sharedSource: (@MainActor (String) -> SharedSummarySource?)?

    // MARK: Tests

    /// The wake task's sleep.
    @ObservationIgnored var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    /// The summariser's wait before its retry after `timeout` or `busy`.
    @ObservationIgnored var retryWait: ChunkedSummariser.Wait = { try await Task.sleep(for: $0) }
    /// Tests only: runs before a result is written, and may throw as a store error would (D14).
    @ObservationIgnored var beforeWrite: (@MainActor () throws -> Void)?

    @ObservationIgnored let store: LibraryStore
    @ObservationIgnored let settings: AppSettings
    /// The model list: which rows run, in which order, and where (`model-providers.md`).
    @ObservationIgnored public let ranking: ModelRanking
    @ObservationIgnored public var providers: LanguageProviders { ranking.providers }
    @ObservationIgnored weak var sync: SyncCoordinator?
    @ObservationIgnored let clock: AppClock
    @ObservationIgnored let conditions: any AlwaysOnConditions
    @ObservationIgnored let platform: DevicePlatform
    @ObservationIgnored let hashes: SummaryHashCache
    @ObservationIgnored let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "summary")

    // MARK: Memory (forgotten at relaunch)

    @ObservationIgnored var launched = false
    @ObservationIgnored var launchedAt = Date.distantPast
    /// The recording whose job has written its first summary and is asking for tags (`suggestTags`, `auto-tags.md`):
    /// its status reads the written summary, not one still being made.
    @ObservationIgnored var tagging: UUID?
    /// The tag whose description the user asked to write again (Manage Tags' Write with AI), while it runs (V13,
    /// `tag-sections.md`). Observed, so the button shows progress.
    public internal(set) var describing: UUID?
    /// The recording whose sections the user asked for (the transcript's Find Sections), while it runs.
    public internal(set) var findingSections: UUID?
    /// The AI pass under way for each recording (`AIPass`, `redo-pass.md`): a Redo from its request until its last
    /// step, and the automatic pass after a first summary while its tags, space and sections are picked. Observed, so
    /// the Summary card and the row show each step.
    public internal(set) var passes: [UUID: AIPass] = [:]
    /// A finished Redo's result, shown on the Summary card with Undo until the user dismisses it (in memory only).
    public internal(set) var redoResults: [UUID: RedoResult] = [:]
    /// The Redo requests waiting for or running their summary job: the recording and the request's stamp
    /// (`askedStamp`), so a later Summarise Again without Redo is not taken for one.
    @ObservationIgnored var redoAsked: [UUID: Int] = [:]
    /// What Undo of the Redo in flight will put back, filled as its steps write.
    @ObservationIgnored var redoUndo: [UUID: RedoUndo] = [:]
    /// The tag titles and space name the Redo in flight set, for its result line.
    @ObservationIgnored var redoSet: [UUID: (tags: [String]?, space: String?)] = [:]
    /// Summarise Again / Summarise / Try Again, oldest first.
    @ObservationIgnored var asked: [UUID] = []
    /// The row a request in `asked` must run on ("Summarise again with"): that row of this device only, never another
    /// (`nextJob`). No entry: the list's order, as before.
    @ObservationIgnored var pinned: [UUID: RowRef] = [:]
    /// Each request by hand's stamp (`summariseNow`): a job removes its request from the line when it ends only while
    /// the stamp it was chosen with is still the recording's, so a request made while it ran stays queued, with its
    /// own model.
    @ObservationIgnored var askedStamp: [UUID: Int] = [:]
    @ObservationIgnored var nextAskedStamp = 0
    /// The recipient's own summaries asked for (`makeOwnSummary`), by copy key, oldest first.
    @ObservationIgnored var askedShared: [String] = []
    /// Transcripts opened this run: first in line, and on the iPhone outside the 30-day window too.
    @ObservationIgnored var opened: Set<UUID> = []
    /// Transient failures in a row per (recording, row) (D13), when that row may be tried again automatically, and
    /// what the view says meanwhile (the newest of a recording's rows).
    @ObservationIgnored var failures: [RowFailureKey: Int] = [:]
    @ObservationIgnored var retryAt: [RowFailureKey: Date] = [:]
    @ObservationIgnored var lastFailure: [RowFailureKey: RowFailure] = [:]
    /// A store error while saving (D14): the job waits, naming no row and leaving the plan where it is.
    @ObservationIgnored var jobBackoff: [UUID: Date] = [:]
    @ObservationIgnored var jobFailures: [UUID: Int] = [:]
    @ObservationIgnored var jobFailure: [UUID: RowFailure] = [:]
    /// The rows of this device that declined a recording's inputs in this run (D15).
    @ObservationIgnored var declinedRows: Set<DeclinedRow> = []
    /// When this device first had each recording ready and settled with its current summary due, this run (D9, D10),
    /// and which due summary that was (`dueEpisode`): a later remake or retry counts from when it was first seen, not
    /// from the recording's first summary.
    @ObservationIgnored var firstSeen: [UUID: Date] = [:]
    @ObservationIgnored var firstSeenEpisode: [UUID: String] = [:]
    /// Rows whose server app is being opened, held until the date (D23), and when each app kind was last opened.
    @ObservationIgnored var opening: [RowRef: Date] = [:]
    @ObservationIgnored var openedApp: [ServerKind: Date] = [:]
    /// Since when each of this device's model-server rows is `preparing` (`SummaryPolicy.lookHold`), kept while it is.
    @ObservationIgnored var preparingSince: [RowRef: Date] = [:]
    /// The server app kinds already asked about in this run (D23: asked once per app kind).
    @ObservationIgnored var askedServerApps: Set<ServerKind> = []
    /// The model id of the top ready row of this device (the legacy `summaryModel`).
    @ObservationIgnored var modelID: String?
    @ObservationIgnored var capabilityKey: String?

    // The loop
    @ObservationIgnored var loopTask: Task<Void, Never>?
    @ObservationIgnored var loopID = 0
    @ObservationIgnored var rerun = false
    @ObservationIgnored var current: Running?
    @ObservationIgnored var jobToken = 0
    @ObservationIgnored var backgroundToken: BackgroundToken?
    /// The (recording, row) pairs this pass already ran automatically (a pass never runs one twice).
    @ObservationIgnored var attempted: Set<RowFailureKey> = []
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
    /// Tests: how many times `followSettings` ran (once at init, then once per change it observes).
    @ObservationIgnored var settingsFollows = 0
    /// Tests: how many jobs ran, and the most that ran at once.
    @ObservationIgnored var jobsRun = 0
    @ObservationIgnored var maxConcurrentJobs = 0
    @ObservationIgnored var runningJobs = 0
    /// Views' hashing of recordings with no cached hash (`viewStatus(of:)`), one task per recording.
    @ObservationIgnored var viewHashing: [UUID: Task<Void, Never>] = [:]

    public init(store: LibraryStore, settings: AppSettings, ranking: ModelRanking, sync: SyncCoordinator?,
                clock: AppClock, conditions: any AlwaysOnConditions, platform: DevicePlatform) {
        self.store = store
        self.settings = settings
        self.ranking = ranking
        self.sync = sync
        self.clock = clock
        self.conditions = conditions
        self.platform = platform
        let providers = ranking.providers
        let hashes = SummaryHashCache(store: store, clock: clock)
        self.hashes = hashes
        hashes.isRemote = { [weak sync] in sync?.isApplyingRemote ?? false }
        hashes.onRecomputed = { [weak self] in self?.pump() }
        hashes.startObserving()
        conditions.setOnChange { [weak self] in
            Task { @MainActor in self?.pump() }
        }
        // The ranking took its own observer first (`ModelRanking.init`), so the list is current here.
        providers.addAvailabilityObserver { [weak self] in
            guard let self else { return }
            self.rowsChanged()
            self.refreshCapability()
            self.pump()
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
    ///
    /// `row` ("Summarise again with", one of this device's rows): the job runs on that row only, with a plan of that
    /// one row, and never falls back to another model, since the user chose it; if the row is not ready when the job
    /// is picked, it ends with `pinMissed` and nothing else runs. nil: this device's ready rows in list order, as
    /// before. A later request for the recording replaces an earlier one's row (or lack of one).
    public func summariseNow(_ id: UUID, with row: RowRef? = nil) {
        if !asked.contains(id) { asked.append(id) }
        pinned[id] = row
        lastPinned[id] = row
        nextAskedStamp += 1
        askedStamp[id] = nextAskedStamp
        askedDeclined[id] = nil
        pinMissed[id] = nil
        clearBackoffs(of: id)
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
        ranking.refresh()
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

    /// The legacy `summarizer` V9 devices read (§4): `ready` with a ready row in the list and the switch on, `off` with
    /// one and the switch off; else what Apple's row says (`appleIntelligenceOff`, `preparing`); else `unsupported`.
    /// `rows` are this device's rows in the list, top first.
    public nonisolated static func legacyState(rows: [(key: ModelKey, status: RowStatus?)], auto: Bool) -> SummarizerState {
        if rows.contains(where: { $0.key.isChoosable && $0.status == .ready }) { return auto ? .ready : .off }
        switch rows.first(where: { $0.key == .apple })?.status {
        case .aiOff?: return .appleIntelligenceOff
        case .preparing?: return .preparing
        default: return .unsupported
        }
    }

    /// This device's rows in the list, top first (removed rows are not in it).
    var ownListedRows: [ListedRow] { ranking.effective.rows.filter(\.isThisDevice) }

    /// Reads what this device can do again and, when its rows, their order, the switch or what it can do changed
    /// (`force`: anyway, as at launch), publishes them through the reporter (`ModelReporter.update`), which works out
    /// the legacy values it writes from the statuses it publishes.
    public func refreshCapability(force: Bool = false) {
        let listed = ownListedRows
        let auto = settings.autoSummaries
        let state = Self.legacyState(rows: listed.map { ($0.ref.key, $0.status) }, auto: auto)
        let model = listed.first { $0.ref.key.isChoosable && $0.status == .ready }?.identity?.model
        let rows = providers.ownRows()
        let order = listed.map(\.ref.key)
        let key = "\(state.rawValue)|\(model ?? "")|\(auto)|" + rows.map { "\($0.key.raw)=\($0.status.rawValue)" }.joined(separator: ",")
            + "|" + order.map(\.raw).joined(separator: ",")
        guard key != capabilityKey || force else { return }
        capabilityKey = key
        modelID = model
        if localCapability != state { log.notice("Summaries here: \(state.rawValue, privacy: .public)") }
        localCapability = state
        revision += 1
        // Before launch only the launch's forced call reports it (the device record is written from launch on).
        if launched || force { reporter?.update(rows: rows, auto: auto, order: order) }
    }

    /// Follows the switch and the list: turning the switch off drops an automatic job; a list change drops the job
    /// only when its row is no longer in the list (a reorder never does, D16). Neither counts as a failure. It observes
    /// only stored values that change with an edit (`ModelRanking.listStamp`, `marksRevision`, `promptStamp`), never
    /// `effective`, which its own `rowsChanged()` rebuilds. New summary instructions pump the loop, so a recording
    /// declined under the old ones gets its one retry without waiting for some other event.
    private func followSettings() {
        settingsFollows += 1
        let snapshot = withObservationTracking {
            (settings.autoSummaries, ranking.listStamp, ranking.marksRevision, ranking.promptStamp)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followSettings() }
        }
        settingsChanged(autoSummaries: snapshot.0)
    }

    private func settingsChanged(autoSummaries: Bool) {
        if let c = current, !autoSummaries, c.job.how == .auto { cancelCurrent(.dropped) }
        rowsChanged()
        refreshCapability()
        pump()
    }

    /// The list or a provider changed: the job's row was removed, or its model is gone → the job is dropped (D16).
    /// Rows of this device that turned ready lose their `unavailable` backoffs (§4 "Clearing backoffs").
    func rowsChanged() {
        ranking.refresh()
        if let c = current, let row = c.row, c.reason == nil {
            if !isListed(row) || providers.provider(for: row.key) == nil {
                log.notice("summary \(c.job.id, privacy: .public): its row left the list; dropped")
                cancelCurrent(.dropped)
            }
        }
        let ready = ranking.ownReady
        for (key, failure) in lastFailure where ready.contains(key.row) && failure.unavailable {
            retryAt[key] = nil
            failures[key] = nil
            lastFailure[key] = nil
        }
        // A model server's row that is being looked at (`preparing`) is waited for, from when it was first seen so.
        let preparing = Set(ownListedRows.filter { row in
            guard case .local = row.ref.key else { return false }
            return row.status == .preparing
        }.map(\.ref))
        let now = clock.now
        preparingSince = preparingSince.filter { preparing.contains($0.key) }
        for ref in preparing where preparingSince[ref] == nil { preparingSince[ref] = now }
    }

    /// The rows automatic jobs wait for, and until when: those whose server's app is being opened (D23), and this
    /// device's model-server rows being looked at (`SummaryPolicy.lookHold`).
    func heldRows(now: Date) -> [RowRef: Date] {
        var out = opening
        for (ref, since) in preparingSince {
            let until = since.addingTimeInterval(SummaryPolicy.lookHold)
            if until > now { out[ref] = max(out[ref] ?? until, until) }
        }
        return out
    }

    /// The row is in the effective list (not removed, its device still counted).
    func isListed(_ row: RowRef) -> Bool { ranking.effective.rows.contains { $0.ref == row } }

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
        let available = ranking.firstReadyOwn() != nil
        guard let entry else {
            // A stored summary resolves before the wait, the hold, the planner or eligibility is read, and reads as
            // not stale, so none of them is gathered here.
            let running = current?.job.id == r.id && tagging != r.id ? (progress[r.id] ?? .preparing) : nil
            return SummaryStatus.resolve(SummaryStatus.Facts(
                ready: r.stage == .ready, noSpeech: r.noSpeech, stored: stored,
                eligibility: r.noSpeech ? .noSpeech : .eligible, stale: false, running: running,
                here: localCapability, available: available))
        }
        let stale = stored.summary.map {
            SummaryPlanner.isStale($0, currentHash: entry.hash, changeSeen: hashes.change(r.id) != nil)
        } ?? false
        let running = current?.job.id == r.id && tagging != r.id ? (progress[r.id] ?? .preparing) : nil
        let context = routeContext(now: now)
        let facts = self.facts(r, entry: entry, context: context, now: now, gates: true).facts
        let decision = SummaryPlanner.decide(facts)
        let wait = DeviceDirectory.summaryWait(route: facts.route, list: context.list, selfID: context.selfID,
                                               syncOn: ranking.syncOn, labels: ranking.labels(),
                                               createdAt: r.createdAt, now: now)
        return SummaryStatus.resolve(SummaryStatus.Facts(
            ready: r.stage == .ready, noSpeech: r.noSpeech, stored: stored, eligibility: eligibility(r, entry),
            stale: stale, running: running, here: localCapability, available: available,
            wait: wait, decision: decision, hold: hashes.isDirty(r.id) ? .namesChanging : automaticHold(),
            failure: failure(of: r.id, now: now), serverDown: serverDown()))
    }

    /// The failure a view shows for a recording while one of its backoffs lasts: the newest of its rows', or the job's
    /// after a store error.
    func failure(of id: UUID, now: Date) -> SummaryFailure? {
        var newest: RowFailure?
        func consider(_ f: RowFailure?, until: Date?) {
            guard let f, let until, until > now else { return }
            if newest.map({ $0.at <= f.at }) ?? true { newest = f }
        }
        for (key, until) in retryAt where key.recordingID == id { consider(lastFailure[key], until: until) }
        consider(jobFailure[id], until: jobBackoff[id])
        return newest?.failure
    }

    /// Why this device's top row cannot run now, when it is a model server's that is not answering (`notRunning`),
    /// lacks the model (`notDownloaded`) or has not loaded it (`notLoaded`, LM Studio); nil otherwise.
    private func serverDown() -> LanguageUnavailableReason? {
        guard let top = ownListedRows.first, case .local = top.ref.key else { return nil }
        switch top.status {
        case .notRunning?: return .serverNotRunning
        case .notDownloaded?: return .modelNotDownloaded
        case .notLoaded?: return .notLoaded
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

    // MARK: Tests

    /// Until no runnable job is left: settles the hashes, starts the loop and waits until it (and any rerun) ended.
    func drain() async {
        await hashes.settle()
        pump()
        while let task = loopTask { await task.value }
    }
}
