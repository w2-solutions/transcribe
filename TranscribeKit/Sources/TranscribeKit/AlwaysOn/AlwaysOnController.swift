import Foundation
import Observation
import os
import TranscribeCore

/// What a save, or Keep going, tells the user (`AlwaysOnCopy` has the words). Open goes to `recordingID`.
public struct AlwaysOnToast: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        /// Save Last N or Save All.
        case saved(SaveChoiceValue)
        /// Choose Span… (Mac): a span the user picked, saved as one recording, or as `parts` recordings when it holds
        /// more than 3 h of audio.
        case savedSpan(parts: Int)
        /// Keep going saved a part (3 h, or before a break of an hour) and carries on.
        case keepGoingPart
        /// Keep going was turned off (or always-on with it) and saved what it kept.
        case keepGoingEnded
        case nothingToSave
        case notEnoughSpace
        /// A write or store error; nothing was kept of the save.
        case failed
        /// Always-on was turned off, but what Keep going kept could not be saved (for want of space, or a write or
        /// store error). That audio alone is kept, and the save is tried again the next time Transcribe opens.
        case keepGoingNotSaved(notEnoughSpace: Bool)
    }

    public let id: UUID
    public var kind: Kind
    /// The saved recording; nil when nothing was saved.
    public var recordingID: UUID?
    public var audioSeconds: TimeInterval
    /// Wall time inside the saved span that always-on was not listening for.
    public var missedSeconds: TimeInterval
    /// When the controller showed it (its clock); nil reads as just now.
    public var createdAt: Date?

    public init(id: UUID = UUID(), kind: Kind, recordingID: UUID? = nil, audioSeconds: TimeInterval = 0,
                missedSeconds: TimeInterval = 0, createdAt: Date? = nil) {
        self.id = id; self.kind = kind; self.recordingID = recordingID
        self.audioSeconds = audioSeconds; self.missedSeconds = missedSeconds; self.createdAt = createdAt
    }

    /// How long a host shows it: a toast with a button stays long enough to reach it; with VoiceOver every toast stays
    /// longer.
    public static func displaySeconds(_ copy: AlwaysOnToastCopy, voiceOver: Bool) -> TimeInterval {
        if voiceOver { return 20 }
        return copy.offersOpen || copy.offersDelete ? 8 : 4
    }

    /// The saved audio in whole minutes (the HUD's "Saved the last N minutes").
    public var minutes: Int { Int((audioSeconds / 60).rounded()) }

    /// The toast's text and buttons.
    public func copy(platform: DevicePlatform) -> AlwaysOnToastCopy {
        switch kind {
        case .saved(let choice):
            AlwaysOnCopy.toastSaved(choice, audioSeconds: audioSeconds, missedSeconds: missedSeconds)
        case .savedSpan(let parts):
            AlwaysOnCopy.toastSavedSpan(audioSeconds: audioSeconds, missedSeconds: missedSeconds, parts: parts)
        case .keepGoingPart: AlwaysOnCopy.toastKeepGoingPart(audioSeconds: audioSeconds)
        case .keepGoingEnded: AlwaysOnCopy.toastKeepGoingEnded(audioSeconds: audioSeconds)
        case .nothingToSave: AlwaysOnCopy.nothingToSave
        case .notEnoughSpace: AlwaysOnCopy.toastNotEnoughSpace(platform: platform)
        case .failed: AlwaysOnCopy.toastSaveFailed
        case .keepGoingNotSaved(let space): AlwaysOnCopy.toastKeepGoingNotSaved(notEnoughSpace: space, platform: platform)
        }
    }
}

/// Always-on listening's owner (design §1, §5–§7): it keeps the facts, resolves the status (`AlwaysOnStatus.resolve`),
/// plans the next step (`AlwaysOnPlan.next`) and runs starts, resumes and stops one at a time on a serial operation
/// chain. It saves spans of the rolling buffer as recordings (`AlwaysOnSaver`), runs Keep going, prunes the buffer and
/// posts the iPhone's notices.
///
/// It is the capture gate's standby, never an owner: it never sets `recorder.isActive`, never suspends processing, and
/// does no model work, so saved spans process while it listens. Audio never crosses the main actor: the capture writes
/// the files, and only events reach this object.
@MainActor @Observable
public final class AlwaysOnController: CaptureStandby {
    // MARK: Published

    public private(set) var status: AlwaysOnStatus = .off
    /// Keep going holds the buffer from here; nil while it is off.
    public private(set) var keepGoingFrom: Date?
    /// Audio Keep going holds now.
    public private(set) var keptSeconds: TimeInterval = 0
    /// How far back the rolling buffer reaches (at most the window: an hour, or the Mac's "Keep sound for"), for
    /// "Listening · last 48 min".
    public private(set) var bufferedSeconds: TimeInterval = 0
    /// What the buffer holds, for Settings' "Holding 14 h · 520 MB · oldest yesterday 9:05 am" and the turn-off
    /// question. Empty while the buffer is not this copy's.
    public private(set) var summary = BufferSummary(audioSeconds: 0, bytes: 0, oldest: nil)
    /// The span Choose Span… may pick from (Mac panel): the oldest kept sound to the anchor; nil with nothing kept.
    public private(set) var spanBounds: ClosedRange<Date>?
    /// The save buttons for the buffer as it is now (none: "Nothing to save yet").
    public private(set) var saveChoices: [SaveChoice] = []
    /// The last save's toast; the UI clears it when it goes. Hosts show it only while it is fresh (`isFresh`), so one
    /// set where no host was on screen (a Keep going part in the background, a menu bar save with the Mac's windows
    /// closed) never turns up later, out of context.
    public var lastToast: AlwaysOnToast?
    /// A capture object exists (live, interrupted or stopping): the audio session is always-on's.
    public private(set) var holdsSession = false
    /// A save (or a Keep going part) is being written.
    public private(set) var isSaving = false
    /// iPhone: notifications are refused, so pauses cannot be announced. Set by `enable()`'s request, and read again
    /// at launch and on every return to the front (the user can change it in Settings).
    public private(set) var notificationsDenied = false

    /// What the Mac menu bar item needs.
    public var menuInput: AlwaysOnMenuInput {
        AlwaysOnMenuInput(status: status, keepGoingOn: keepGoingFrom != nil, choices: saveChoiceValues,
                          enabled: settings.alwaysOn, keptSeconds: keptSeconds, bufferedSeconds: bufferedSeconds)
    }

    /// `saveChoices` as plain values (the menu bar and the panel).
    public var saveChoiceValues: [SaveChoiceValue] { saveChoices.map(Self.value) }

    /// The iPhone's notifications (nil on the Mac, in UI tests and until the app sets it).
    @ObservationIgnored public var notifier: (any AlwaysOnNotifying)?
    /// Posts a VoiceOver announcement (set by the app; tests may record it). Every toast is announced as it is shown
    /// while the app is in front, since an overlay that appears is not read by VoiceOver on its own.
    @ObservationIgnored public var announce: (@MainActor (String) -> Void)?

    public let platform: DevicePlatform
    /// False in a Debug real-engine build launched without `-alwaysOnDebug`.
    public let inThisBuild: Bool

    // MARK: Dependencies

    @ObservationIgnored private let engine: any SpeechEngine
    @ObservationIgnored private let store: any LibraryStoring
    @ObservationIgnored private let coordinator: ProcessingCoordinator
    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let clock: AppClock
    @ObservationIgnored private let gate: CaptureGate
    @ObservationIgnored private let background: any BackgroundTaskBridge
    @ObservationIgnored private let conditions: any AlwaysOnConditions
    @ObservationIgnored private let timers: any AlwaysOnTimers
    @ObservationIgnored private let sessionModeOverride: String?
    @ObservationIgnored private let inFront: @MainActor () -> Bool
    @ObservationIgnored private let otherCopyRunningCheck: @MainActor () -> Bool
    @ObservationIgnored private let pausePlayback: @MainActor () -> Void
    @ObservationIgnored private let isPlaying: @MainActor () -> Bool
    /// Mac: the Apple Lossless codec closed segments are compressed with (`SegmentCompressor`), and saves read them
    /// through. Nil on the iPhone and in most tests: segments stay WAV.
    @ObservationIgnored private let codec: (any SegmentCodec)?
    @ObservationIgnored private let compressor: SegmentCompressor?

    // MARK: Facts

    @ObservationIgnored private var capture: AlwaysOnFacts.CaptureFact = .none
    @ObservationIgnored private var lastFailure: AlwaysOnFailureKind?
    @ObservationIgnored private var micSilent = false
    @ObservationIgnored private var needsYou: AlwaysOnStatus.NeedsReason?
    @ObservationIgnored private var asleep = false
    @ObservationIgnored private var userSwitched = false
    @ObservationIgnored private var launched = false
    @ObservationIgnored private var otherCopy = false
    @ObservationIgnored private var micPermission: MicPermission = .undetermined
    @ObservationIgnored private var conditionsGate = AlwaysOnConditionsGate()
    /// The app phase `appPhase` / `launched` last reported; nil reads `inFront()`.
    @ObservationIgnored private var phaseInFront: Bool?

    // MARK: Capture

    private struct Active {
        let id: Int
        let capture: any AlwaysOnCapture
    }

    @ObservationIgnored private var current: Active?
    /// Stops awaited right now (a stale start's capture, or the chain's stop): the session is still always-on's.
    @ObservationIgnored private var stopsInFlight = 0
    /// Starts awaited right now: the engine may be activating the session, so it is already always-on's.
    @ObservationIgnored private var startsInFlight = 0
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var resumeQueued = false
    @ObservationIgnored private var lastDetail: CaptureDetail?
    /// While a capture exists: the earliest time its segments can start. Segments from then on that were never reported
    /// closed may be the open one, so pruning keeps them.
    @ObservationIgnored private var liveSince: Date?
    /// Segments known to be complete: reported closed, returned by a roll or a stop.
    @ObservationIgnored private var closed: Set<String> = []

    // MARK: Chains and timers

    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var opCount = 0
    @ObservationIgnored private var saveTail: Task<Void, Never>?
    @ObservationIgnored private var savesRunning = 0
    @ObservationIgnored private var keepGoingTask: Task<Void, Never>?
    @ObservationIgnored private var keepGoingAgain = false
    /// The compression of closed segments now running (on the save chain, so it never meets a save or Delete All).
    @ObservationIgnored private var compressTask: Task<Void, Never>?
    @ObservationIgnored private var compressAgain = false
    /// The try at saving what Keep going kept after always-on was turned off (`saveHeldAfterOff`).
    @ObservationIgnored private var heldSaveTask: Task<Void, Never>?
    /// The `keepFrom` whose due part last failed with its toast shown. The automatic retries of that part (every segment
    /// close and heartbeat) stay quiet, so a lasting failure is not announced once a minute.
    @ObservationIgnored private var partFailureShownAt: Date?
    /// The audio and failure of the last `keepGoingNotSaved` shown after always-on was turned off. The later tries at
    /// saving that audio (`saveHeldAfterOff`: at each iPhone return to the front) stay quiet while they fail the same
    /// way, so a lasting failure (a full phone) is not announced at every return; a save that succeeds, or a failure
    /// over other audio (`keepFrom` moved) or of the other kind, shows it again.
    @ObservationIgnored private var heldFailureShown: HeldFailure?
    private struct HeldFailure: Equatable {
        var keepFrom: Date?
        var notEnoughSpace: Bool
    }
    @ObservationIgnored private var noticeTail: Task<Void, Never>?
    /// The microphone and notification permission read of the last return to the front.
    @ObservationIgnored private var permissionRefresh: Task<Void, Never>?
    @ObservationIgnored private let pins = AlwaysOnPins()
    @ObservationIgnored private var retryToken: AlwaysOnTimerToken?
    @ObservationIgnored private var retryCount = 0
    /// When the capture last started or resumed. A failure that comes `stableLive` or more after it starts the backoff
    /// again from its first step; a sooner one carries on along it, so a capture that starts and then fails at once
    /// (a stall, a write error) is not restarted every few seconds for ever.
    @ObservationIgnored private var liveAt: Date?
    /// A restart over a silent microphone has not yet run `silenceProbe` without a new `.silent`: the status still
    /// reads the microphone as silent (`statusFacts`), so it never says Listening over a closed lid.
    @ObservationIgnored private var probingSilence = false
    @ObservationIgnored private var silenceProbeToken: AlwaysOnTimerToken?
    /// A microphone request made because the setting is on and the permission undetermined is in flight.
    @ObservationIgnored private var askingForMicrophone = false
    @ObservationIgnored private var backgroundRetryToken: AlwaysOnTimerToken?
    /// iPhone: the one background retry of this episode has been used.
    @ObservationIgnored private var backgroundRetried = false
    @ObservationIgnored private var heartbeatToken: AlwaysOnTimerToken?
    @ObservationIgnored private var wakeToken: AlwaysOnTimerToken?

    /// Tests: awaited at each step of every save.
    @ObservationIgnored var saveCheckpoint: (@MainActor (AlwaysOnSaver.Step) async throws -> Void)?

    static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "alwaysOn")

    /// The heartbeat's period: prune, conditions, unknown files, retries.
    public static let heartbeatInterval: TimeInterval = 60
    /// The wait after a Mac wakes before always-on starts again.
    public static let wakeSettle: TimeInterval = 2
    /// The one background retry on the iPhone comes this long after the first attempt.
    public static let backgroundRetryDelay: TimeInterval = 1
    /// A capture live this long before it fails starts the backoff again from 1 s.
    public static let stableLive: TimeInterval = 30
    /// After a restart over a silent microphone, the status stays paused this long (`SilenceWatch` needs 10 s of
    /// zeros to say `.silent` again), then reads Listening if no `.silent` came.
    public static let silenceProbe: TimeInterval = 15

    public init(engine: any SpeechEngine, store: any LibraryStoring, coordinator: ProcessingCoordinator, paths: AppPaths,
                settings: AppSettings, clock: AppClock, gate: CaptureGate, background: any BackgroundTaskBridge,
                conditions: any AlwaysOnConditions, timers: any AlwaysOnTimers, platform: DevicePlatform,
                inThisBuild: Bool, sessionModeOverride: String? = nil,
                inFront: @escaping @MainActor () -> Bool = { true },
                otherCopyRunning: @escaping @MainActor () -> Bool = { false },
                pausePlayback: @escaping @MainActor () -> Void = {},
                isPlaying: @escaping @MainActor () -> Bool = { false },
                notifier: (any AlwaysOnNotifying)? = nil, codec: (any SegmentCodec)? = nil) {
        self.engine = engine; self.store = store; self.coordinator = coordinator; self.paths = paths
        self.settings = settings; self.clock = clock; self.gate = gate; self.background = background
        self.conditions = conditions; self.timers = timers; self.platform = platform; self.inThisBuild = inThisBuild
        self.sessionModeOverride = sessionModeOverride; self.inFront = inFront
        self.otherCopyRunningCheck = otherCopyRunning; self.pausePlayback = pausePlayback; self.isPlaying = isPlaying
        self.notifier = notifier
        self.codec = codec
        self.compressor = codec.map { SegmentCompressor(directory: paths.alwaysOnDirectory, codec: $0) }
        keepGoingFrom = settings.alwaysOnKeepFrom
        conditionsGate.update(lowPower: conditions.lowPower, thermal: conditions.thermal, freeBytes: nil)
        status = AlwaysOnStatus.resolve(statusFacts)
        gate.standby = self
        conditions.setOnChange { [weak self] in
            Task { @MainActor in self?.conditionsChanged() }
        }
    }

    // MARK: Facts and status

    /// The facts as they are now.
    var facts: AlwaysOnFacts {
        AlwaysOnFacts(enabled: settings.alwaysOn, inThisBuild: inThisBuild, consented: settings.alwaysOnConsentShown,
                      platform: platform, launched: launched, otherCopyRunning: otherCopy, micPermission: micPermission,
                      gateOwner: gate.owner, asleep: asleep, userSwitched: userSwitched,
                      lowPower: conditionsGate.lowPower, hot: conditionsGate.hot, storageLow: conditionsGate.storageLow,
                      inFront: isInFront, capture: capture, lastFailure: lastFailure, micSilent: micSilent,
                      needsYou: needsYou)
    }

    /// The facts the status reads: `facts`, except that during a silence probe the live capture's microphone still
    /// reads as silent. The plan reads `facts`, where the probe is an ordinary live capture.
    private var statusFacts: AlwaysOnFacts {
        var f = facts
        if probingSilence, capture == .live { f.micSilent = true }
        return f
    }

    private var isInFront: Bool { platform == .mac || (phaseInFront ?? inFront()) }

    /// The buffer is this copy's to read, write and prune.
    private var ownsBuffer: Bool { settings.alwaysOn && inThisBuild && !otherCopy }

    /// Always-on was turned off while Keep going's save failed (`disable`): the microphone is off, and the folder holds
    /// only what Keep going kept, until a save of it succeeds (`saveHeldAfterOff`: at launch, when another copy quits,
    /// and on the iPhone at each return to the front). Turning always-on on again carries Keep going on.
    private var holdsAfterOff: Bool {
        !settings.alwaysOn && inThisBuild && !otherCopy && settings.alwaysOnKeepFrom != nil
    }

    /// An iPhone build without always-on (a Debug build installed over one that had it on, which keeps the container):
    /// it never captures or saves, but no other copy can own the buffer it inherited, so it still prunes it by the
    /// retention rules (`pruneInherited`). The Mac leaves the folder alone: a Debug build there shares the container
    /// with /Applications/Transcribe.app.
    private var prunesInheritedBuffer: Bool { platform != .mac && !inThisBuild && settings.alwaysOn && !otherCopy }

    /// Always-on was turned off with Keep Until It Expires (`disable(keepBuffer: true)`, issue #109): the microphone is
    /// off, and the folder keeps what it held, pruned by the window (and the size cap), compressed on the Mac and
    /// savable from Settings → Always-on, until it has all expired or Delete All. Turning always-on on again listens on
    /// over it.
    private var keepsBufferWhileOff: Bool {
        !settings.alwaysOn && inThisBuild && !otherCopy && settings.alwaysOnKeptWhileOff
    }

    /// The buffer is this copy's to read, prune and save from: while the setting is on, or kept after off.
    private var readsBuffer: Bool { ownsBuffer || keepsBufferWhileOff }

    /// How long sound that was not saved is kept: the Mac's "Keep sound for" (`settings.alwaysOnWindow`), and always an
    /// hour on the iPhone.
    public var window: AlwaysOnWindow { platform == .mac ? settings.alwaysOnWindow : .hour }
    private var windowSeconds: TimeInterval { window.seconds }

    /// Always-on is off and keeps sound it held (Keep Until It Expires): Settings shows it with Save… and Delete All.
    public var keepsSoundWhileOff: Bool { keepsBufferWhileOff && summary.audioSeconds > 0 }

    /// Whether the buffer can be saved from: `AlwaysOnStatus.allowsSaving`, and also while off with sound kept.
    public var allowsSaving: Bool { status.allowsSaving || (status == .off && keepsBufferWhileOff) }

    private var directory: URL { paths.alwaysOnDirectory }

    /// Re-resolves the status and posts the notice its change calls for.
    private func refreshStatus(event: AlwaysOnNotice.Event = .statusChanged) {
        let old = status
        let new = AlwaysOnStatus.resolve(statusFacts)
        if new != old {
            status = new
            Self.log.info("status \(Self.describe(old), privacy: .public) → \(Self.describe(new), privacy: .public)")
        }
        let effect = AlwaysOnNotice.plan(old: old, new: new, platform: platform, inFront: isInFront, event: event)
        if effect != .none { queueNotice(effect) }
    }

    /// Looks at the facts again and does what the plan says.
    private func reconcile(_ trigger: AlwaysOnTrigger) {
        let f = facts
        let action = AlwaysOnPlan.next(f, trigger: trigger)
        switch action {
        case .none: break
        case .start: queueStart(trigger)
        case .resume: queueResume(trigger)
        case .stop(let voluntary): queueStop(voluntary: voluntary, facts: f)
        }
        refreshStatus()
    }

    // MARK: The operation chain

    /// Runs `op` after every operation queued before it.
    private func enqueue(_ op: @escaping @MainActor () async -> Void) {
        let previous = tail
        opCount += 1
        tail = Task { @MainActor in
            await previous?.value
            await op()
        }
    }

    private func queueStart(_ trigger: AlwaysOnTrigger) {
        capture = .starting
        attempt += 1
        let id = attempt
        Self.log.info("start \(id, privacy: .public) queued (\(String(describing: trigger), privacy: .public))")
        enqueue { [weak self] in await self?.runStart(id, trigger: trigger) }
    }

    private func queueResume(_ trigger: AlwaysOnTrigger) {
        guard !resumeQueued else { return }
        resumeQueued = true
        enqueue { [weak self] in await self?.runResume(trigger) }
    }

    private func queueStop(voluntary: Bool, facts f: AlwaysOnFacts) {
        if voluntary {
            // The session is never deactivated under a playing player.
            if platform != .mac, isPlaying() { pausePlayback() }
            // In the background a stop for a condition is final until the app is in front: a restart would fail.
            if AlwaysOnPlan.backgroundStopIsFinal(f), AlwaysOnStatus.resolve(f).isConditionPause { needsYou = .condition }
        }
        stopCapture(voluntary: voluntary)
    }

    /// Queues the stop of whatever capture exists (and of a start still queued).
    private func stopCapture(voluntary: Bool = false) {
        capture = .none
        resumeQueued = false
        endSilenceProbe()
        Self.log.info("stop queued (\(voluntary ? "voluntary" : "system", privacy: .public))")
        enqueue { [weak self] in await self?.runStop() }
    }

    private func runStart(_ id: Int, trigger: AlwaysOnTrigger) async {
        guard id == attempt, capture == .starting else { return }
        // Re-resolve: a start that is no longer wanted aborts.
        var f = facts
        f.capture = .none
        guard current == nil, AlwaysOnPlan.next(f, trigger: trigger) == .start else {
            if current == nil {
                capture = .none
                Self.log.info("start \(id, privacy: .public) dropped: no longer wanted")
                giveUpRetryPauseInBackground()
            } else {
                capture = .live
            }
            refreshStatus()
            return
        }
        do {
            try paths.prepareAlwaysOn()
        } catch {
            capture = .none
            startFailed(AlwaysOnFailure.other("folder"), trigger: trigger)
            return
        }
        if liveSince == nil { liveSince = clock.now.addingTimeInterval(-5) }
        let clock = self.clock
        let request = AlwaysOnRequest(directory: directory, now: { clock.now }, sessionModeOverride: sessionModeOverride)
        // The session is always-on's from here: a player that pauses or ends meanwhile must not deactivate it.
        startsInFlight += 1
        updateHoldsSession()
        defer {
            startsInFlight -= 1
            updateHoldsSession()
        }
        do {
            let started = try await engine.startAlwaysOn(request)
            guard id == attempt, capture == .starting, current == nil else {
                // A result for an older attempt, or a start no longer wanted: stop it at once.
                Self.log.info("start \(id, privacy: .public) is stale; stopping it")
                await stopObject(started)
                endLiveIfIdle()
                return
            }
            current = Active(id: id, capture: started)
            updateHoldsSession()
            consume(started, id: id)
            capture = .live
            didStart()
            Self.log.info("start \(id, privacy: .public) listening")
        } catch {
            guard id == attempt, capture == .starting else {
                endLiveIfIdle()
                return
            }
            capture = .none
            endLiveIfIdle()
            startFailed(error, trigger: trigger)
        }
        refreshStatus()
    }

    private func runResume(_ trigger: AlwaysOnTrigger) async {
        resumeQueued = false
        guard let active = current, capture == .interrupted,
              AlwaysOnPlan.next(facts, trigger: trigger) == .resume else { return }
        do {
            try await active.capture.resume()
            guard current?.id == active.id, capture == .interrupted else { return }
            capture = .live
            didStart()
            Self.log.info("resumed \(active.id, privacy: .public)")
        } catch {
            guard current?.id == active.id, capture == .interrupted else { return }
            resumeFailed(error)
        }
        refreshStatus()
    }

    private func runStop() async {
        guard let active = current else {
            endLiveIfIdle()
            return
        }
        current = nil
        await stopObject(active.capture)
        endLiveIfIdle()
        prune()
    }

    /// Stops a capture object, keeping `holdsSession` true until it has torn down.
    private func stopObject(_ object: any AlwaysOnCapture) async {
        stopsInFlight += 1
        updateHoldsSession()
        // iPhone: the stop deactivates the shared session, so pause in-app playback first, whatever the cause (a
        // stall, a lost input, a failure or a media-services reset as well as a voluntary stop). Otherwise the player
        // sees its audio end and rewinds to 0:00.
        if platform != .mac, isPlaying() { pausePlayback() }
        if let segment = await object.stop() { closed.insert(segment.name) }
        stopsInFlight -= 1
        updateHoldsSession()
    }

    private func updateHoldsSession() {
        let holds = current != nil || stopsInFlight > 0 || startsInFlight > 0
        if holds != holdsSession { holdsSession = holds }
    }

    private func endLiveIfIdle() {
        if current == nil, stopsInFlight == 0 { liveSince = nil }
    }

    /// A start or resume succeeded. The backoff's count is kept (`scheduleRetry` starts it again after a capture that
    /// stayed live), and a start over a silent microphone begins a silence probe.
    private func didStart() {
        lastFailure = nil
        needsYou = nil
        if micSilent {
            micSilent = false
            beginSilenceProbe()
        }
        liveAt = clock.now
        retryToken?.cancel(); retryToken = nil
        backgroundRetryToken?.cancel(); backgroundRetryToken = nil
        backgroundRetried = false
        if settings.alwaysOnOffNoticeSent { settings.alwaysOnOffNoticeSent = false }
        queueNotice(.clear)
    }

    // MARK: Failures and retries

    private func startFailed(_ error: any Error, trigger: AlwaysOnTrigger) {
        let failure = Self.failure(error)
        let kind = Self.kind(failure)
        Self.log.notice("start failed: \(Self.describe(failure), privacy: .public)")
        if kind == .lowStorage {
            conditionsGate.update(lowPower: conditions.lowPower, thermal: conditions.thermal, freeBytes: 0)
            refreshStatus()
            return
        }
        lastFailure = kind
        if Self.unavailable.contains(kind) {
            refreshStatus()
            return
        }
        if platform != .mac, !isInFront {
            if kind != .needsForeground, AlwaysOnPlan.mayStartInBackground(trigger), !backgroundRetried {
                retryInBackground(trigger)
            } else {
                giveUpInBackground(trigger == .interruptionEnded ? .call : .stopped)
            }
        } else {
            scheduleRetry()
        }
        refreshStatus()
    }

    private func resumeFailed(_ error: any Error) {
        let failure = Self.failure(error)
        let kind = Self.kind(failure)
        Self.log.notice("resume failed: \(Self.describe(failure), privacy: .public)")
        if platform != .mac, !isInFront {
            if kind != .needsForeground, !backgroundRetried {
                lastFailure = kind
                retryInBackground(.interruptionEnded)
            } else {
                giveUpInBackground(.call)
                stopCapture()
            }
        } else {
            lastFailure = kind
            if !Self.unavailable.contains(kind) { scheduleRetry() }
        }
        reconcile(.factChange)
    }

    /// The iPhone's one retry in the background, 1 s later, with the trigger of the first attempt (a retry timer
    /// never starts in the background).
    private func retryInBackground(_ trigger: AlwaysOnTrigger) {
        backgroundRetried = true
        backgroundRetryToken?.cancel()
        backgroundRetryToken = timers.after(Self.backgroundRetryDelay) { [weak self] in
            self?.backgroundRetryToken = nil
            self?.reconcile(trigger)
        }
    }

    /// iPhone: always-on cannot come back from the background; the user opens the app.
    private func giveUpInBackground(_ reason: AlwaysOnStatus.NeedsReason) {
        backgroundRetried = false
        lastFailure = nil
        needsYou = reason
        Self.log.notice("needs the app in front (\(String(describing: reason), privacy: .public))")
    }

    /// iPhone, out of the front with no capture: a retry pause (a start refused for a call, or any other failed start)
    /// can never retry there (no timer starts in the background, and no interruption can end), so it waits for the
    /// user, with its notice, as a failure in the background does.
    private func giveUpRetryPauseInBackground() {
        guard platform != .mac, !isInFront, settings.alwaysOn, capture == .none else { return }
        switch AlwaysOnStatus.resolve(facts) {
        case .paused(.call), .paused(.retrying):
            retryToken?.cancel(); retryToken = nil
            giveUpInBackground(lastFailure == .callInProgress ? .call : .stopped)
        default:
            break
        }
    }

    // MARK: Silence probe

    private func beginSilenceProbe() {
        probingSilence = true
        silenceProbeToken?.cancel()
        silenceProbeToken = timers.after(Self.silenceProbe) { [weak self] in
            guard let self else { return }
            self.silenceProbeToken = nil
            guard self.probingSilence else { return }
            self.probingSilence = false
            Self.log.info("the built-in microphone is no longer silent")
            self.refreshStatus()
        }
    }

    private func endSilenceProbe() {
        probingSilence = false
        silenceProbeToken?.cancel(); silenceProbeToken = nil
    }

    /// The next retry on the backoff (1, 2, 5, 10, 30, then every 60 s). After a capture that stayed live for
    /// `stableLive` it starts again from 1 s.
    private func scheduleRetry() {
        retryToken?.cancel()
        if let liveAt, clock.now.timeIntervalSince(liveAt) >= Self.stableLive { retryCount = 0 }
        liveAt = nil
        let delay = AlwaysOnRetry.delay(retryCount)
        retryCount += 1
        retryToken = timers.after(delay) { [weak self] in
            self?.retryToken = nil
            self?.reconcile(.retryTimer)
        }
    }

    /// A capture failed by itself (input lost, stalled, failed): stop it, and restart on the backoff; on the iPhone in
    /// the background, wait for the user with a notice at once.
    private func captureFailed(_ reason: String) {
        Self.log.notice("capture ended: \(reason, privacy: .public)")
        stopCapture()
        if platform != .mac, !isInFront {
            giveUpInBackground(.stopped)
        } else {
            lastFailure = .other
            scheduleRetry()
        }
        refreshStatus()
    }

    /// The unavailable causes the next heartbeat or front retries (a momentary empty input list, a missing device),
    /// when a start could happen now. Never `cannotMix`: finding it activates sessions that cannot mix, which interrupt
    /// other apps' audio, so it is tried again only when the user turns always-on on again (or at the next launch).
    private func clearRetryableUnavailable() {
        guard platform == .mac || isInFront else { return }
        switch lastFailure {
        case .noBuiltInMic?: lastFailure = nil
        case .micDenied? where micPermission == .granted: lastFailure = nil
        default: break
        }
    }

    // MARK: Events

    private func consume(_ capture: any AlwaysOnCapture, id: Int) {
        let events = capture.events
        Task { @MainActor [weak self] in
            for await event in events {
                guard let self else { return }
                self.handle(event, from: id)
            }
        }
    }

    func handle(_ event: AlwaysOnEvent, from id: Int) {
        if case .segmentClosed(let segment) = event {
            // From any capture, even one being stopped: the file is complete.
            closed.insert(segment.name)
            prune()
            compressClosedSegments()
            checkKeepGoing()
            return
        }
        guard current?.id == id else { return }
        switch event {
        case .started(let detail):
            if let detail {
                lastDetail = detail
                Self.log.info("capture \(id, privacy: .public) started, session mode \(detail.sessionMode ?? "-", privacy: .public)")
            }
        case .segmentClosed:
            break
        case .interrupted:
            guard capture == .live else { return }
            capture = .interrupted
            interrupted()
        case .interruptionEnded:
            backgroundRetried = false
            reconcile(.interruptionEnded)
        case .inputLost:
            captureFailed("inputLost")
        case .stalled:
            captureFailed("stalled")
        case .ended(.failed(let reason)):
            captureFailed("failed \(reason)")
        case .silent:
            Self.log.notice("the built-in microphone is silent")
            micSilent = true
            stopCapture()
            refreshStatus()
        case .ended(.lowStorage):
            conditionsGate.update(lowPower: conditions.lowPower, thermal: conditions.thermal, freeBytes: 0)
            reconcile(.factChange)
        case .ended(.mediaServicesReset):
            stopCapture()
            reconcile(.mediaServicesReset)
        }
    }

    /// An interruption: the notice (in the background, 10 s ahead), covered by a short background task on the iPhone.
    private func interrupted() {
        let old = status
        let new = AlwaysOnStatus.resolve(statusFacts)
        status = new
        Self.log.info("interrupted")
        let effect = AlwaysOnNotice.plan(old: old, new: new, platform: platform, inFront: isInFront, event: .interrupted)
        guard platform != .mac, !isInFront else {
            if effect != .none { queueNotice(effect) }
            return
        }
        scheduleInterruptionNotice(effect)
    }

    /// iPhone, out of the front with the capture interrupted: the notice `effect` (the call notice 10 s ahead), covered
    /// by a short background task, since the app may be suspended before the interruption ends (or iOS never says so).
    private func scheduleInterruptionNotice(_ effect: AlwaysOnNotice.Effect) {
        guard effect != .none else { return }
        // The short task is begun before the notice is added, so it covers the add.
        let background = self.background
        let shortTask = Task { @MainActor in await background.beginShortTask(name: "Always-on", onExpire: {}) }
        let notice = queueNotice(effect) { _ = await shortTask.value }
        Task { @MainActor in
            let token = await shortTask.value
            await notice.value
            if let token { await background.end(token, success: true) }
        }
    }

    /// Applies a notice effect after every earlier one (and after `before`), so a clear never overtakes a schedule.
    @discardableResult private func queueNotice(_ effect: AlwaysOnNotice.Effect,
                                                before: (@MainActor () async -> Void)? = nil) -> Task<Void, Never> {
        let previous = noticeTail
        let task = Task { @MainActor [weak self] in
            await previous?.value
            await before?()
            guard let self, let notifier = self.notifier else { return }
            switch effect {
            case .none: break
            case .clear: notifier.clear()
            case .schedule(let kind, let after):
                Self.log.info("notice \(kind.rawValue, privacy: .public) in \(Int(after), privacy: .public) s")
                await notifier.schedule(kind, after: after)
            }
        }
        noticeTail = task
        return task
    }

    // MARK: Turning it on and off

    /// The consent sheet's Turn On (or the switch after consent): the setting on, the folder ready, the microphone asked
    /// for if undetermined, notifications on the iPhone, then listening.
    public func enable() async {
        settings.alwaysOn = true
        settings.alwaysOnConsentShown = true
        // Sound kept since the last Off is the buffer's again: listening carries on over it.
        if settings.alwaysOnKeptWhileOff { settings.alwaysOnKeptWhileOff = false }
        if inThisBuild, !otherCopy { try? paths.prepareAlwaysOn() }
        var permission = await engine.microphonePermission()
        if permission == .undetermined {
            permission = await engine.requestMicrophonePermission() ? .granted : .denied
        }
        micPermission = permission
        if platform != .mac, let notifier {
            notificationsDenied = !(await notifier.requestPermission())
        }
        lastFailure = nil
        needsYou = nil
        micSilent = false
        endSilenceProbe()
        retryCount = 0
        liveAt = nil
        Self.log.info("enabled")
        if launched, inThisBuild { startHeartbeat() }
        reconcile(isInFront ? .front : .factChange)
        refreshNumbers()
    }

    /// Whether turning always-on off should ask first, and the sound the question names ("Always-on holds 3 h 20 min
    /// of sound that isn't saved."; issue #109): the buffer is this copy's, holds `minSaveAudio` or more, and Keep going
    /// is off (with it on, Off saves what it kept, so nothing would be lost). Reads the buffer again first, so the open
    /// segment counts. Nil: turn off at once (`disable()`).
    public func turnOffQuestionSeconds() -> TimeInterval? {
        guard ownsBuffer, settings.alwaysOnKeepFrom == nil else { return nil }
        refreshBuffer()
        let held = summary.audioSeconds
        return held + 1e-9 >= AlwaysOnBuffer.minSaveAudio ? held : nil
    }

    /// The switch, the panel or the menu: off, always. If Keep going holds audio, that is saved first (its toast is
    /// returned and set as `lastToast`). Then the capture stops. With `keepBuffer` false (Delete Now, and every Off
    /// that asked nothing) the unsaved buffer is deleted at once; with it true (Keep Until It Expires) the buffer stays,
    /// pruned by the window, and can still be saved or deleted from Settings → Always-on (`keepsSoundWhileOff`). If Keep
    /// going's save fails, always-on still turns off and the microphone closes, but what Keep going kept is not deleted:
    /// it stays, with `keepFrom`, and its save is tried again the next time Transcribe opens (`holdsAfterOff`); the
    /// returned toast (`keepGoingNotSaved`) says so.
    @discardableResult public func disable(keepBuffer: Bool = false) async -> AlwaysOnToast? {
        var toast: AlwaysOnToast?
        if settings.alwaysOnKeepFrom != nil, ownsBuffer {
            toast = await endKeepGoing(.turningOff)
        }
        // Set before the setting goes off, so no prune or heartbeat in between reads the buffer as unowned.
        if keepBuffer, inThisBuild, !otherCopy { settings.alwaysOnKeptWhileOff = true }
        settings.alwaysOn = false
        Self.log.info("disabled (\(keepBuffer ? "buffer kept" : "buffer deleted", privacy: .public))")
        for token in [retryToken, backgroundRetryToken, heartbeatToken, wakeToken] { token?.cancel() }
        retryToken = nil; backgroundRetryToken = nil; heartbeatToken = nil; wakeToken = nil
        lastFailure = nil
        needsYou = nil
        micSilent = false
        endSilenceProbe()
        retryCount = 0
        liveAt = nil
        backgroundRetried = false
        reconcile(.factChange)
        await microphoneReleased()
        await saveTail?.value
        // Turned on again while the stop ran (the switch stays enabled): the new capture writes into the folder, so
        // nothing is deleted.
        guard !settings.alwaysOn else {
            Self.log.info("turned on again while turning off: the buffer is kept")
            refreshStatus()
            return toast
        }
        if keepsBufferWhileOff {
            // Keep Until It Expires: everything stays, Keep going's unsaved audio included, and is pruned from now on.
            prune()
            compressClosedSegments()
            if launched { startHeartbeat() }
        } else {
            if inThisBuild, !otherCopy {
                // Keep going's save failed: what it kept stays for the next try, and nothing else.
                if settings.alwaysOnKeepFrom != nil { keepOnlyHeld() } else { paths.removeAlwaysOn() }
            }
            closed = []
            refreshNumbers(segments: [])
        }
        queueNotice(.clear)
        refreshStatus()
        return toast
    }

    /// Delete All (Settings → Always-on, after its confirmation): deletes every segment of the buffer now, save the one
    /// the live capture is writing (rolled first, so it holds under a second) and any a save is reading. Not while Keep
    /// going is on: turning it off saves what it kept. While off, nothing is left to keep afterwards, so the folder goes.
    public func deleteAll() async {
        await serialSave { [weak self] () -> Void in
            guard let self, self.readsBuffer, self.settings.alwaysOnKeepFrom == nil else { return }
            await self.rollLive()
            let segments = BufferIndex.scan(self.directory).segments
            let protected = self.pins.names.union(self.unconfirmed(segments).map(\.name))
            let doomed = segments.map(\.name).filter { !protected.contains($0) }
            BufferIndex.delete(names: doomed, in: self.directory)
            self.closed.subtract(doomed)
            Self.log.info("delete all: \(doomed.count, privacy: .public) segments")
            if self.keepsBufferWhileOff {
                self.settings.alwaysOnKeptWhileOff = false
                self.paths.removeAlwaysOn()
                self.closed = []
                self.refreshNumbers(segments: [])
            } else {
                self.prune()
            }
        }
        refreshStatus()
    }

    /// "Keep sound for" (Mac; the iPhone keeps an hour): the window from now on. A shorter one deletes what is older at
    /// once. The UI shows the window consent sheet before raising it.
    public func setWindow(_ new: AlwaysOnWindow) {
        guard platform == .mac, new != settings.alwaysOnWindow else { return }
        settings.alwaysOnWindow = new
        Self.log.info("window \(new.rawValue, privacy: .public)")
        if readsBuffer { prune() } else { refreshNumbers() }
    }

    /// Always-on is off with Keep going's audio unsaved (`holdsAfterOff`): every file but the segments Keep going holds
    /// is deleted (and none a save in progress has pinned).
    private func keepOnlyHeld() {
        guard let keepFrom = settings.alwaysOnKeepFrom else { return }
        let index = BufferIndex.scan(directory)
        for url in index.unknown { try? FileManager.default.removeItem(at: url) }
        let pinned = pins.names
        let doomed = index.segments.filter { s in
            !pinned.contains(s.name) && (s.frames <= 0 || s.end <= keepFrom)
        }.map(\.name)
        BufferIndex.delete(names: doomed, in: directory)
    }

    /// Always-on is off with Keep going's audio unsaved (`holdsAfterOff`): saves it now, then deletes the folder. On
    /// failure it stays for the next try, and the toast says so again.
    private func saveHeldAfterOff() {
        guard holdsAfterOff, heldSaveTask == nil else { return }
        Self.log.info("always-on is off with Keep going's audio unsaved: saving it")
        heldSaveTask = Task { @MainActor [weak self] in
            _ = await self?.endKeepGoing(.afterOff)
            self?.heldSaveTask = nil
        }
    }

    // MARK: App lifecycle

    /// Launch, before anything can capture: with the setting off the buffer and Keep going are deleted; while another
    /// copy runs, or in a Mac build without always-on, nothing is touched (the buffer is that copy's, or the build's that
    /// has it: a Debug build shares the container and the defaults with `/Applications/Transcribe.app`); an iPhone build
    /// without always-on only repairs and prunes what it inherited (`prunesInheritedBuffer`); otherwise
    /// leftover segments are repaired, unknown old files deleted, the buffer pruned, and Keep going's due parts saved.
    public func prepareOnLaunch(otherCopyRunning: Bool) {
        otherCopy = otherCopyRunning
        if otherCopy {
            Self.log.info("another copy runs: the buffer is left alone")
            refreshStatus()
            return
        }
        guard inThisBuild else {
            if prunesInheritedBuffer {
                Self.log.info("always-on is not in this build: the buffer is only pruned")
                pruneInherited(repair: true)
            } else {
                Self.log.info("always-on is not in this build: the buffer is left alone")
            }
            refreshNumbers(segments: [])
            refreshStatus()
            return
        }
        guard settings.alwaysOn else {
            if keepsBufferWhileOff {
                // Kept at Off (Keep Until It Expires): repaired, compressed and pruned by the window like a live
                // buffer, and Keep going's unsaved audio, if any, saved.
                Self.log.info("always-on is off and keeps what it held until it expires")
                prepareBuffer()
                saveHeldAfterOff()
            } else if holdsAfterOff {
                BufferIndex.repairAll(directory)
                keepOnlyHeld()
                saveHeldAfterOff()
                refreshNumbers(segments: [])
            } else {
                paths.removeAlwaysOn()
                setKeepFrom(nil)
                refreshNumbers(segments: [])
            }
            refreshStatus()
            return
        }
        prepareBuffer()
        refreshStatus()
    }

    /// Repair, unknown files, prune, Keep going: what launch (or the other copy quitting) does to the folder.
    private func prepareBuffer() {
        try? paths.prepareAlwaysOn()
        let repaired = BufferIndex.repairAll(directory)
        let unknown = BufferIndex.deleteUnknown(directory, now: clock.now)
        if !repaired.isEmpty || !unknown.isEmpty {
            Self.log.info("launch repair deleted \(repaired.count, privacy: .public) segments, \(unknown.count, privacy: .public) unknown files")
        }
        prune()
        compressClosedSegments()
        checkKeepGoing()
    }

    /// The launch has finished. On the iPhone in the background nothing starts (a background launch never arms), and
    /// an always-on that should be listening posts "Always-on is off" once per off episode. Everywhere else it arms.
    public func launched(inBackground: Bool) async {
        launched = true
        if platform != .mac { phaseInFront = !inBackground }
        micPermission = await engine.microphonePermission()
        if !inBackground { await askForMicrophoneIfNeeded() }
        await refreshNotificationPermission()
        refreshConditions()
        if settings.alwaysOn, inThisBuild || prunesInheritedBuffer { startHeartbeat() }
        if keepsBufferWhileOff { startHeartbeat() }
        if platform != .mac, inBackground, settings.alwaysOn, settings.alwaysOnConsentShown, inThisBuild, !otherCopy {
            needsYou = .relaunched
            let old = status
            let new = AlwaysOnStatus.resolve(statusFacts)
            status = new
            let effect = AlwaysOnNotice.plan(old: old, new: new, platform: platform, inFront: false,
                                             event: .backgroundLaunch(offNoticeSent: settings.alwaysOnOffNoticeSent))
            if case .schedule = effect { settings.alwaysOnOffNoticeSent = true }
            if effect != .none { queueNotice(effect) }
        }
        clearRetryableUnavailable()
        reconcile(.launch)
        refreshNumbers()
    }

    /// The app came to the front or left it.
    public func appPhase(_ phase: AppPhase) {
        switch phase {
        case .active:
            phaseInFront = true
            needsYou = nil
            backgroundRetried = false
            backgroundRetryToken?.cancel(); backgroundRetryToken = nil
            queueNotice(.clear)
            guard launched else { refreshStatus(); return }
            if readsBuffer {
                prune()
            } else if prunesInheritedBuffer {
                pruneInherited(repair: false)
            }
            // The Mac counts as in front at every activation: there the save is tried again at launch only.
            if platform != .mac, !ownsBuffer, !prunesInheritedBuffer { saveHeldAfterOff() }
            clearRetryableUnavailable()
            // A microphone that must be asked for first is asked by `refreshMicPermission`, which then reconciles: a
            // start now would fail as denied.
            if !shouldAskForMicrophone { reconcile(.front) } else { refreshStatus() }
            // Kept (chained after the one before) so `settled()` can wait for it.
            let previous = permissionRefresh
            permissionRefresh = Task { @MainActor [weak self] in
                await previous?.value
                await self?.refreshMicPermission()
                await self?.refreshNotificationPermission()
            }
        case .background:
            phaseInFront = false
            // An interruption that began in front (a call answered from its banner or full screen while the app was
            // only inactive) had its notice cleared there: it gets the call notice now, as one in the background does.
            if platform != .mac, capture == .interrupted, settings.alwaysOn {
                scheduleInterruptionNotice(AlwaysOnNotice.plan(old: status, new: status, platform: platform,
                                                               inFront: false, event: .interrupted))
            }
            giveUpRetryPauseInBackground()
            refreshStatus()
        case .inactive:
            break
        }
    }

    // MARK: Mac

    /// The Mac goes to sleep: stop, closing the segment.
    public func systemWillSleep() {
        wakeToken?.cancel(); wakeToken = nil
        asleep = true
        reconcile(.factChange)
    }

    /// The Mac woke: always-on starts again 2 s later.
    public func systemDidWake() {
        wakeToken?.cancel()
        wakeToken = timers.after(Self.wakeSettle) { [weak self] in
            guard let self else { return }
            self.wakeToken = nil
            self.asleep = false
            if self.ownsBuffer { self.prune() }
            self.reconcile(.retryTimer)
        }
    }

    /// Fast user switching: another user's session in front pauses always-on.
    public func sessionActive(_ active: Bool) {
        userSwitched = !active
        reconcile(active ? .retryTimer : .factChange)
    }

    /// Another copy of Transcribe quit: if none is left, this copy repairs, prunes and arms.
    public func otherCopyMayHaveQuit() {
        guard otherCopy else { return }
        otherCopy = otherCopyRunningCheck()
        guard !otherCopy else { return }
        Self.log.info("the other copy quit")
        // The setting is shared: the other copy may have turned it off (deleting the buffer) or on since this copy
        // read it at launch.
        settings.reloadAlwaysOn()
        if ownsBuffer {
            prepareBuffer()
        } else if keepsBufferWhileOff {
            prepareBuffer()
            saveHeldAfterOff()
            refreshStatus()
        } else {
            if holdsAfterOff {
                keepOnlyHeld()
                saveHeldAfterOff()
            }
            refreshStatus()
        }
        if settings.alwaysOn, inThisBuild { startHeartbeat() }
        if keepsBufferWhileOff { startHeartbeat() }
        reconcile(.launch)
    }

    /// The displays changed (a lid opened): a silent microphone is tried again.
    public func screenChanged() {
        guard micSilent else { return }
        reconcile(.retryTimer)
    }

    // MARK: Heartbeat and conditions

    /// Every 60 s while the setting is on: prune, conditions, unknown files, retries, Keep going, compression. While
    /// off with sound kept (`keepsBufferWhileOff`): prune and compression only, until nothing is left.
    public func heartbeat() {
        if launched, prunesInheritedBuffer { pruneInherited(repair: false) }
        if launched, keepsBufferWhileOff {
            BufferIndex.deleteUnknown(directory, now: clock.now)
            prune()
            compressClosedSegments()
            return
        }
        guard settings.alwaysOn, inThisBuild, launched else { return }
        refreshConditions()
        if ownsBuffer {
            BufferIndex.deleteUnknown(directory, now: clock.now)
            prune()
            compressClosedSegments()
        }
        clearRetryableUnavailable()
        reconcile(.heartbeat)
        checkKeepGoing()
    }

    private func startHeartbeat() {
        guard heartbeatToken == nil else { return }
        heartbeatToken = timers.after(Self.heartbeatInterval) { [weak self] in
            guard let self else { return }
            self.heartbeatToken = nil
            self.heartbeat()
            let on = self.settings.alwaysOn && (self.inThisBuild || self.prunesInheritedBuffer)
            if on || self.keepsBufferWhileOff { self.startHeartbeat() }
        }
    }

    /// Low Power Mode or the thermal state changed (or a test says the conditions did).
    public func conditionsChanged() {
        refreshConditions()
        reconcile(.factChange)
    }

    private func refreshConditions() {
        conditionsGate.update(lowPower: conditions.lowPower, thermal: conditions.thermal,
                              freeBytes: conditions.freeBytes(at: paths.root))
    }

    /// iPhone: whether notifications are refused now (nil from the notifier leaves the last answer).
    private func refreshNotificationPermission() async {
        guard platform != .mac, let notifier, let denied = await notifier.permissionDenied() else { return }
        notificationsDenied = denied
    }

    private func refreshMicPermission() async {
        let permission = await engine.microphonePermission()
        var changed = permission != micPermission
        if changed {
            micPermission = permission
            if permission == .granted, lastFailure == .micDenied { lastFailure = nil }
        }
        if await askForMicrophoneIfNeeded() { changed = true }
        guard changed else { return }
        reconcile(isInFront ? .front : .factChange)
    }

    /// In front, with the setting on and its consent given, an undetermined microphone permission (a restore to a new
    /// device, a privacy reset) is asked for, as Turn On does: without it the start fails as `micDenied`, and an app
    /// that never asked has no switch in Settings to allow. Returns true when it asked.
    @discardableResult private func askForMicrophoneIfNeeded() async -> Bool {
        guard shouldAskForMicrophone, !askingForMicrophone else { return false }
        askingForMicrophone = true
        defer { askingForMicrophone = false }
        Self.log.info("asking for the microphone: the setting is on and the permission undetermined")
        let granted = await engine.requestMicrophonePermission()
        micPermission = granted ? .granted : .denied
        if granted, lastFailure == .micDenied { lastFailure = nil }
        return true
    }

    private var shouldAskForMicrophone: Bool {
        micPermission == .undetermined && isInFront && settings.alwaysOn && settings.alwaysOnConsentShown
            && inThisBuild && !otherCopy
    }

    // MARK: Standby

    public func ownerClaimed(_ who: CaptureGate.Owner) {
        reconcile(.factChange)
    }

    /// Returns once every queued start, resume and stop has run, looping while new ones appear.
    public func microphoneReleased() async {
        while let task = tail {
            let count = opCount
            await task.value
            if count == opCount { break }
        }
    }

    public func ownerReleased() {
        reconcile(.gateFreed)
    }

    // MARK: Saving

    /// Saves the last N minutes, everything kept, or a chosen span (the Mac's Choose Span…) as a recording; a span or
    /// an All over 3 h of audio as several, as Keep going's parts are (`AlwaysOnSaver`). Allowed while a recording or a
    /// dictation runs, and while always-on is off with its sound kept: it reads the files only. Sets `lastToast`.
    @discardableResult public func save(_ choice: SaveChoice) async -> AlwaysOnToast {
        let value = Self.value(choice)
        return await serialSave { [weak self] () -> AlwaysOnToast in
            guard let self else { return AlwaysOnToast(kind: .nothingToSave) }
            guard self.readsBuffer else { return self.show(AlwaysOnToast(kind: .nothingToSave)) }
            self.beginSave(); defer { self.endSave() }
            await self.rollLive()
            let segments = BufferIndex.scan(self.directory).segments
            let window = SaveChoices.window(for: choice, anchor: SpanPlanner.anchor(segments, now: self.clock.now),
                                            window: self.windowSeconds)
            let toast: AlwaysOnToast
            do {
                let saved = try await self.saveParts(from: window.from, to: window.to)
                guard let first = saved.first else { throw AlwaysOnSaveError.nothingToSave }
                let audio = saved.reduce(0) { $0 + $1.plan.audioSeconds }
                let missed = SaveChoices.missedSeconds(Self.combined(saved.map(\.plan)), choice: choice, window: window)
                // A chosen span, or an All saved in parts, is named by its length, not by the buttons' minutes.
                let kind: AlwaysOnToast.Kind = Self.isSpan(choice) || saved.count > 1
                    ? .savedSpan(parts: saved.count) : .saved(value)
                toast = AlwaysOnToast(kind: kind, recordingID: first.id, audioSeconds: audio, missedSeconds: missed)
            } catch {
                toast = Self.failureToast(error)
            }
            self.prune()
            return self.show(toast)
        }
    }

    /// A chosen span (`.span`), or an All over 3 h of audio, saved as consecutive recordings of at most 3 h each
    /// (`SpanPlanner.parts`); anything else as one. Throws as `AlwaysOnSaver.save` does; parts saved before a failure
    /// stay saved.
    private func saveParts(from: Date, to: Date) async throws -> [AlwaysOnSaver.Saved] {
        try await saver.saveParts(from: from, to: to, detail: lastDetail)
    }

    /// The plans of a save's parts as one, for `SaveChoices.missedSeconds`: the first's start, the last's end, all
    /// their audio and gaps (the time between parts is not a gap: each part ends where the next starts).
    static func combined(_ plans: [SpanPlan]) -> SpanPlan {
        guard var plan = plans.first else { preconditionFailure("combined: no plans") }
        for next in plans.dropFirst() {
            plan.pieces += next.pieces
            plan.audioSeconds += next.audioSeconds
            plan.missedSeconds += next.missedSeconds + Swift.max(0, next.wallStart.timeIntervalSince(plan.wallEnd))
            plan.wallEnd = Swift.max(plan.wallEnd, next.wallEnd)
            plan.byteCount += next.byteCount
        }
        return plan
    }

    /// `save(_:)` from a plain choice (the menu bar).
    @discardableResult public func save(_ value: SaveChoiceValue) async -> AlwaysOnToast {
        await save(value.all ? .all(minutes: value.minutes) : .last(minutes: value.minutes))
    }

    /// Keep going on: everything from the oldest buffered sound is held (`keepFrom`). Off: what it held is saved as one
    /// recording (returned, and set as `lastToast`), then it ends; if that save fails, Keep going stays on.
    @discardableResult public func setKeepGoing(_ on: Bool) async -> AlwaysOnToast? {
        if on {
            guard ownsBuffer, settings.alwaysOnKeepFrom == nil else { return nil }
            let segments = prune()
            let from = segments.filter { $0.frames > 0 }.map(\.start).min() ?? clock.now
            setKeepFrom(from)
            refreshNumbers(segments: segments)
            Self.log.info("keep going on")
            return nil
        }
        return await endKeepGoing(.keepGoingOff)
    }

    /// Why Keep going ends: its switch (a failed save leaves it on), always-on turned off (`disable`: a failed save
    /// still turns always-on off), or a later try at saving what it kept after that (`saveHeldAfterOff`).
    private enum KeepGoingEnd { case keepGoingOff, turningOff, afterOff }

    /// Saves what Keep going holds (due 3 h parts first, then the rest) and turns it off. Nil when it held under 3 s.
    /// A failure leaves `keepFrom` and the held segments; while always-on turns off, or is off, its toast is
    /// `keepGoingNotSaved`. After off, a save that succeeds (or finds nothing to save) deletes the folder.
    private func endKeepGoing(_ why: KeepGoingEnd) async -> AlwaysOnToast? {
        await serialSave { [weak self] () -> AlwaysOnToast? in
            guard let self, let from = self.settings.alwaysOnKeepFrom else { return nil }
            if why == .afterOff {
                guard self.holdsAfterOff else { return nil }
            } else {
                guard self.ownsBuffer else {
                    self.setKeepFrom(nil)
                    return nil
                }
            }
            self.beginSave(); defer { self.endSave() }
            await self.rollLive()
            if let failure = await self.saveDueParts(userInitiated: true, announce: false) { return self.keepGoingFailed(failure, why) }
            let keepFrom = self.settings.alwaysOnKeepFrom ?? from
            let segments = BufferIndex.scan(self.directory).segments
            let anchor = SpanPlanner.anchor(segments, now: self.clock.now)
            var toast: AlwaysOnToast?
            do {
                let saved = try await self.saver.save(from: keepFrom, to: anchor, detail: self.lastDetail)
                toast = AlwaysOnToast(kind: .keepGoingEnded, recordingID: saved.id, audioSeconds: saved.plan.audioSeconds,
                                      missedSeconds: saved.plan.missedSeconds)
            } catch AlwaysOnSaveError.nothingToSave {
                toast = nil
            } catch {
                return self.keepGoingFailed(Self.failureToast(error), why)
            }
            self.setKeepFrom(nil)
            self.heldFailureShown = nil
            Self.log.info("keep going off")
            self.prune()
            // After off, nothing else is left to keep (unless always-on was turned on again meanwhile, or the buffer
            // was kept at Off until it expires).
            if why == .afterOff, !self.settings.alwaysOn, self.inThisBuild, !self.otherCopy, !self.keepsBufferWhileOff {
                self.paths.removeAlwaysOn()
                self.closed = []
                self.refreshNumbers(segments: [])
            }
            if let toast { return self.show(toast) }
            return nil
        }
    }

    /// Shows a failed Keep going save: as it is when only Keep going was being turned off; otherwise always-on is off
    /// (or turning off) and keeps what Keep going kept for the next try, which `keepGoingNotSaved` says: always at Off
    /// (the user asked), and after that once until a save succeeds or the failure changes (`heldFailureShown`).
    private func keepGoingFailed(_ toast: AlwaysOnToast, _ why: KeepGoingEnd) -> AlwaysOnToast {
        guard why != .keepGoingOff else { return show(toast) }
        let notEnoughSpace = toast.kind == .notEnoughSpace
        let notSaved = AlwaysOnToast(kind: .keepGoingNotSaved(notEnoughSpace: notEnoughSpace))
        let failure = HeldFailure(keepFrom: settings.alwaysOnKeepFrom, notEnoughSpace: notEnoughSpace)
        Self.log.notice("keep going's audio could not be saved; always-on is off and keeps it for the next try")
        guard why == .turningOff || heldFailureShown != failure else { return notSaved }
        heldFailureShown = failure
        return show(notSaved)
    }

    /// Saves Keep going's due parts after a segment closes (or at launch), one at a time, outside the operation chain.
    private func checkKeepGoing() {
        guard settings.alwaysOnKeepFrom != nil, ownsBuffer else { return }
        if keepGoingTask != nil {
            keepGoingAgain = true
            return
        }
        keepGoingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                self.keepGoingAgain = false
                _ = await self.serialSave { [weak self] () -> AlwaysOnToast? in
                    guard let self else { return nil }
                    self.beginSave(); defer { self.endSave() }
                    return await self.saveDueParts(userInitiated: false)
                }
            } while self.keepGoingAgain
            self.keepGoingTask = nil
        }
    }

    /// Saves every due Keep going part, moving `keepFrom` to each part's end once it is saved (or when it holds under
    /// 3 s). Returns the failure's toast if a save failed (then `keepFrom` stays, and the part is tried again later).
    /// The failure is shown as `lastToast` when the user asked (Keep going off), and once per part otherwise; with
    /// `announce` false the caller shows it.
    private func saveDueParts(userInitiated: Bool, announce: Bool = true) async -> AlwaysOnToast? {
        while ownsBuffer || holdsAfterOff, let keepFrom = settings.alwaysOnKeepFrom {
            let segments = BufferIndex.scan(directory).segments
            let open = unconfirmed(segments).max()?.name
            guard let part = KeepGoingPolicy.dueParts(segments, keepFrom: keepFrom, open: open).first,
                  part.end > keepFrom else { return nil }
            do {
                let saved = try await saver.save(from: part.start, to: part.end, detail: lastDetail)
                setKeepFrom(part.end)
                show(AlwaysOnToast(kind: .keepGoingPart, recordingID: saved.id, audioSeconds: saved.plan.audioSeconds,
                                   missedSeconds: saved.plan.missedSeconds))
                Self.log.info("keep going saved a part of \(Int(saved.plan.audioSeconds.rounded()), privacy: .public) s")
            } catch AlwaysOnSaveError.nothingToSave {
                // Under 3 s (a part ended by a long gap): move on, or it would block every later part.
                setKeepFrom(part.end)
            } catch {
                let failure = Self.failureToast(error)
                guard announce else { return failure }
                guard userInitiated || partFailureShownAt != keepFrom else { return failure }
                partFailureShownAt = keepFrom
                return show(failure)
            }
            prune()
        }
        return nil
    }

    /// Waits for every save and Keep going part queued so far (tests, and before deleting the buffer).
    func savesSettled() async {
        while true {
            let keep = keepGoingTask, held = heldSaveTask, compress = compressTask
            await keep?.value
            await held?.value
            await compress?.value
            await saveTail?.value
            if keepGoingTask == nil, keep == nil, heldSaveTask == nil, held == nil, compressTask == nil, compress == nil {
                return
            }
        }
    }

    /// Waits for every queued operation, save and notice, and the permission read of the last return to the front
    /// (tests).
    func settled() async {
        await permissionRefresh?.value
        await microphoneReleased()
        await savesSettled()
        await noticeTail?.value
    }

    private var saver: AlwaysOnSaver {
        AlwaysOnSaver(store: store, coordinator: coordinator, paths: paths, settings: settings, conditions: conditions,
                      pins: pins, codec: codec, checkpoint: saveCheckpoint)
    }

    /// Runs `work` after every save queued before it.
    private func serialSave<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
        let previous = saveTail
        let task = Task { @MainActor in
            await previous?.value
            return await work()
        }
        saveTail = Task { @MainActor in _ = await task.value }
        return await task.value
    }

    private func beginSave() {
        savesRunning += 1
        if !isSaving { isSaving = true }
    }

    private func endSave() {
        savesRunning -= 1
        if savesRunning == 0, isSaving { isSaving = false }
    }

    @discardableResult private func show(_ toast: AlwaysOnToast) -> AlwaysOnToast {
        var toast = toast
        toast.createdAt = clock.now
        lastToast = toast
        if isInFront { announce?(toast.copy(platform: platform).text) }
        return toast
    }

    /// Whether a host that has not shown `toast` yet may show it: until its display time has passed since it was set.
    /// A host that is already showing it keeps it for its full time.
    public func isFresh(_ toast: AlwaysOnToast, voiceOver: Bool) -> Bool {
        guard let createdAt = toast.createdAt else { return true }
        let age = clock.now.timeIntervalSince(createdAt)
        return age < AlwaysOnToast.displaySeconds(toast.copy(platform: platform), voiceOver: voiceOver)
    }

    /// Closes the open segment so a save can read it.
    private func rollLive() async {
        guard let active = current, capture == .live else { return }
        if let segment = await active.capture.roll() { closed.insert(segment.name) }
    }

    private func setKeepFrom(_ date: Date?) {
        settings.alwaysOnKeepFrom = date
        if keepGoingFrom != date { keepGoingFrom = date }
    }

    // MARK: Compression (Mac)

    /// Mac: compresses every closed WAV segment to Apple Lossless (`SegmentCompressor`), on the save chain so it never
    /// meets a save, a Keep going part or Delete All (a save plans from the names it scans). Never the open segment
    /// (any segment the live capture has not reported closed) or a pinned one. Runs on every segment close, at launch
    /// after repair and on the heartbeat, also while off with sound kept; calls while one runs ask for one more pass.
    private func compressClosedSegments() {
        guard compressor != nil, readsBuffer || holdsAfterOff else { return }
        if compressTask != nil {
            compressAgain = true
            return
        }
        compressTask = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                self.compressAgain = false
                await self.serialSave { [weak self] () -> Void in
                    guard let self, let compressor = self.compressor, self.readsBuffer || self.holdsAfterOff else { return }
                    let segments = BufferIndex.scan(self.directory).segments
                    let protected = self.pins.names.union(self.unconfirmed(segments).map(\.name))
                    let made = await compressor.compressClosed(except: nil, pinned: protected)
                    guard !made.isEmpty else { return }
                    self.closed.formUnion(made)
                    Self.log.info("compressed \(made.count, privacy: .public) segments")
                    self.refreshNumbers()
                }
            } while self.compressAgain
            self.compressTask = nil
        }
    }

    // MARK: Pruning and numbers

    /// Deletes what the retention rules say (by the window), then, with a window over an hour, what the size cap says
    /// (`BufferRetention.capDeletions`: over 10 GB, or under 5 GB free), never a pinned segment, one the live capture
    /// may still be writing or one Keep going holds. While off with sound kept, a buffer left empty is removed, and
    /// the kept state with it. Returns the segments left.
    @discardableResult private func prune() -> [BufferSegment] {
        guard readsBuffer else { return [] }
        var segments = BufferIndex.scan(directory).segments
        let protected = pins.names.union(unconfirmed(segments).map(\.name))
        let keepFrom = settings.alwaysOnKeepFrom
        var doomed = BufferRetention.deletions(segments, now: clock.now, keepFrom: keepFrom, open: nil,
                                               pinned: protected, window: windowSeconds)
        // The cap guards the long windows (up to about 6 GB a week). The hour's buffer (about 115 MB as WAV) stays
        // under the 1 GB storage pause alone, as before: under 5 GB free is common on an iPhone.
        if window != .hour {
            let gone = Set(doomed)
            let left = segments.filter { !gone.contains($0.name) }
            let capped = BufferRetention.capDeletions(left, keepFrom: keepFrom, open: nil, pinned: protected,
                                                      freeBytes: conditions.freeBytes(at: paths.root))
            if !capped.isEmpty {
                Self.log.notice("size cap: \(capped.count, privacy: .public) old segments deleted early")
                doomed += capped
            }
        }
        if !doomed.isEmpty {
            BufferIndex.delete(names: doomed, in: directory)
            let gone = Set(doomed)
            closed.subtract(gone)
            segments.removeAll { gone.contains($0.name) }
        }
        if keepsBufferWhileOff, keepFrom == nil, pins.names.isEmpty, !segments.contains(where: { $0.frames > 0 }) {
            Self.log.info("the sound kept after off has all expired")
            settings.alwaysOnKeptWhileOff = false
            paths.removeAlwaysOn()
            closed = []
            segments = []
        }
        refreshNumbers(segments: segments)
        return segments
    }

    /// The iPhone build without always-on (`prunesInheritedBuffer`): repair (at launch), unknown old files, and the
    /// retention rules with Keep going's hold. Nothing captures here, so no segment is open; the numbers stay empty.
    private func pruneInherited(repair: Bool) {
        guard prunesInheritedBuffer else { return }
        if repair { BufferIndex.repairAll(directory) }
        BufferIndex.deleteUnknown(directory, now: clock.now)
        let segments = BufferIndex.scan(directory).segments
        let doomed = BufferRetention.deletions(segments, now: clock.now, keepFrom: settings.alwaysOnKeepFrom, open: nil,
                                               pinned: pins.names)
        if !doomed.isEmpty { BufferIndex.delete(names: doomed, in: directory) }
    }

    /// Segments the live capture may still be writing: never reported closed, and from its start on, or still empty
    /// (a run opened after the wall clock went back starts before the capture did; its file is empty for a moment).
    /// Launch repair deletes empty leftovers, so an empty segment while a capture exists is its open file.
    private func unconfirmed(_ segments: [BufferSegment]) -> [BufferSegment] {
        guard let since = liveSince else { return [] }
        // A compressed segment is complete by definition: only a closed WAV is ever compressed.
        return segments.filter { !$0.isCompressed && !closed.contains($0.name) && ($0.start >= since || $0.frames == 0) }
    }

    /// Re-reads the buffer for `saveChoices`, `bufferedSeconds` and `keptSeconds`. They follow every segment close
    /// (once a minute) and the heartbeat by themselves; the panel and the Mac menu call this when they open, so the
    /// open segment's sound counts too (in the first minute of an empty buffer there is no closed segment yet).
    /// Nothing happens before launch: until `prepareOnLaunch` has asked, this copy does not know whether another copy
    /// owns the folder (the Mac's relaunch waits up to 10 s for the old copy, which may still be writing, and a menu can
    /// open meanwhile), and a prune then could delete that copy's open, still empty segment.
    public func refreshBuffer() {
        guard launched else { return }
        if readsBuffer { prune() } else { refreshNumbers(segments: []) }
    }

    /// Choose Span… (Mac panel): how much sound `[from, to]` holds now, for the note under its pickers. Reads the
    /// folder's names and sizes only (no audio); 0 where this copy does not read the buffer.
    public func spanAudioSeconds(from: Date, to: Date) -> TimeInterval {
        guard launched, readsBuffer, to > from else { return 0 }
        return SpanPlanner.audioSeconds(BufferIndex.scan(directory).segments, from: from, to: to)
    }

    // MARK: For the switches (Settings, the panel, the Mac menu bar)

    /// Whether this copy may turn the setting on or off. Not in a build without always-on (a Debug build shares its
    /// defaults, and on the Mac its container, with /Applications/Transcribe.app) and not while another copy owns the
    /// buffer: the setting is shared, and the installed app, finding it off at its next launch, would delete its buffer
    /// and Keep going's audio unsaved (`prepareOnLaunch`).
    public var mayChangeSetting: Bool { inThisBuild && status != .unavailable(.otherCopy) }

    /// Why always-on cannot run here: while it is on, the unavailable status's reason; with `whileOff`, a build without
    /// always-on says so even while the setting is off (Settings), since nothing else would tell the user why the
    /// switch is disabled.
    public func unavailableFootnote(whileOff: Bool) -> String? {
        if case .unavailable(let why) = status { return AlwaysOnCopy.unavailableFootnote(why, platform: platform) }
        if whileOff, !inThisBuild { return AlwaysOnCopy.unavailableFootnote(.debugBuild, platform: platform) }
        return nil
    }

    private func refreshNumbers() {
        refreshNumbers(segments: readsBuffer ? BufferIndex.scan(directory).segments : [])
    }

    private func refreshNumbers(segments: [BufferSegment]) {
        let now = clock.now
        let anchor = SpanPlanner.anchor(segments, now: now)
        let window = windowSeconds
        let choices = SaveChoices.resolve(segments, now: now, window: window)
        if choices != saveChoices { saveChoices = choices }
        let windowStart = anchor.addingTimeInterval(-window)
        let oldest = segments.filter { $0.frames > 0 && $0.end > windowStart }.map(\.start).min()
        let buffered = oldest.map { Swift.min(window, Swift.max(0, anchor.timeIntervalSince($0))) } ?? 0
        if buffered != bufferedSeconds { bufferedSeconds = buffered }
        let newSummary = BufferIndex.summary(segments)
        if newSummary != summary { summary = newSummary }
        let bounds = newSummary.oldest.flatMap { $0 < anchor ? $0 ... anchor : nil }
        if bounds != spanBounds { spanBounds = bounds }
        let keepFrom = settings.alwaysOnKeepFrom
        let kept = keepFrom.map { SpanPlanner.audioSeconds(segments, from: $0, to: anchor) } ?? 0
        if kept != keptSeconds { keptSeconds = kept }
        if keepGoingFrom != keepFrom { keepGoingFrom = keepFrom }
    }

    // MARK: Mapping

    /// Unavailable until something about the device changes (the plan never retries them by itself).
    static let unavailable: Set<AlwaysOnFailureKind> = [.micDenied, .noBuiltInMic, .cannotMix]

    static func failure(_ error: any Error) -> AlwaysOnFailure {
        if let failure = error as? AlwaysOnFailure { return failure }
        if let engine = error as? EngineError, engine == .microphoneDenied { return .micDenied }
        return .other(String(describing: type(of: error)))
    }

    static func kind(_ failure: AlwaysOnFailure) -> AlwaysOnFailureKind {
        switch failure {
        case .needsForeground: .needsForeground
        case .callInProgress: .callInProgress
        case .noBuiltInMic: .noBuiltInMic
        case .notBuiltIn: .notBuiltIn
        case .cannotMix: .cannotMix
        case .micDenied: .micDenied
        case .lowStorage: .lowStorage
        case .other: .other
        }
    }

    /// The plain value of a save choice. A chosen span reads as All of its minutes (it is never one of the buttons).
    nonisolated public static func value(_ choice: SaveChoice) -> SaveChoiceValue {
        switch choice {
        case .last(let minutes): .last(minutes)
        case .all(let minutes): .all(minutes)
        case .span: .all(choice.minutes)
        }
    }

    static func isSpan(_ choice: SaveChoice) -> Bool {
        if case .span = choice { true } else { false }
    }

    static func failureToast(_ error: any Error) -> AlwaysOnToast {
        switch error as? AlwaysOnSaveError {
        case .nothingToSave?: AlwaysOnToast(kind: .nothingToSave)
        case .notEnoughSpace?: AlwaysOnToast(kind: .notEnoughSpace)
        case nil: AlwaysOnToast(kind: .failed)
        }
    }

    /// Log-safe names: the case, and for `.other` its short description (no names, no paths).
    static func describe(_ failure: AlwaysOnFailure) -> String {
        switch failure {
        case .other(let what): "other(\(what))"
        default: String(describing: failure)
        }
    }

    static func describe(_ status: AlwaysOnStatus) -> String { String(describing: status) }
}
