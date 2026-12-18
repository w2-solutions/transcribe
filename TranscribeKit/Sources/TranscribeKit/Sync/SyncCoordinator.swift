import Foundation
import Observation
import os
import SwiftData
import TranscribeCore

/// Runs sync for one device (§8.4): local change detection, sending, fetching and merging, account and zone changes,
/// the mass-delete breaker, and the On/Off switch. It talks to the server only through a `SyncTransport`, so all of
/// it runs in `swift test` over `FakeTransport`.
///
/// Every write it makes goes to `Library.store`, and the sync state rows are saved in the same `context.save()` as the
/// data they describe (decision D2).
@MainActor @Observable
public final class SyncCoordinator {
    public private(set) var status: SyncStatus
    /// A fetched record had a different embedding model key, or a record schema (`sv`) this build cannot read.
    public private(set) var otherDeviceNeedsUpdate = false
    /// Saved voices that share a name (`DuplicateVoiceBanner`). Never merged automatically (D13).
    public private(set) var duplicateNames: [String] = []
    /// While paused for a mass delete: how many records the breaker held back.
    public private(set) var heldDeleteCount = 0
    /// The last failed fetch or send, or records the server did not take; cleared by a sync round that goes through.
    public private(set) var lastError: SyncProblem?
    /// Audio sync (§3.5); nil without `AudioSyncDependencies`. A `var` set after phase-one initialisation (a `let`
    /// cannot take `self`); `AudioSync` holds the coordinator weakly, so there is no retain cycle.
    public private(set) var audio: AudioSync?
    /// The owner's side of sharing (`sharing.md`); nil without `ShareDependencies`. Set after phase-one initialisation
    /// like `audio`; it holds the coordinator weakly.
    public private(set) var sharing: ShareOwnerCoordinator?

    @ObservationIgnored let store: LibraryStore
    @ObservationIgnored let transport: any SyncTransport
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let clock: AppClock
    @ObservationIgnored let detector: ChangeDetector
    @ObservationIgnored let applier: RemoteApplier
    /// The local change debounce (§8.4: 1 s).
    @ObservationIgnored public var debounce: Duration = .seconds(1)
    /// Waits before the coordinator's own follow-up sync after a send left work behind (a merged conflict, a record to
    /// retry, a failed send), one per attempt in a row; the last repeats. `CKSyncEngine` does not reliably send these
    /// again by itself.
    @ObservationIgnored public var followUpDelays: [Duration] = [.seconds(3), .seconds(15), .seconds(60), .seconds(300)]
    /// The iCloud environment this build talks to ("Development" for Debug builds, "Production" for TestFlight and
    /// the Developer ID Mac app). `AppEnvironment` sets it from the Info.plist when the transport is real CloudKit;
    /// nil with a fake iCloud (tests, UI tests, the fake engine), where there is no environment to change.
    @ObservationIgnored public var cloudEnvironment: String?
    /// How often the app checks iCloud, as a safety net for a push that is late or lost (Liam, 2026-11-24: every 60 s
    /// in front; 2026-12-03: on the Mac, whenever Transcribe runs). Pushes remain the fast path.
    @ObservationIgnored public var foregroundPollInterval: Duration = .seconds(60)
    /// The Mac (Liam, 2026-12-03): the 60 s check runs whenever sync runs, with or without a window and behind other
    /// apps; `setForeground(false)` then changes only audio's foreground state. False (the iPhone): the check runs
    /// only while the app is in front. Set by `Composition` before sync starts; records only (audio keeps its rules).
    @ObservationIgnored public var pollsWhileRunning = false {
        didSet { updatePoll() }
    }
    /// Called at every tick of the 60 s check, before its refresh (the device heartbeat's `tick`).
    @ObservationIgnored public var onPollTick: (@MainActor () -> Void)?
    /// Called when the user asks for Sync Now, before its round (the shared-with-me fetch).
    @ObservationIgnored public var onSyncNow: (@MainActor () -> Void)?
    /// Called after a fetch finished and was saved (V12: `ContactBook.reconcile()` finds the contacts that links made
    /// on other devices name).
    @ObservationIgnored public var onFetchFinished: (@MainActor () -> Void)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// The app is in front (`setForeground`). Decides whether the iPhone's check runs, and whether a check round pumps
    /// audio.
    @ObservationIgnored private(set) var inFront = false
    /// Called at the end of every sync round (`addRoundObserver`).
    @ObservationIgnored private var roundObservers: [@MainActor (SyncRoundOutcome) -> Void] = []
    /// Fetches this coordinator started (`fetch()`, with its catch-ups) that have not ended.
    @ObservationIgnored private var fetchDepth = 0
    /// `refreshForSharing` calls waiting for the round, refresh or fetch in flight to end.
    @ObservationIgnored private var fetchIdleWaiters: [CheckedContinuation<Void, Never>] = []
    /// Sync rounds (`sync`) in progress.
    @ObservationIgnored private var roundDepth = 0
    /// Remote applies in progress (`isApplyingRemote`).
    @ObservationIgnored private var applyingRemoteDepth = 0
    /// Rounds of the 60 s check started out of the front (the Mac behind other apps or with no window) that have not
    /// ended. Their round ends, and the finished fetches and send results that arrive meanwhile, do not pump audio: the
    /// check is for records only, and audio has no timer (`audio-sync.md`). A send of local changes, and a send result
    /// that saved or deleted a recording or an audio marker, pump all the same (`roundEnded`).
    @ObservationIgnored private var backgroundCheckDepth = 0
    /// Round ends that pumped audio (tests).
    @ObservationIgnored private(set) var audioPumpCount = 0
    /// Records a send result reported saved or deleted, audio markers included (`sendAll` tells whether its send
    /// saved anything).
    @ObservationIgnored private var recordsSentCount = 0
    /// Coming to the front again within this long after the last refresh does not fetch again.
    @ObservationIgnored public var minRefreshGap: Duration = .seconds(10)

    @ObservationIgnored private(set) var running = false
    @ObservationIgnored private(set) var crashed = false
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    /// The latest follow-up, from when it is scheduled until its sync has finished, so awaiting it always covers that
    /// sync (tests do), however early its delay ended. A sync it runs can schedule the next follow-up, which replaces it.
    @ObservationIgnored private(set) var followUpTask: Task<Void, Never>?
    /// `followUpTask` is still waiting out its delay: no other follow-up is scheduled meanwhile.
    @ObservationIgnored private var followUpWaiting = false
    @ObservationIgnored private(set) var followUpAttempt = 0
    @ObservationIgnored private var lastRefresh: ContinuousClock.Instant?
    @ObservationIgnored private var refreshing = false
    /// `start` or `enable` is between its first await and running: a refresh then would start sync a second time.
    @ObservationIgnored private var starting = false
    /// `starting` (tests).
    var isStarting: Bool { starting }
    /// A fetch succeeded since the last `clearSyncState()` (or launch): the server-truth orphan sweep needs one.
    @ObservationIgnored private(set) var fetchSucceededSinceReset = false
    /// This run has tried `replayDictationWordsIfNeeded` (successful or not); `run` clears it.
    @ObservationIgnored private var replayAttempted = false
    /// This run has tried `runCatchUpsIfNeeded` (successful or not); `run` clears it.
    @ObservationIgnored private var catchUpsAttempted = false
    /// This run's first fetch has ended (with its catch-ups, the late-upgrade backfill included), whether it went
    /// through or not; `run` clears it (`awaitsBackfill`).
    @ObservationIgnored private var firstFetchEnded = false
    /// Bumped whenever a run starts or stops and when the sync state is cleared, so work that awaited across a stop and
    /// a start (sync off and on, an account merge, a removed zone) can tell that its run is gone (`isCurrent`).
    @ObservationIgnored private(set) var runGeneration = 0
    /// Counts `noteProblem` calls, so a round can tell whether it went through.
    @ObservationIgnored private(set) var problemCount = 0
    /// Hashes of the projection handed to the transport, by record name, until its send result arrives.
    @ObservationIgnored private var inFlight: [String: [String: String]] = [:]
    /// Recording records handed to the transport as a create although the server has them (`forcesCreate`), by record
    /// name, until their send result arrives.
    @ObservationIgnored private var forcedCreates: Set<String> = []
    /// Records whose forced create met the server's copy and merged: the base now says what the server holds (a record
    /// without a list, when it still has no `tags` group), so the next send is a plain save. Kept until a save of the
    /// record goes through; after a relaunch a record may be forced once more, which only costs a round trip.
    @ObservationIgnored private var metServer: Set<String> = []
    @ObservationIgnored private var heldDeletes: [SyncRecordID] = []
    @ObservationIgnored private var fetchTouchedProfiles: Set<UUID> = []
    @ObservationIgnored private var deletedZoneItself = false
    /// After a record from a newer build: engine state is no longer saved, so the next launch fetches it again.
    @ObservationIgnored private var ignoreStateUpdates = false
    /// Tests: throw at a fault point to simulate a crash there (nothing since the last save survives).
    @ObservationIgnored var fault: ((SyncFaultPoint) throws -> Void)? {
        didSet { applier.fault = fault }
    }
    @ObservationIgnored private let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "sync")

    public convenience init(store: LibraryStore, transport: any SyncTransport, settings: AppSettings, clock: AppClock) {
        self.init(store: store, transport: transport, settings: settings, clock: clock, modelKey: nil)
    }

    /// `modelKey`: this build's embedding model key, used only to notice another device on a different build.
    /// `audio`: with dependencies, audio sync runs beside the record sync (`audio`); without, there is no `AudioSync`.
    /// `sharing`: with dependencies, the owner's share coordinator runs beside it (`sharing`).
    public init(store: LibraryStore, transport: any SyncTransport, settings: AppSettings, clock: AppClock, modelKey: String?,
                audio: AudioSyncDependencies? = nil, sharing: ShareDependencies? = nil) {
        self.store = store
        self.transport = transport
        self.settings = settings
        self.clock = clock
        let detector = ChangeDetector(store: store, clock: clock)
        self.detector = detector
        self.applier = RemoteApplier(store: store, detector: detector, clock: clock, modelKey: modelKey)
        if !settings.syncEnabled {
            status = .off
        } else if let reason = Self.accountRow(store.context, create: false)?.pausedReason {
            status = .paused(reason)
        } else {
            status = .idle(lastSync: Self.accountRow(store.context, create: false)?.lastSendAt)
        }
        detector.onCollected = { [weak self] in self?.scheduleFlush() }
        // Saves while applying what came from iCloud (and what that derives here) or an automatic write are not the
        // user's own: they sync as usual, but the share owner's local intent leaves them out.
        detector.isRemote = { [weak self, weak store] in
            (self?.isApplyingRemote ?? false) || (store?.isWritingAutomatically ?? false)
        }
        if let audio {
            self.audio = AudioSync(store: store, settings: settings, clock: clock, dependencies: audio, coordinator: self)
        }
        if let sharing {
            let owner = ShareOwnerCoordinator(store: store, settings: settings, clock: clock, dependencies: sharing, sync: self)
            self.sharing = owner
            // A settled round, and audio landing here (its shared copy may upload now), start a pass.
            addRoundObserver { [weak owner] outcome in if outcome.settled { owner?.roundSettled() } }
            self.audio?.onAudioLanded = { [weak owner] _ in owner?.pump() }
            // A row reaching the `Audio` zone (an upload, a probe, a move) may let a shared recording's audio go out.
            self.audio?.onAudioPlaced = { [weak owner] _ in owner?.pump() }
        }
    }

    var context: ModelContext { store.context }
    /// The projector the sync paths use: it knows which device row is this device's own (the only one sent).
    var projector: RecordProjector {
        RecordProjector(context: context, localDeviceID: store.deviceRecordID, joiningAccount: store.joiningAccountHash)
    }

    /// Sync is off and the iCloud copy was kept ("Keep the iCloud Copy"): transcripts and voices synced earlier are
    /// still in iCloud and on the other devices.
    public var keepsCloudCopy: Bool {
        !settings.syncEnabled && Self.accountRow(context, create: false)?.accountHash != nil
    }

    /// The signed-in account is the one this library synced with, so its `Library` zone is this library's copy.
    private func ownsSignedInZone() async -> Bool {
        switch account.pausedReason {
        case .accountChanged?, .zoneRemoved?: return false
        default: break
        }
        guard let stored = account.accountHash, let current = await transport.accountHash() else { return false }
        return stored == current
    }

    // MARK: Public flows

    /// At launch, when the switch is on: resume on the same account, or pause (no account, another account, or the
    /// iCloud copy was removed elsewhere).
    public func start() async {
        guard settings.syncEnabled else { status = .off; return }
        guard !crashed else { return }
        if running { await sync(fullScan: true); return }
        guard !starting else { return }   // already starting (the launch's start and an activation's)
        starting = true
        defer { startEnded() }
        ensureEventLoop()
        let account = self.account
        if account.pausedReason == .zoneRemoved { status = .paused(.zoneRemoved); return }
        resetIfCloudEnvironmentChanged()
        guard let hash = await transport.accountHash() else { pause(.noAccount); return }
        if let stored = account.accountHash, stored != hash { pause(.accountChanged); return }
        await run(hash: hash, joining: account.accountHash == nil)
    }

    /// Off → On, the first merge: fetch everything, then upload what only this device has.
    public func enable() async {
        guard !crashed else { return }
        settings.syncEnabled = true
        // Turning sync on says audio syncs (the explanation under the switch), so the one-time notice for existing
        // sync users is never needed after it (decision 24). A coordinator without audio sync has nothing to say.
        if audio != nil { settings.syncAudioIntroShown = true }
        starting = true
        defer { startEnded() }
        ensureEventLoop()
        if !running { resetIfCloudEnvironmentChanged() }
        guard let hash = await transport.accountHash() else { pause(.noAccount); return }
        if let stored = account.accountHash, stored != hash { pause(.accountChanged); return }
        if running { await sync(fullScan: true); return }
        await run(hash: hash, joining: true)
    }

    /// Development and Production are separate iCloud databases. Sync state made in one (change tags, the engine's
    /// tokens) is wrong in the other, and sending with it would look like "the server deleted this", which deletes the
    /// local copy. So a build for the other environment (a Debug build replaced by TestFlight, or back) forgets the
    /// sync state and joins again: local data is untouched and merges with whatever that environment holds.
    private func resetIfCloudEnvironmentChanged() {
        guard let current = cloudEnvironment else { return }
        let stored = settings.syncCloudEnvironment
        guard stored != current else { return }
        let account = self.account
        if account.accountHash != nil || account.engineState != nil {
            log.notice("iCloud environment changed (\(stored ?? "unknown", privacy: .public) to \(current, privacy: .public)); forgetting sync state and joining again")
            clearSyncState()
        }
        settings.syncCloudEnvironment = current
    }

    /// On → Off. "Keep the iCloud copy" keeps every state row and the engine state, so turning sync on again on the
    /// same account sends the deletes made meanwhile. "Also remove from iCloud" deletes the zone and all sync state.
    /// Local data is never touched.
    ///
    /// The zone is deleted only on the Apple Account this library synced with. Signed in to another account (paused
    /// for an account change), signed out, or after the copy was removed elsewhere, "remove" only forgets this
    /// device's sync state: the zone of whoever is signed in now belongs to that account's devices.
    ///
    /// With audio sync, removing the copy first deletes the audio from iCloud (after the transfer in flight has ended);
    /// if that fails, it throws and the zone, the sync state and the switch stay as they were, and this device
    /// uploads no audio until a removal succeeds or the app relaunches.
    public func disable(removeCloudCopy: Bool) async throws {
        var removedAudio = false, removedShares = false
        if removeCloudCopy, await ownsSignedInZone() {
            // Every share zone first (`sharing.md` "Remove iCloud Copy"): a failure throws before anything else goes.
            if let sharing {
                try await sharing.beginRemoval()
                removedShares = true
            }
            if let audio {
                audio.beginRemoval()
                await audio.stopAndWait()
                do {
                    try await audio.removeAllFromICloud()
                } catch {
                    audio.endRemoval(failed: true)
                    if removedShares { sharing?.endRemoval() }
                    throw error
                }
                removedAudio = true
            }
            deletedZoneItself = true
            if !running { await transport.start(state: account.engineState, provider: provider) }
            do {
                try await transport.deleteZone()
            } catch {
                if removedAudio { audio?.endRemoval(failed: true) }
                if removedShares { sharing?.endRemoval() }
                throw error
            }
            // Another device's upload whose marker landed between the listing and the zone delete: with the zone
            // gone no marker can land any more, so one more listing closes that window (best effort).
            if removedAudio { await audio?.removeListedAfterZoneDelete() }
            // The same for a share zone another device's pass made meanwhile.
            if removedShares { await sharing?.removeListedAfterZoneDelete() }
        }
        stopRunning()
        await transport.stop()
        if removeCloudCopy { clearSyncState() }
        settings.syncEnabled = false
        account.pausedReason = nil
        try? context.save()
        status = .off
        if removedAudio { audio?.endRemoval(failed: false) }
        if removedShares { sharing?.endRemoval() }
    }

    /// After `.paused(.accountChanged)`: merge adds this library to the new account's iCloud; otherwise sync stays
    /// paused. Nothing is uploaded to a different Apple Account without this consent.
    public func resolveAccountChange(merge: Bool) async {
        guard status == .paused(.accountChanged) else { return }
        guard merge else { return }
        stopRunning()
        await transport.stop()
        clearSyncState()
        await enable()
    }

    /// After `.paused(.massDelete)`: confirm sends the held deletes; otherwise the deleted items are restored from
    /// iCloud (their state rows forget the server and everything is fetched again).
    public func resolveMassDelete(confirm: Bool) async {
        guard status == .paused(.massDelete) else { return }
        let held = heldDeletes
        heldDeletes = []
        heldDeleteCount = 0
        account.pausedReason = nil
        status = .idle(lastSync: account.lastSendAt)
        if confirm {
            do {
                let deletes = try detector.confirmDeletes(held)
                await transport.enqueue(saves: [], deletes: deletes)
            } catch {
                log.error("Confirming deletes failed: \(error.localizedDescription, privacy: .public)")
            }
            await sync(fullScan: true)
        } else {
            let rows = (try? detector.stateRows(named: held.map(\.recordName))) ?? [:]
            for row in rows.values {
                row.systemFields = nil
                row.baseHashes = [:]
                row.pending = .none
                row.updatedAt = clock.now
            }
            account.engineState = nil
            try? context.save()
            await transport.stop()
            await transport.start(state: nil, provider: provider)
            await sync(fullScan: true)
        }
    }

    /// Fetch, scan everything, send. Also retries after a full quota or a missing account.
    public func syncNow() async {
        audio?.clearBackoff()
        sharing?.clearBackoff()
        onSyncNow?()
        await sync(fullScan: true)
    }

    /// The user asked for the latest (pull to refresh, the Mac's Sync Now command): fetch and send now, without the
    /// full scan `syncNow` does.
    public func refreshNow() async {
        guard settings.syncEnabled, !crashed, !starting else { return }
        log.notice("Refresh (asked)")
        lastRefresh = ContinuousClock.now
        await sync(fullScan: false)
    }

    // MARK: In front, and the 60 s check

    /// The app came to the front (true) or left it (false). Coming to the front syncs once, to catch up on anything
    /// that changed meanwhile, and starts the check every `foregroundPollInterval` if none runs. On the iPhone
    /// (`pollsWhileRunning` false) leaving the front stops the checks: nothing syncs on a timer in the background. On
    /// the Mac the check runs whenever sync runs, so leaving the front changes only audio's foreground state. Each
    /// check runs in its own task, so stopping the checks never cancels a sync half-way.
    public func setForeground(_ active: Bool) {
        inFront = active
        audio?.setForeground(active)
        if active { Task { await self.refresh(fullScan: true) } }
        updatePoll()
    }

    /// The 60 s check runs: sync on, running, not crashed, not paused, and on the iPhone only in front.
    private var shouldPoll: Bool {
        settings.syncEnabled && running && !crashed && !status.isPaused && (pollsWhileRunning || inFront)
    }

    /// The check is running now (tests).
    var isPolling: Bool { pollTask != nil }

    /// Starts the check when it should run and none runs, and stops it when it should not. Called when the front
    /// changes, when sync starts running, at every round end (a pause that ended), and when sync stops or pauses.
    private func updatePoll() {
        guard shouldPoll else {
            pollTask?.cancel()
            pollTask = nil
            return
        }
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.foregroundPollInterval else { return }
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                self.onPollTick?()
                // Out of the front (the Mac's check behind other apps): records only, so this round pumps no audio.
                let background = !self.inFront
                Task { await self.refresh(fullScan: false, backgroundCheck: background) }
            }
        }
    }

    /// An iCloud push arrived: fetch and send now, whatever the poll timing. `CKSyncEngine` should fetch on a push by
    /// itself, but its own fetch has not reached the server reliably (2026-11-24), so the app also does it.
    public func remoteChangeNotified() async {
        guard settings.syncEnabled, running, !crashed, !starting, !status.isPaused else { return }
        log.notice("Refresh (push)")
        lastRefresh = ContinuousClock.now
        await sync(fullScan: false)
    }

    /// One catch-up sync, skipped within `minRefreshGap` of the last one, while another runs, or while sync starts.
    /// `fullScan` (coming to the front) also scans and retries a pause the next sync can end (full quota, no account);
    /// the timer's check only fetches and sends, and does nothing while paused. `backgroundCheck`: a tick of the 60 s
    /// check out of the front (the Mac's), whose round pumps no audio.
    func refresh(fullScan: Bool, backgroundCheck: Bool = false) async {
        guard settings.syncEnabled, !crashed, !starting, !refreshing else { return }
        if status.isPaused {
            guard fullScan else { return }
        } else {
            guard running else { return }
        }
        let now = ContinuousClock.now
        if let lastRefresh, now - lastRefresh < minRefreshGap { return }
        lastRefresh = now
        refreshing = true
        defer {
            refreshing = false
            resumeFetchIdleWaiters()
        }
        log.notice("Refresh (\(fullScan ? "in front" : "timer", privacy: .public))")
        await sync(fullScan: fullScan, backgroundCheck: backgroundCheck)
    }

    // MARK: Sharing

    /// The share owner's refresh before each pass (`sharing.md` "Gates"): waits for a sync round, refresh or fetch in
    /// flight, then fetches whatever `minRefreshGap` says, and sends what the fetch left to send. True when the fetch
    /// went through; the caller then checks `isSettledForSharing`. Never while sync starts, is paused or is off.
    func refreshForSharing() async -> Bool {
        guard settings.syncEnabled, running, !crashed, !starting, !status.isPaused else { return false }
        while refreshing || fetchDepth > 0 || roundDepth > 0 {
            await withCheckedContinuation { fetchIdleWaiters.append($0) }
        }
        guard settings.syncEnabled, running, !crashed, !status.isPaused else { return false }
        log.notice("Refresh (sharing)")
        lastRefresh = ContinuousClock.now
        let fetched = await fetch()
        guard fetched, running, !crashed, !status.isPaused else { return false }
        if pendingCount() > 0 { await sendAll() }
        return true
    }

    /// Sync runs, no fetch is in flight and nothing waits to be sent (the share owner goes on only then).
    var isSettledForSharing: Bool { roundSettled }

    private func resumeFetchIdleWaiters() {
        guard !refreshing, fetchDepth == 0, roundDepth == 0, !fetchIdleWaiters.isEmpty else { return }
        let waiters = fetchIdleWaiters
        fetchIdleWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    // MARK: Problems and follow-ups

    private func noteProblem(_ message: String) {
        problemCount += 1
        lastError = SyncProblem(message: message, at: clock.now)
    }

    /// A round with no new problem and nothing left to send ends the shown problem and the follow-up backoff.
    private func roundWentThrough(since mark: Int) {
        guard problemCount == mark, running, !crashed, !status.isPaused, pendingCount() == 0 else { return }
        if lastError != nil { log.notice("Sync went through; clearing the last problem") }
        lastError = nil
        followUpAttempt = 0
    }

    /// The coordinator's own sync a little later, after a send left work behind. Never runs inside an event handler
    /// (the engine waits for that handler), and backs off while the problem lasts. `backingOff: false` is for work a
    /// send leaves behind by design (a forced create's merge, `forcesCreate`): it waits the current delay without
    /// moving the backoff on.
    private func scheduleFollowUp(backingOff: Bool = true) {
        guard running, !crashed, !followUpWaiting, let last = followUpDelays.last else { return }
        let delay = followUpAttempt < followUpDelays.count ? followUpDelays[followUpAttempt] : last
        if backingOff { followUpAttempt += 1 }
        log.notice("Follow-up sync in \(delay.description, privacy: .public) (attempt \(self.followUpAttempt, privacy: .public))")
        followUpWaiting = true
        followUpTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.followUpWaiting = false
            guard self.running, !self.crashed, !self.status.isPaused else { return }
            await self.sync(fullScan: false)
        }
    }

    // MARK: Running

    /// One round: fetch, scan or flush, send. `backgroundCheck`: a tick of the 60 s check out of the front, whose round
    /// (and the send results and finished fetches inside it) pumps no audio.
    func sync(fullScan: Bool, backgroundCheck: Bool = false) async {
        var fetched = false, sent = false
        if backgroundCheck { backgroundCheckDepth += 1 }
        roundDepth += 1
        defer {
            if backgroundCheck { backgroundCheckDepth -= 1 }
            roundDepth -= 1
            roundEnded(fetched: fetched, sent: sent, pumpsAudio: !backgroundCheck || inFront)
            resumeFetchIdleWaiters()
        }
        guard settings.syncEnabled, !crashed else { return }
        if case .paused(let reason) = status {
            switch reason {
            case .quotaFull, .noAccount, .needsUpdate, .restricted:
                account.pausedReason = nil
                status = .idle(lastSync: account.lastSendAt)
                if !running { await start(); return }
            case .accountChanged, .zoneRemoved, .massDelete:
                return
            }
        }
        guard running else { await start(); return }
        let mark = problemCount
        await flushAndEnqueue()
        fetched = await fetch()
        guard running, !status.isPaused else { return }
        if fullScan {
            guard await scanAndEnqueue() else { return }
        } else {
            await flushAndEnqueue()
        }
        sent = await sendAll()
        roundWentThrough(since: mark)
    }

    private func run(hash: String, joining: Bool) async {
        var fetched = false, sent = false
        // Until `accountHash` is set below, the records this run fetches belong to `hash` (D29): this device's own
        // `Device` record among them is that account's copy of its choices.
        store.joiningAccountHash = hash
        defer { store.joiningAccountHash = nil }
        defer { roundEnded(fetched: fetched, sent: sent) }
        runGeneration += 1
        account.pausedReason = nil
        // With no engine state the transport fetches every record type from the start, dictation words, devices and
        // the sharing types included, so no catch-up is needed.
        if account.engineState == nil {
            account.dictationWordsReplayed = true
            account.catchUpsDone = Self.catchUps
        }
        replayAttempted = false
        catchUpsAttempted = false
        firstFetchEnded = false
        try? context.save()
        ignoreStateUpdates = false
        deletedZoneItself = false
        await transport.ensureZone()
        account.zoneReady = true
        await transport.start(state: account.engineState, provider: provider)
        running = true
        detector.startObserving()
        status = .idle(lastSync: account.lastSendAt)
        updatePoll()   // the Mac's check starts here, with or without a window
        fetched = await fetch()
        guard running, !status.isPaused else { return }
        guard await scanAndEnqueue() else { return }
        account.accountHash = hash
        try? context.save()
        if joining {
            let n = pendingCount()
            if n > 0 { status = .joining(SyncStatus.joiningMessage(n)) }
        }
        sent = await sendAll()
    }

    /// Fetches, then runs the replays and catch-ups. True when the fetch went through. A fetch counts as in flight
    /// (`isSettled`) until its catch-ups have ended too.
    @discardableResult
    private func fetch() async -> Bool {
        fetchDepth += 1
        defer {
            fetchDepth -= 1
            firstFetchEnded = true
            resumeFetchIdleWaiters()
        }
        do {
            try await transport.fetchChanges()
            fetchSucceededSinceReset = true
        } catch {
            log.error("Fetch failed: \(String(describing: error), privacy: .public)")
            noteProblem("Couldn't check iCloud for changes: \(error.localizedDescription)")
            return false
        }
        await replayDictationWordsIfNeeded()
        await runCatchUpsIfNeeded()
        return true
    }

    // MARK: Round ends, remote applies and settled recordings

    /// Adds an observer called at the end of every sync round: a sync (`syncNow`, a refresh, a push, a follow-up), a
    /// start, a send of local changes, a send result and a finished fetch (the engine's own included). Rounds can nest
    /// (a send result arrives inside a sync's send), so an observer may see several in a row. Observers are never
    /// removed; they must hold what they need weakly. Summaries and sharing use them; audio keeps its own pump.
    public func addRoundObserver(_ observer: @escaping @MainActor (SyncRoundOutcome) -> Void) {
        roundObservers.append(observer)
    }

    /// The end of a round: audio's pump (as before, except in a round of the 60 s check out of the front), the 60 s
    /// check started again after a pause that ended, then the round observers. `pumpsAudio` nil: the round's own
    /// rule (a finished fetch, or a send result that touched no recording or audio marker, pumps unless such a check
    /// round is in flight). A send of local changes, and a send result that saved or deleted a recording or a
    /// marker, always pump.
    private func roundEnded(fetched: Bool, sent: Bool, pumpsAudio: Bool? = nil) {
        if let audio, pumpsAudio ?? (backgroundCheckDepth == 0 || inFront) {
            audio.pump()
            audioPumpCount += 1
        }
        updatePoll()
        notifyRoundObservers(fetched: fetched, sent: sent)
    }

    private func notifyRoundObservers(fetched: Bool, sent: Bool) {
        guard !roundObservers.isEmpty else { return }
        let outcome = SyncRoundOutcome(fetched: fetched, sent: sent, settled: roundSettled)
        for observer in roundObservers { observer(outcome) }
    }

    /// `start` or `enable` ended. One that ended without running (paused: no account, another account, the copy
    /// removed) still tells the round observers, since `isSettled` read false until then and reads true now. One that
    /// runs has reported its round already.
    private func startEnded() {
        starting = false
        if !running { notifyRoundObservers(fetched: false, sent: false) }
    }

    /// Sync runs (on, not crashed, not paused), no fetch is in flight and nothing is waiting to be sent.
    private var roundSettled: Bool {
        settings.syncEnabled && running && !crashed && !status.isPaused && fetchDepth == 0 && pendingCount() == 0
    }

    /// True while this coordinator applies what came from iCloud: a fetch (the engine's or a replay), a send result,
    /// the finished fetch's link resolution and `InvariantRepair`, and the late-upgrade backfill. A `didSave` observer
    /// reads it to tell a remote change from a local one (`summaries-engine.md`). An apply may await, so a local save
    /// that lands in such a gap reads as remote too.
    public var isApplyingRemote: Bool { applyingRemoteDepth > 0 }

    private func beginApplyingRemote() { applyingRemoteDepth += 1 }
    private func endApplyingRemote() { applyingRemoteDepth = max(0, applyingRemoteDepth - 1) }

    /// The recording is settled with iCloud: true when sync is off, crashed or paused (a full iCloud, a mass-delete
    /// hold, no account: nothing would arrive or go until the pause ends). False while sync is on but not running yet
    /// and not paused: at launch before the start task has run (and during launch's earlier awaits), while `start` or
    /// `enable` checks the account and fetches, after a sign-in until its start runs, and after an
    /// `encryptedDataReset` until sync joins again. Every way a start can end without running pauses, crashes or turns
    /// sync off, so this never sticks (M06 review). While it runs: its `rec.` row has system fields and nothing
    /// pending; every `spk.` row of its speakers has nothing pending and no unresolved links; the `vp.` rows of the
    /// profiles those speakers are linked to have nothing pending; and no fetch is in flight. A recording with no
    /// `rec.` row (not ready, or not seen by sync yet) is not settled.
    ///
    /// A recording iCloud has never acknowledged (its `rec.` row has no system fields) was made on this device and has
    /// not gone yet, so no other device can have summarised it and nothing of it can arrive: once this run's first
    /// fetch has ended, only its own unsent changes are pending, so they do not hold it back (only a fetch in flight
    /// and a speaker's unresolved link do). Without this, a recording made offline would get no summary until the
    /// network came back (final review). Its first summary goes out in the create, which meets any server copy.
    public func isSettled(recordingID: UUID) -> Bool {
        guard settings.syncEnabled, !crashed, !status.isPaused else { return true }
        guard running else { return false }
        guard fetchDepth == 0 else { return false }
        guard let rec = try? detector.stateRow(named: SyncRecordID(type: .recording, entityID: recordingID).recordName)
        else { return false }
        let unsent = rec.systemFields == nil
        if unsent {
            guard firstFetchEnded else { return false }
        } else if rec.pending != .none {
            return false
        }
        guard let recording = try? store.recording(recordingID) else { return false }
        let speakers = recording.speakers.map { SyncRecordID(type: .speaker, entityID: $0.id).recordName }
        let profiles = Set(recording.speakers.compactMap { $0.profile?.id })
            .map { SyncRecordID(type: .profile, entityID: $0).recordName }
        guard let rows = try? detector.stateRows(named: speakers + profiles) else { return false }
        for name in speakers {
            guard let row = rows[name] else { continue }
            if !row.unresolvedLinks.isEmpty { return false }
            if !unsent, row.pending != .none { return false }
        }
        guard !unsent else { return true }
        for name in profiles {
            if let row = rows[name], row.pending != .none { return false }
        }
        return true
    }

    /// Sync runs and this run has not yet tried the late-upgrade backfill (`"recordingFields.v8"`): its first fetch,
    /// which runs the catch-ups, has not ended, and the backfill is not done for this account. The summary jobs make
    /// no summary of a recording with system fields meanwhile, since the backfill may bring the summary iCloud already
    /// has (`summaries-engine.md` "Planner"). Once the attempt ended, failed or not, jobs go ahead: a first summary
    /// always goes out as a create, so it meets the server's copy and the first in iCloud is kept.
    public var awaitsBackfill: Bool {
        settings.syncEnabled && running && !crashed && !status.isPaused && !firstFetchEnded
            && !(account.catchUpsDone ?? []).contains(CatchUp.recordingFields)
    }

    /// Dictation word records an older build skipped. A build without them (0.4.1 and earlier) moved both change
    /// tokens past the records it could not read, so after the update they would never arrive. So once per run, after
    /// a fetch that went through, while `dictationWordsReplayed` is not set (a row upgraded from V6 whose engine state
    /// came with it), every word record is fetched from the start of the zone (`SyncTransport.refetchAll`) and goes
    /// through `handleFetched` and `RemoteApplier` like any fetch.
    ///
    /// It reads the account row's marker and the zone's word records. It writes only what applying them writes (the
    /// words, their own `dw.` state rows, and a merged word queued to go back) and then, after every page was
    /// applied, the marker. It never touches the engine state, the engine's pending changes, either change token or
    /// any other state row. A failure leaves the marker unset, so the next run (a relaunch, or sync starting again)
    /// tries again. It runs only while sync runs: on, past the environment check and the account check, not paused.
    func replayDictationWordsIfNeeded() async {
        guard account.dictationWordsReplayed != true, !replayAttempted, running, !crashed, !status.isPaused else { return }
        replayAttempted = true
        let generation = runGeneration
        do {
            try await transport.refetchAll(.dictationWord)
        } catch {
            log.error("Fetching the dictation words an older build skipped failed: \(String(describing: error), privacy: .public). Trying again at the next start")
            return
        }
        guard isCurrent(generation) else { return }
        account.dictationWordsReplayed = true
        try? context.save()
        log.notice("Fetched the dictation words an older build skipped")
    }

    // MARK: Catch-ups (V8)

    /// The one-off catch-ups, in the order they run. Each name is kept in `SyncAccountState.catchUpsDone` once it went
    /// through. `"devices"`: every `Device` record, which a build before V8 (0.4.3) dropped while its change tokens moved
    /// past them (`summaries.md` "Device replay"). `"recordingFields.v8"`: the summaries and tag lists of recordings this
    /// device fetched on a build that did not know them (`RecordingFieldsBackfill`); the share owner gates on it too.
    /// `"sharing.v9"`: every `SharePerson`, `ShareRule` and `ReceivedSummary` record, which a build before V9 dropped
    /// while its change tokens moved past them (`sharing.md` "Catch-up"); set only when all three went through, and the
    /// share owner gates on it too. `"devices.v10"`: every `Device` record again, whose `models` and `choices` a build
    /// before V10 dropped from the records it fetched (`model-providers.md` §2.4). `"profiles.v11"`: every saved voice
    /// again, whose tags a build before V11 dropped from the records it fetched (`voice-tags.md`). `"spaces.v11"`:
    /// every `Folder`, `Speaker` and `SharePerson` record again, and the space of recordings whose space is unknown here
    /// (`SpaceFieldsBackfill`), for the V11 fields a build before V11 dropped (`schema-v11.md`). It runs before
    /// `"profiles.v11"`. `"profiles.v12"`: every saved voice once more, whose contact fingerprints (`contactKeys`) a
    /// build before V12 dropped from the records it fetched (`contact-sync.md`). `"tags.v13"`: every `Folder` record
    /// again, whose descriptions a build before V13 dropped (`tag-sections.md`); last. Recordings are not fetched again:
    /// a recording's sections that reached this device while it ran a build before V13 come back when the recording
    /// next changes (`tag-sections.md` "Not yet verified").
    static let catchUps = [CatchUp.devices, CatchUp.recordingFields, CatchUp.sharing, CatchUp.devicesV10,
                           CatchUp.spacesV11, CatchUp.profilesV11, CatchUp.profilesV12, CatchUp.tagsV13]

    public enum CatchUp {
        public static let devices = "devices"
        public static let recordingFields = "recordingFields.v8"
        public static let sharing = "sharing.v9"
        public static let devicesV10 = "devices.v10"
        public static let profilesV11 = "profiles.v11"
        public static let spacesV11 = "spaces.v11"
        public static let profilesV12 = "profiles.v12"
        public static let tagsV13 = "tags.v13"
    }

    /// The record types the `"spaces.v11"` catch-up fetches again, in this order (the tags first, so the recordings'
    /// backfill knows whether any space exists).
    static let spacesTypes: [SyncRecordType] = [.folder, .speaker, .sharePerson]

    /// The record types the `"sharing.v9"` catch-up fetches again, in apply order.
    static let sharingTypes: [SyncRecordType] = [.sharePerson, .shareRule, .receivedSummary]

    /// Runs the catch-ups not done yet, in order, once per run, after a fetch that went through, with the gates of
    /// `replayDictationWordsIfNeeded` (sync on, past the environment and account checks, not paused). `"devices"` is a
    /// read-only refetch (`SyncTransport.refetchAll`) applied through `handleFetched` like any fetch; the backfill reads
    /// fields by id (`SyncTransport.fetchFields`) and applies them itself (`RecordingFieldsBackfill`). Neither touches
    /// the engine state, the engine's pending changes or either change token. A catch-up's marker is set only after it
    /// went through; a failure stops the rest, and the next run (a relaunch, or sync starting again) tries again. A
    /// fresh join (no engine state) fetches everything itself, so `run` marks them all done.
    func runCatchUpsIfNeeded() async {
        guard !catchUpsAttempted, running, !crashed, !status.isPaused else { return }
        let missing = Self.catchUps.filter { !(account.catchUpsDone ?? []).contains($0) }
        guard !missing.isEmpty else { return }
        catchUpsAttempted = true
        let generation = runGeneration
        for name in missing {
            do {
                try await runCatchUp(name, generation: generation)
            } catch {
                log.error("Catch-up \(name, privacy: .public) failed: \(String(describing: error), privacy: .public). Trying again at the next start")
                return
            }
            guard isCurrent(generation) else { return }
            account.catchUpsDone = (account.catchUpsDone ?? []) + [name]
            try? context.save()
            log.notice("Catch-up \(name, privacy: .public) done")
        }
    }

    /// The run that started at `generation` is still the one running, on, not crashed and not paused. False after any
    /// stop, even when sync started again meanwhile (possibly on another account, or into a re-made zone).
    func isCurrent(_ generation: Int) -> Bool {
        generation == runGeneration && running && !crashed && !status.isPaused
    }

    private func runCatchUp(_ name: String, generation: Int) async throws {
        switch name {
        case CatchUp.devices, CatchUp.devicesV10: try await transport.refetchAll(.device)
        case CatchUp.profilesV11, CatchUp.profilesV12: try await transport.refetchAll(.profile)
        case CatchUp.spacesV11:
            for type in Self.spacesTypes {
                try await transport.refetchAll(type)
                guard isCurrent(generation) else { throw CancellationError() }
            }
            try await backfillSpaceFields(generation: generation)
        case CatchUp.tagsV13: try await transport.refetchAll(.folder)
        case CatchUp.recordingFields: try await backfillRecordingFields(generation: generation)
        case CatchUp.sharing:
            for type in Self.sharingTypes {
                try await transport.refetchAll(type)
                guard isCurrent(generation) else { throw CancellationError() }
            }
        default: break
        }
    }

    /// The late-upgrade backfill (`RecordingFieldsBackfill`): reads the candidates' `summary`, `tagIDs` and `folderID`
    /// by id and applies them, conditions checked again per record at apply time. Throws when the read or a save
    /// failed, or when the run it started in stopped meanwhile (checked after the read and before every chunk, so a
    /// stop and a start during the read, even onto another account, never writes the old run's fields into the new
    /// one), so the marker stays unset for the next start.
    private func backfillRecordingFields(generation: Int) async throws {
        let backfill = RecordingFieldsBackfill(store: store, detector: detector, clock: clock)
        let ids = try backfill.candidates()
        guard !ids.isEmpty else { return }
        log.notice("Backfill: reading the summaries and tags of \(ids.count, privacy: .public) recordings")
        let partials = try await transport.fetchFields(ids, keys: RecordingFieldsBackfill.keys)
        beginApplyingRemote()
        defer { endApplyingRemote() }
        _ = try await backfill.apply(partials, stillCurrent: { [weak self] in self?.isCurrent(generation) ?? false })
    }

    /// The V11 space backfill (`SpaceFieldsBackfill`): only when a space exists here (after the folder refetch), reads
    /// `spaceID` and `spaceSetByHand` of the recordings whose space is unknown here, by id, and applies them, with the
    /// checks of `backfillRecordingFields`.
    private func backfillSpaceFields(generation: Int) async throws {
        let backfill = SpaceFieldsBackfill(store: store, detector: detector, clock: clock)
        guard try backfill.anySpace() else { return }
        let ids = try backfill.candidates()
        guard !ids.isEmpty else { return }
        log.notice("Backfill: reading the spaces of \(ids.count, privacy: .public) recordings")
        let partials = try await transport.fetchFields(ids, keys: SpaceFieldsBackfill.keys)
        beginApplyingRemote()
        defer { endApplyingRemote() }
        _ = try await backfill.apply(partials, stillCurrent: { [weak self] in self?.isCurrent(generation) ?? false })
    }

    /// A full scan; queues its result. False when the breaker tripped (sync is then paused).
    private func scanAndEnqueue() async -> Bool {
        do {
            let outcome = try await detector.fullScan()
            if let held = outcome.massDelete {
                heldDeletes = held
                heldDeleteCount = held.count
                pause(.massDelete)
                return false
            }
            // Audio markers waiting to go are handed over again too (a lost engine pending list is restored).
            await enqueue(outcome.saves + (audio?.pendingMarkerSaves ?? []),
                          outcome.deletes + (audio?.pendingMarkerDeletes ?? []))
            return true
        } catch {
            log.error("Full scan failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Sends until nothing is left (at most 8 sends). True when a send went through: its results saved or deleted at
    /// least one record (a send whose every record failed, such as a full iCloud, is not one).
    @discardableResult
    private func sendAll() async -> Bool {
        var sentAny = false
        var previous = Int.max
        for _ in 0..<8 {
            guard running, !crashed, !status.isPaused else { break }
            await flushAndEnqueue()
            let pending = pendingCount()
            guard pending > 0 else { break }
            if case .joining = status {} else { status = .syncing(pending: pending) }
            let before = recordsSentCount
            do {
                try await transport.sendChanges()
                // Went through only if its results saved or deleted a record (failures come back as results too).
                if recordsSentCount > before { sentAny = true }
            } catch is CancellationError {
                // The engine started its own send of the same changes first; it reports that one itself.
                log.notice("Send overtaken by the engine's own send")
                break
            } catch {
                log.error("Send failed with \(pending, privacy: .public) pending: \(String(describing: error), privacy: .public)")
                noteProblem("Couldn't upload to iCloud: \(error.localizedDescription)")
                scheduleFollowUp()
                break
            }
            let after = pendingCount()
            if after >= pending && after >= previous { break }   // only failures the engine retries later
            previous = after
        }
        guard running, !crashed, !status.isPaused else { return sentAny }
        let left = pendingCount()
        guard left == 0 else {
            // Not drained (offline, or only retries left): "joining" stays until the first send drains.
            if case .joining = status {} else { status = .syncing(pending: left) }
            return sentAny
        }
        account.lastSendAt = clock.now
        try? context.save()
        status = .idle(lastSync: clock.now)
        return sentAny
    }

    /// Rows waiting for a save or a delete that can go now (frozen rows and held speaker deletes do not count).
    func pendingCount() -> Int {
        let save = SyncPending.save.rawValue, delete = SyncPending.delete.rawValue
        let rows = (try? context.fetch(FetchDescriptor<SyncRecordState>(predicate: #Predicate {
            $0.pendingRaw == save || $0.pendingRaw == delete
        }))) ?? []
        let projector = self.projector
        var holdSpeakers: Bool?
        return rows.filter { row in
            guard let id = row.recordID else { return false }
            if row.pending == .save {
                guard let e = projector.entity(id) else { return false }
                return e.isSyncable
            }
            if id.type == .speaker {
                if holdSpeakers == nil { holdSpeakers = (try? detector.syncedRecordingIsProcessing()) ?? false }
                return holdSpeakers == false
            }
            return true
        }.count + audioPendingCount
    }

    /// Audio markers waiting to go (0 without audio sync), so `sendAll` sends them and "Up to date" waits for them.
    private var audioPendingCount: Int {
        guard let audio else { return 0 }
        return audio.pendingMarkerSaves.count + audio.pendingMarkerDeletes.count
    }

    private func stopRunning() {
        running = false
        runGeneration += 1
        updatePoll()
        flushTask?.cancel()
        flushTask = nil
        // Only a follow-up still waiting is cancelled; one already syncing finishes (it checks `running`), as before.
        if followUpWaiting { followUpTask?.cancel() }
        followUpTask = nil
        followUpWaiting = false
        followUpAttempt = 0
        detector.stopObserving()
        inFlight = [:]
        forcedCreates = []
        metServer = []
        audio?.stop()
        sharing?.stop()
    }

    private func pause(_ reason: SyncPauseReason) {
        status = .paused(reason)
        account.pausedReason = reason
        try? context.save()
        updatePoll()
    }

    /// Deletes every state row and forgets the engine state and account (local data is untouched).
    private func clearSyncState() {
        runGeneration += 1
        for row in (try? context.fetch(FetchDescriptor<SyncRecordState>())) ?? [] { context.delete(row) }
        let a = account
        a.engineState = nil
        a.accountHash = nil
        a.zoneReady = false
        a.lastFetchAt = nil
        a.lastSendAt = nil
        inFlight = [:]
        forcedCreates = []
        metServer = []
        fetchSucceededSinceReset = false
        try? context.save()
        audio?.reset()   // its rows went with the rest
        sharing?.reset()
    }

    // MARK: Audio

    /// Audio work may run: sync is on, running, not crashed and not paused.
    var audioMayRun: Bool { settings.syncEnabled && running && !crashed && !status.isPaused }

    /// The signed-in account is the one this library syncs with (both known and equal). `AudioSync` checks it before
    /// every job (decision 26).
    func currentAccountMatches() async -> Bool {
        guard let stored = Self.accountRow(context, create: false)?.accountHash,
              let current = await transport.accountHash() else { return false }
        return stored == current
    }

    /// Queues the audio markers waiting to go and sends now (used by `AudioSync`).
    func sendAudioMarkers() async {
        guard let audio, running, !crashed else { return }
        await enqueue(audio.pendingMarkerSaves, audio.pendingMarkerDeletes)
        await sendLocalChanges()
    }

    /// A problem audio sync wants shown under the status line (until a sync round goes through).
    func noteAudioProblem(_ message: String) {
        noteProblem(message)
    }

    // MARK: Local changes

    private func scheduleFlush() {
        guard running, flushTask == nil else { return }
        let delay = debounce
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.flushAndEnqueue()
            await self?.sendLocalChanges()
        }
    }

    /// What the device heartbeat reads about sync (`model-providers.md` D3a, D7, D29): sync is on (not paused, not
    /// crashed; signed out reads as paused), the account the store syncs with, and whether the account's list is known:
    /// this run's first fetch has ended and `"devices.v10"` is done or was attempted.
    public var heartbeatState: HeartbeatSyncState {
        let on = settings.syncEnabled && !crashed && !status.isPaused
        let row = Self.accountRow(context, create: false)
        let v10 = catchUpsAttempted || (row?.catchUpsDone ?? []).contains(CatchUp.devicesV10)
        return HeartbeatSyncState(syncOn: on, account: row?.accountHash, listReady: on && running && firstFetchEnded && v10)
    }

    /// Sends this device's row, and whatever else a local change queued, at once rather than after the debounce
    /// (`model-providers.md` §4 "Sending at once"): the heartbeat calls it after an `away` write, which must reach
    /// iCloud before the Mac sleeps or quits. Best effort: nothing happens while sync is not running.
    public func sendDeviceNow() async {
        guard running, !crashed else { return }
        await flushAndEnqueue()
        await sendLocalChanges()
    }

    /// Sends what a local change just queued, now. `CKSyncEngine` schedules its own send, but on the iPhone that can
    /// wait minutes (2026-11-24: a new recording reached iCloud only after Sync Now), so the app does not wait for it.
    private func sendLocalChanges() async {
        var sent = false
        // A local change (or audio's markers) always pumps audio, even while a check round out of the front is in
        // flight: only the check's own rounds are records-only (M06 review).
        defer { roundEnded(fetched: false, sent: sent, pumpsAudio: true) }
        guard running, !crashed, !status.isPaused, pendingCount() > 0 else { return }
        log.notice("Sending local changes")
        let mark = problemCount
        sent = await sendAll()
        roundWentThrough(since: mark)
    }

    /// The fast path now: what `didSave` collected becomes pending state and goes to the transport.
    func flushAndEnqueue() async {
        flushTask?.cancel()
        flushTask = nil
        guard running, !crashed else { return }
        do {
            let outcome = try detector.flush()
            // What this device's user changed (not what applying iCloud's changes, or an automatic write, saved
            // here): the share owner removes copies at once only for those.
            if let sharing {
                let local = detector.lastFlushLocal
                sharing.noteLocalChanges(saves: outcome.saves.filter { local.ids.contains($0) },
                                         deletes: outcome.deletes.filter { local.deletedTypes.contains($0.type) })
            }
            await enqueue(outcome.saves, outcome.deletes)
        } catch {
            log.error("Change detection failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func enqueue(_ saves: [SyncRecordID], _ deletes: [SyncRecordID]) async {
        guard !saves.isEmpty || !deletes.isEmpty else { return }
        await transport.enqueue(saves: saves, deletes: deletes)
    }

    // MARK: Provider

    private var provider: @MainActor @Sendable (SyncRecordID) -> SyncRecord? {
        { [weak self] id in self?.provide(id) }
    }

    /// The record for a pending save, built when the transport makes a batch. Nil skips it (gone, frozen, or no
    /// longer pending).
    func provide(_ id: SyncRecordID) -> SyncRecord? {
        // Audio markers first: their rows share the marker's record name, so no generic lookup may see the id.
        if id.type == .audio {
            guard running, !crashed else { return nil }
            return audio?.markerRecord(for: id.entityID)
        }
        guard running, !crashed, let row = try? detector.stateRow(named: id.recordName), row.pending == .save,
              let e = projector.entity(id), e.isSyncable else { return nil }
        var record = RecordProjector.record(e, unresolved: row.unresolvedLinks, systemFields: row.systemFields)
        let hashes = SyncSchema.hashes(record)
        if !metServer.contains(id.recordName), Self.forcesCreate(type: id.type, row: row, sending: hashes) {
            record.systemFields = nil
            forcedCreates.insert(id.recordName)
        } else {
            forcedCreates.remove(id.recordName)
        }
        inFlight[id.recordName] = hashes
        return record
    }

    /// A recording's first written tag list on a record whose agreed base has no `tags` group goes out as a create
    /// (no system fields), so it always meets the server's copy (`serverRecordChanged`) and merges, instead of
    /// replacing the server's list (review 2026-11-30). The device may have fetched the record while it ran a build
    /// before tags (0.3.8): it then holds no list, and its first edit is built from the primary tag alone, while other
    /// devices may have tagged the recording since. If the record has not changed on the server since then, a plain
    /// save would go through and drop their tags everywhere. The merge unites the lists instead (the base has no
    /// `tags` group, so both sides count as changed). It costs one round trip on each recording's first tag edit.
    ///
    /// A recording's first summary (V8) goes out the same way, for the same reason: the device may have fetched the
    /// record before it knew the field (0.4.3, or before the late-upgrade backfill), so a plain save could replace a
    /// summary another device made first. Meeting the server's copy, the merge keeps the server's (the first to reach
    /// iCloud), unless it is a declined one of the same inputs (`RemoteApplier.keepsLocalSummary`). Unconditional, like
    /// the tags rule; one extra round trip per recording's first summary. That merge is by design, so `handleSent`
    /// shows no problem for it and its follow-up does not move the backoff on.
    ///
    /// A create that goes through means the server had no such record: it was deleted elsewhere, and `handleSent`
    /// lets the delete win, as for `unknownItem`.
    /// A saved voice's first written tag list (V11) goes out the same way as a recording's, for the same reason: a
    /// device that fetched the voice on 0.7.0 holds no list, and its first tag edit must unite with the tags other
    /// devices gave the voice since, not replace them.
    static func forcesCreate(type: SyncRecordType, row: SyncRecordState, sending hashes: [String: String]) -> Bool {
        guard type == .recording || type == .profile, row.systemFields != nil else { return false }
        func first(_ group: String) -> Bool { row.baseHashes[group] == nil && hashes[group] != nil }
        if type == .profile { return first(SyncSchema.Group.tags) }
        return first(SyncSchema.Group.tags) || first(SyncSchema.Group.summary)
    }

    // MARK: Events

    private func ensureEventLoop() {
        guard loopTask == nil else { return }
        let events = transport.events
        let transport = self.transport
        loopTask = Task { [weak self] in
            for await event in events {
                if let self { await self.handle(event) }
                await transport.eventHandled()
            }
        }
    }

    func handle(_ event: SyncEvent) async {
        guard !crashed else { return }
        switch event {
        case .stateUpdate(let data):
            guard running, !ignoreStateUpdates else { return }
            account.engineState = data
            try? context.save()
        case .accountChange(let change):
            await handleAccountChange(change)
        case .fetched(let modifications, let deletions):
            guard running else { return }
            await handleFetched(modifications, deletions)
        case .fetchFinished:
            guard running else { return }
            await handleFetchFinished()
        case .sent(let saved, let deleted, let failures):
            guard running else { return }
            await handleSent(saved, deleted, failures)
        case .shareZonesChanged(let zoneNames):
            guard running else { return }
            sharing?.shareZonesChanged(zoneNames)
        case .zoneDeleted(let reason):
            guard running else { return }
            // Blobs uploaded here whose markers never reached the server, and the upload in flight (its blob may be
            // stored already): captured before the rows go.
            let unsent = reason == .encryptedDataReset ? [] : (audio?.uploadsToAbandon() ?? [])
            stopRunning()
            clearSyncState()
            switch reason {
            case .deleted, .purged:
                pause(.zoneRemoved)
                Task { await self.transport.stop() }
                if !unsent.isEmpty { Task { await self.audio?.abandonUploadsAfterStop(unsent) } }
            case .encryptedDataReset:
                Task {
                    await self.transport.stop()
                    await self.enable()
                }
            }
        }
    }

    private func handleFetched(_ allModifications: [SyncRecord], _ allDeletions: [SyncRecordID]) async {
        log.notice("Fetched \(allModifications.count, privacy: .public) changed and \(allDeletions.count, privacy: .public) deleted records: \(Self.names(allModifications.map(\.id) + allDeletions), privacy: .public)")
        await flushAndEnqueue()
        // Audio markers go to AudioSync before the `sv` check and the applier: the core never sees them, and a
        // marker from a later build never pauses sync (decision 9).
        let modifications = allModifications.filter { $0.id.type != .audio }
        let deletions = allDeletions.filter { $0.type != .audio }
        let markers = allModifications.filter { $0.id.type == .audio }
        let markerDeletions = allDeletions.filter { $0.type == .audio }.map(\.entityID)
        if !markers.isEmpty || !markerDeletions.isEmpty {
            if let audio {
                audio.applyFetched(markers: markers, deleted: markerDeletions)
            } else {
                log.notice("Dropped \(markers.count + markerDeletions.count, privacy: .public) audio markers (no audio sync)")
            }
        }
        if modifications.contains(where: { SyncSchema.recordVersion($0) > SyncSchema.version }) {
            otherDeviceNeedsUpdate = true
            ignoreStateUpdates = true
            stopRunning()
            pause(.needsUpdate)
            Task { await self.transport.stop() }
            return
        }
        var effects = RemoteApplier.Effects()
        beginApplyingRemote()
        defer { endApplyingRemote() }
        do {
            try await applier.applyFetched(modifications: modifications, deletions: deletions, effects: &effects)
        } catch is SyncCrash {
            crash()
            return
        } catch {
            log.error("Applying fetched records failed: \(error.localizedDescription, privacy: .public)")
        }
        if effects.otherModelKey { otherDeviceNeedsUpdate = true }
        fetchTouchedProfiles.formUnion(effects.touchedProfiles)
        await enqueue(effects.saves, effects.deletes)
    }

    private func handleFetchFinished() async {
        var fetched = false
        defer { roundEnded(fetched: fetched, sent: false) }
        beginApplyingRemote()
        do {
            defer { endApplyingRemote() }
            let linked = try applier.finishFetch(touchedProfiles: fetchTouchedProfiles)
            // Chunks already rebuilt the search text of what they touched; links resolved now name new speakers.
            let repair = try InvariantRepair.run(store, touchedRecordings: linked)
            duplicateNames = repair.duplicateNames
            account.lastFetchAt = clock.now
            try context.save()
            fetched = true
            log.notice("Fetch finished")
            onFetchFinished?()
        } catch {
            log.error("Finishing a fetch failed: \(error.localizedDescription, privacy: .public)")
        }
        fetchTouchedProfiles = []
        await flushAndEnqueue()
    }

    private func handleSent(_ allSaved: [SyncRecord], _ allDeleted: [SyncRecordID], _ allFailures: [SendFailure]) async {
        log.notice("Sent \(allSaved.count, privacy: .public) saves and \(allDeleted.count, privacy: .public) deletes, \(allFailures.count, privacy: .public) failed. Saved: \(Self.names(allSaved.map(\.id) + allDeleted), privacy: .public)")
        // `sent` only when a record went through (audio markers included); a result of failures alone is not a send.
        let wentThrough = !allSaved.isEmpty || !allDeleted.isEmpty
        recordsSentCount += allSaved.count + allDeleted.count
        // A result that saved or deleted a recording or an audio marker pumps audio whatever round it falls in: a
        // local change or the engine's own send may land while a check round out of the front is in flight, and its
        // recording's audio must not wait for the front (M06 review). Other results follow the round's rule.
        let touchesAudio = allSaved.contains { $0.id.type == .recording || $0.id.type == .audio }
            || allDeleted.contains { $0.type == .recording || $0.type == .audio }
        defer { roundEnded(fetched: false, sent: wentThrough, pumpsAudio: touchesAudio ? true : nil) }
        await flushAndEnqueue()
        beginApplyingRemote()
        defer { endApplyingRemote() }
        // Audio markers are split out before any generic lookup (their rows share the markers' record names).
        let saved = allSaved.filter { $0.id.type != .audio }
        let deleted = allDeleted.filter { $0.type != .audio }
        let failures = allFailures.filter { $0.recordID.type != .audio }
        var audioEffects = AudioSentEffects()
        if let audio, allSaved.count + allDeleted.count + allFailures.count > saved.count + deleted.count + failures.count {
            audioEffects = audio.handleSent(saved: allSaved.filter { $0.id.type == .audio },
                                            deleted: allDeleted.filter { $0.type == .audio },
                                            failures: allFailures.filter { $0.recordID.type == .audio })
        }
        var effects = RemoteApplier.Effects()
        let projector = self.projector
        let names = saved.map(\.id.recordName) + deleted.map(\.recordName) + failures.map(\.recordID.recordName)
        let rows = (try? detector.stateRows(named: names)) ?? [:]
        var zoneGone = audioEffects.zoneGone && !deletedZoneItself, quotaFull = audioEffects.quotaFull
        var merged = 0, retry = audioEffects.retry, refused: [String] = audioEffects.refused
        // Forced creates (`forcesCreate`) that met the server's copy and go out again: expected on every recording's
        // first tag list or summary, so neither a problem nor a step of the follow-up backoff.
        var forcedMerged = 0
        effects.saves += audioEffects.saves
        effects.deletes += audioEffects.deletes

        for record in saved {
            let name = record.id.recordName
            let sent = inFlight.removeValue(forKey: name) ?? SyncSchema.hashes(record)
            let forced = forcedCreates.remove(name) != nil
            metServer.remove(name)
            guard let row = rows[name] else { continue }
            row.systemFields = record.systemFields
            row.baseHashes = sent
            row.updatedAt = clock.now
            if forced, row.pending == .save, let e = projector.entity(record.id) {
                // A create (`forcesCreate`) went through: the server no longer had the record, so it was deleted on
                // another device. Delete wins, as for `unknownItem`; the record this save created is deleted again.
                store.remoteDelete(e)
                row.pending = .delete
                effects.deletes.append(record.id)
                log.notice("\(record.id.type.rawValue, privacy: .public) \(name, privacy: .public) is gone from the server: deleted here")
                continue
            }
            switch row.pending {
            case .delete:
                effects.deletes.append(record.id)
            case .parkedDelete:
                break
            case .none, .save:
                guard let e = projector.entity(record.id) else { continue }   // deleted meanwhile: the detector sends it
                guard e.isSyncable else { continue }                              // frozen: re-checked when ready
                if RecordProjector.hashes(e, unresolved: row.unresolvedLinks) != sent {
                    row.pending = .save
                    effects.saves.append(record.id)
                } else {
                    row.pending = .none
                }
            }
        }
        for id in deleted {
            inFlight.removeValue(forKey: id.recordName)
            guard let row = rows[id.recordName] else { continue }
            if projector.entity(id) == nil {
                context.delete(row)
            } else {
                // The entity exists again here: the server no longer has it, so it is new to the server.
                row.systemFields = nil
                row.baseHashes = [:]
                row.pending = .save
                effects.saves.append(id)
            }
        }
        for failure in failures {
            let id = failure.recordID
            let forced = forcedCreates.remove(id.recordName) != nil
            if forced, case .serverRecordChanged = failure { metServer.insert(id.recordName) }
            switch failure {
            case .serverRecordChanged(let server):
                inFlight.removeValue(forKey: id.recordName)
                applier.merge(server: server, state: rows[id.recordName], effects: &effects)
                let again = rows[id.recordName]?.pending == .save
                if again { if forced { forcedMerged += 1 } else { merged += 1 } }
                log.notice("\(id.type.rawValue, privacy: .public) \(id.logName, privacy: .public) changed on the server: merged\(again ? ", sending again" : "", privacy: .public)")
            case .unknownItem:
                // The server no longer has it: delete wins.
                inFlight.removeValue(forKey: id.recordName)
                applier.applyDeletion(id, state: rows[id.recordName], effects: &effects)
                log.notice("\(id.type.rawValue, privacy: .public) \(id.logName, privacy: .public) is gone from the server: deleted here")
            case .zoneNotFound:
                log.error("\(id.type.rawValue, privacy: .public) \(id.logName, privacy: .public): zone not found\(self.deletedZoneItself ? " (deleted here)" : "", privacy: .public)")
                if !deletedZoneItself { zoneGone = true }
            case .quotaExceeded:
                log.error("\(id.type.rawValue, privacy: .public) \(id.logName, privacy: .public): iCloud quota exceeded")
                quotaFull = true
            case .retryable:
                // Queued again here: the engine is not relied on to keep it, and the follow-up sends it.
                inFlight.removeValue(forKey: id.recordName)
                retry += 1
                if let row = rows[id.recordName] {
                    switch row.pending {
                    case .save: effects.saves.append(id)
                    case .delete: effects.deletes.append(id)
                    case .none, .parkedDelete: break
                    }
                }
                log.error("\(id.type.rawValue, privacy: .public) \(id.logName, privacy: .public): not saved, will retry")
            case .permanent(_, let message):
                inFlight.removeValue(forKey: id.recordName)
                refused.append(message)
                log.error("\(id.type.rawValue, privacy: .public) \(id.logName, privacy: .public) was refused: \(message, privacy: .public)")
                if let row = rows[id.recordName], row.pending == .save { row.pending = .none }
            }
        }
        if !allSaved.isEmpty || !allDeleted.isEmpty { account.lastSendAt = clock.now }
        applier.refreshSearchText(effects.touchedRecordings)
        do {
            try fault?(.beforeSendResultSave)
        } catch {
            crash()
            return
        }
        try? context.save()
        if zoneGone {
            // Blobs uploaded here whose markers never reached the server, and the upload in flight (its blob may be
            // stored already): captured before the rows go.
            let unsent = audio?.uploadsToAbandon() ?? []
            stopRunning()
            clearSyncState()
            pause(.zoneRemoved)
            Task { await self.transport.stop() }
            if !unsent.isEmpty { Task { await self.audio?.abandonUploadsAfterStop(unsent) } }
            return
        }
        await enqueue(effects.saves, effects.deletes)
        if quotaFull { pause(.quotaFull); return }
        if let message = Self.sendProblem(merged: merged, retry: retry, refused: refused) { noteProblem(message) }
        if merged > 0 || retry > 0 {
            scheduleFollowUp()
        } else if forcedMerged > 0 {
            scheduleFollowUp(backingOff: false)
        } else if allFailures.isEmpty, pendingCount() == 0 {
            // An automatic send by the engine drained everything: the status line says so.
            switch status {
            case .syncing, .joining: status = .idle(lastSync: account.lastSendAt)
            default: break
            }
        }
    }

    /// The status line's wording for records a send did not save. Counts and error codes only.
    static func sendProblem(merged: Int, retry: Int, refused: [String]) -> String? {
        func items(_ n: Int) -> String { "\(n) \(n == 1 ? "item" : "items")" }
        var parts: [String] = []
        if merged > 0 { parts.append("\(items(merged)) changed on another device (merged, sending again)") }
        if retry > 0 { parts.append("\(items(retry)) not saved (retrying)") }
        if let first = refused.first { parts.append("\(items(refused.count)) refused (\(first))") }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    /// Record names for the log, capped so a large batch stays one readable line. Record names hold only a type and
    /// a UUID, never a name or text; a dictation word's UUID is derived from the word, so it is redacted
    /// (`SyncRecordID.logName`).
    static func names(_ ids: [SyncRecordID], limit: Int = 40) -> String {
        let shown = ids.prefix(limit).map(\.logName).joined(separator: " ")
        return ids.count > limit ? shown + " … (+\(ids.count - limit))" : shown
    }

    /// A pause that only the user can end (`resolveAccountChange`, `resolveMassDelete`, or turning the switch on again).
    /// Signing out and in never clears it: otherwise a sign-in would resume and upload without consent.
    private static func needsTheUser(_ reason: SyncPauseReason?) -> Bool {
        reason == .zoneRemoved || reason == .accountChanged || reason == .massDelete
    }

    private func handleAccountChange(_ change: AccountChange) async {
        switch change {
        case .signOut:
            guard settings.syncEnabled else { return }
            stopRunning()
            if let reason = account.pausedReason, Self.needsTheUser(reason) {
                status = .paused(reason)
            } else {
                pause(.noAccount)
            }
            Task { await self.transport.stop() }
        case .signIn(let hash), .switchAccounts(let hash):
            guard settings.syncEnabled else { return }
            let reason = account.pausedReason
            // Back on the account this library syncs with: an account-change pause ends; any other such pause stays.
            if Self.needsTheUser(reason), !(reason == .accountChanged && account.accountHash == hash) { return }
            if let stored = account.accountHash, stored != hash {
                stopRunning()
                pause(.accountChanged)
                Task { await self.transport.stop() }
            } else if !running {
                account.pausedReason = nil
                status = .idle(lastSync: account.lastSendAt)
                Task { await self.start() }
            }
        }
    }

    /// A simulated crash: everything unsaved is lost, and this coordinator does nothing more (tests relaunch).
    private func crash() {
        crashed = true
        stopRunning()
        context.rollback()
        Task { await self.transport.stop() }
    }

    // MARK: Account row

    var account: SyncAccountState { Self.accountRow(context, create: true)! }

    static func accountRow(_ context: ModelContext, create: Bool) -> SyncAccountState? {
        var d = FetchDescriptor<SyncAccountState>(predicate: #Predicate { $0.key == "default" })
        d.fetchLimit = 1
        if let row = try? context.fetch(d).first { return row }
        guard create else { return nil }
        let row = SyncAccountState()
        context.insert(row)
        return row
    }
}
