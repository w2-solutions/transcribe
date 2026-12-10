import Foundation
import TranscribeCore

/// What the kept answer for a model server's app says (`model-providers.md` D23): ask once, open it when a job needs
/// it, or never.
public enum ServerAppAnswer: String, Sendable, Equatable, CaseIterable {
    case ask, open, never
}

/// One row's failures for one recording (D13): the backoff is per (recording, row).
struct RowFailureKey: Hashable, Sendable {
    let recordingID: UUID
    let row: RowRef
}

/// A failure the view shows, and when it happened (the newest of a recording's wins).
struct RowFailure: Equatable, Sendable {
    let failure: SummaryFailure
    let at: Date
    /// The model was not available (`LanguageError.unavailable`): cleared as soon as the row turns ready again.
    let unavailable: Bool
}

/// A row of this device that declined a recording's inputs in this run (D15).
struct DeclinedRow: Hashable, Sendable {
    let recordingID: UUID
    /// The inputs and the instructions it declined under (`SummaryPlanner.declineKey`).
    let inputsHash: String
    let row: RowRef
}

/// The route of each recording (`model-providers.md` §3, §4): the chooser's input built on the main actor from the
/// list, this device's rows and this run's memory, with no side effects (a status read builds it too).
extension SummaryJobs {
    /// What every recording's route reads that does not depend on the recording: built once per pass or status read.
    struct RouteContext {
        let list: EffectiveList
        let selfID: UUID
        let selfAuto: Bool
        let ownReady: Set<RowRef>
        let ownIdentity: [RowRef: ModelChooser.Identity]
        let openable: Set<RowRef>
        /// The current summary instructions (`SummaryPrompts.promptID`, nil for the default).
        let promptID: String?
        let now: Date

        /// Another device has a row that is available now (rule 5, for a recording made now): a remote change came
        /// from a device that can remake, so a remake waits the remote delay.
        var otherReadyDevice: Bool {
            list.rows.contains { !$0.isThisDevice && ModelChooser.isAvailable($0, createdAt: now, now: now) }
        }

        /// Another device has a row available for a recording made at `createdAt` (D30: the job is reported).
        func othersAvailable(createdAt: Date) -> Bool {
            list.rows.contains { !$0.isThisDevice && ModelChooser.isAvailable($0, createdAt: createdAt, now: now) }
        }
    }

    func routeContext(now: Date) -> RouteContext {
        RouteContext(list: ranking.effective, selfID: ranking.selfID, selfAuto: settings.autoSummaries,
                     ownReady: ranking.ownReady, ownIdentity: ranking.ownIdentity(),
                     openable: ranking.openable(with: opener),
                     promptID: SummaryPrompts.promptID(ranking.promptText), now: now)
    }

    /// This recording's row backoffs that still last.
    func rowBackoff(of id: UUID, now: Date) -> [RowRef: Date] {
        var out: [RowRef: Date] = [:]
        for (key, until) in retryAt where key.recordingID == id && until > now { out[key.row] = until }
        return out
    }

    /// Which summary is due for a recording: its kind and the stored summary it would replace. A first summary, each
    /// remake and each retry by another model are episodes of their own, so the wait for a higher row (D10) and the
    /// hand-over (D9) count from when this device first saw that one.
    func dueEpisode(_ r: Recording, entry: SummaryHashCache.Entry) -> String {
        let stored = r.storedSummary
        let kind = SummaryPlanner.pendingKind(stored: stored, currentHash: entry.hash, changeSeen: hashes.change(r.id) != nil)
        let by = stored.summary?.by
        return "\(kind.map { String(describing: $0) } ?? "-")|\(by?.device.uuidString ?? "-")|\(by?.madeAt ?? 0)"
    }

    /// When this device first had the recording ready and settled with this summary due, nil before that.
    func firstSeenHere(_ id: UUID, episode: String) -> Date? {
        firstSeenEpisode[id] == episode ? firstSeen[id] : nil
    }

    /// The chooser's input for a recording. `automatic: false` is a request by hand (D11): no decliner, no declines of
    /// this run, no backoff.
    func chooserInput(_ r: Recording, entry: SummaryHashCache.Entry, context c: RouteContext, automatic: Bool = true)
        -> ModelChooser.Input {
        let now = c.now
        let changeSeen = hashes.change(r.id) != nil
        let stored = r.storedSummary
        let dueAt: Date
        switch SummaryPlanner.pendingKind(stored: stored, currentHash: entry.hash, changeSeen: changeSeen) {
        case .first?, nil:
            dueAt = r.createdAt.addingTimeInterval(max(0, r.duration))
        case .remake?:
            dueAt = SummaryPlanner.remakeAt(change: hashes.change(r.id), launchedAt: launchedAt,
                                            otherReadyDevice: c.otherReadyDevice)
        case .retryDeclined?:
            dueAt = stored.summary?.by.madeAtDate ?? now
        }
        let declined = automatic
            ? Set(declinedRows.filter {
                $0.recordingID == r.id && $0.inputsHash == SummaryPlanner.declineKey(entry.hash, promptID: c.promptID)
            }.map(\.row)) : []
        return ModelChooser.Input(
            list: c.list, selfID: c.selfID, selfAuto: c.selfAuto, ownReady: c.ownReady, ownIdentity: c.ownIdentity,
            openable: automatic ? c.openable : [], rowBackoff: automatic ? rowBackoff(of: r.id, now: now) : [:],
            declinedBy: declined,
            decliner: automatic ? SummaryPlanner.decliner(stored: stored, currentHash: entry.hash, changeSeen: changeSeen,
                                                          promptID: c.promptID)
                : nil,
            opening: automatic ? heldRows(now: now) : [:], recordingID: r.id, dueAt: dueAt,
            firstSeenHere: firstSeenHere(r.id, episode: dueEpisode(r, entry: entry)) ?? now, createdAt: r.createdAt,
            automatic: automatic, now: now)
    }

    /// The planner's facts for a recording, with the chooser's result they were built from. `gates: false` reads
    /// settled and backfill as passed (the loop asks them only for a recording that would otherwise run, since
    /// `isSettled` reads state rows).
    func facts(_ r: Recording, entry: SummaryHashCache.Entry, context c: RouteContext, now: Date,
               gates: Bool) -> (facts: SummaryPlanner.Facts, result: ModelChooser.Result) {
        let result = ModelChooser.choose(chooserInput(r, entry: entry, context: c))
        var identity: ModelChooser.Identity?
        if case .run(let row, _) = result.choice {
            identity = c.ownIdentity[row] ?? c.list.rows.first { $0.ref == row }?.identity
        }
        let facts = SummaryPlanner.Facts(
            ready: r.stage == .ready, eligibility: eligibility(r, entry), stored: r.storedSummary,
            currentHash: entry.hash, declinedHere: r.summaryDeclinedHere, route: result.choice,
            routeIdentity: identity,
            settled: gates ? (sync?.isSettled(recordingID: r.id) ?? true) : true,
            awaitsBackfill: gates ? (sync?.awaitsBackfill ?? false) : false,
            createdAt: r.createdAt, duration: r.duration, otherReadyDevice: c.otherReadyDevice,
            platform: platform, opened: opened.contains(r.id), inputChange: hashes.change(r.id),
            launchedAt: launchedAt, retryAt: jobBackoff[r.id], promptID: c.promptID, now: now)
        return (facts, result)
    }

    // MARK: Backoffs

    /// One row failed on a recording (D13): its backoff grows, and the view shows the failure while it lasts.
    func noteFailure(_ id: UUID, row: RowRef, _ error: LanguageError) {
        let key = RowFailureKey(recordingID: id, row: row)
        let n = (failures[key] ?? 0) + 1
        let now = clock.now
        failures[key] = n
        retryAt[key] = SummaryPolicy.retryAt(failures: n, error: error, now: now)
        var unavailable = false
        if case .unavailable = error { unavailable = true }
        lastFailure[key] = RowFailure(failure: SummaryPolicy.failure(for: error), at: now, unavailable: unavailable)
        revision += 1
    }

    /// D14: the row answered `busy`. The job waits `SummaryPolicy.busyBackoff` and then the same row runs again: the
    /// wait is the job's, not the row's, or the chooser would pass the row over and the plan would move on. No failure
    /// is shown and no step of the backoff is used.
    func noteBusy(_ id: UUID) {
        jobBackoff[id] = max(jobBackoff[id] ?? .distantPast, clock.now.addingTimeInterval(SummaryPolicy.busyBackoff))
        revision += 1
    }

    /// D14: a store error while saving, or no device id yet: the job waits, naming no row.
    func noteJobFailure(_ id: UUID, _ error: LanguageError) {
        let n = (jobFailures[id] ?? 0) + 1
        let now = clock.now
        jobFailures[id] = n
        jobBackoff[id] = SummaryPolicy.retryAt(failures: n, error: error, now: now)
        jobFailure[id] = RowFailure(failure: SummaryPolicy.failure(for: error), at: now, unavailable: false)
        revision += 1
    }

    /// Every backoff of the recording, its rows' and the job's (a summary was written, or Summarise by hand).
    func clearBackoffs(of id: UUID) {
        for key in retryAt.keys where key.recordingID == id { retryAt[key] = nil }
        for key in failures.keys where key.recordingID == id { failures[key] = nil }
        for key in lastFailure.keys where key.recordingID == id { lastFailure[key] = nil }
        jobBackoff[id] = nil
        jobFailures[id] = nil
        jobFailure[id] = nil
    }

    // MARK: Opening a server's app (D23)

    /// Acted on only while the next job is picked (`nextJob`), never when a view reads a status: the answer kept for
    /// the row's server app says what happens. Returns whether the app was opened (the row is then held).
    @discardableResult
    func actOnWantsServer(_ row: RowRef) -> Bool {
        guard let local = providers.local, let kind = local.serverKind(of: row.key) else { return false }
        let now = clock.now
        switch serverAppAnswer(kind) {
        case .never:
            return false
        case .ask:
            // Asked once per app kind in a run, one question at a time, and only while Transcribe is the active app
            // and nothing is being recorded or dictated; the answer is kept per Mac (`answerServerAppQuestion`).
            guard serverAppQuestion == nil, !askedServerApps.contains(kind), appIsActive, isInFront(),
                  captureOwner() == nil else { return false }
            askedServerApps.insert(kind)
            serverAppQuestion = kind
            revision += 1
            return false
        case .open:
            if let last = openedApp[kind], now.timeIntervalSince(last) < Self.reopenAfter { return false }
            openedApp[kind] = now
            opener?.open(kind)
            local.lookNow(kind)
            opening[row] = now.addingTimeInterval(SummaryPolicy.openingHold)
            revision += 1
            return true
        }
    }

    /// The user answered "Open {App} when Transcribe needs it?" (D23): the answer is kept for that app kind on this
    /// Mac (`settings.serverApps`, never synced) and the question goes. With "Open When Needed" the next pass opens
    /// the app if a job still needs it.
    public func answerServerAppQuestion(_ answer: ServerAppAnswer) {
        guard let kind = serverAppQuestion else { return }
        settings.serverApps[kind.rawValue] = answer.rawValue
        serverAppQuestion = nil
        revision += 1
        pump()
    }

    /// Settings' "Open {App}" (a row's button, or the Add Model item): the user asked, so the app is opened now, without
    /// waiting out `reopenAfter`, and its servers are looked at at once. Nothing without an opener.
    public func openServerApp(_ kind: ServerKind) {
        guard let opener else { return }
        openedApp[kind] = clock.now
        opener.open(kind)
        providers.local?.lookNow(kind)
        revision += 1
    }

    /// A row menu's "Open {App} When Needed" (D23): on keeps "open when needed" for that app on this Mac, off keeps
    /// "don't open" (never synced). A waiting question about that app goes.
    public func setOpensWhenNeeded(_ kind: ServerKind, _ on: Bool) {
        settings.serverApps[kind.rawValue] = (on ? ServerAppAnswer.open : .never).rawValue
        if serverAppQuestion == kind { serverAppQuestion = nil }
        revision += 1
        pump()
    }

    /// D23: a server's app is opened at most this often.
    static let reopenAfter: TimeInterval = 10 * 60
}
