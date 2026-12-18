import Foundation
import TranscribeCore

/// Which row of the model list makes a recording's summary (`model-providers.md`, blueprint §3). Pure: no store, no
/// clock, no actor, only plain values. Whoever calls it (the summary jobs, on the main actor) gathers the input first.
///
/// By hand (Summarise Again, Make Summary; D11) only this device's rows count: the first one that is ready, with no
/// wait, no job hold and no backoff. An automatic job:
///
/// 1. holds while another fresh device that is not away reports a job on this recording started under 60 min ago
///    (D30, `.working`);
/// 2. walks the list from the top, skipping keys that can't be chosen, rows of other devices not seen for 30 days, and
///    rows with the identity of the model that declined (D15);
/// 3. runs the first of this device's rows that is runnable, with a plan of the later runnable rows of this device,
///    stopping before the first row of another device that would be waited for (D16);
/// 4. waits for an available row on another device until its hand-over deadline (D9, `.elsewhere`; never for another
///    device's Claude row while this device can run the same model, `ModelList.groupKey`), for a row whose
///    server app is being opened (D23), or, with a custom wait, for any row above that is not ready (D10);
/// 5. otherwise ends with the earliest backoff of this device's rows, or `.noModel`.
///
/// `wantsServer` is the first of this device's rows passed over because its server is not running while its app could
/// be opened; the jobs act on it only when they pick the next job, never when a view reads a status.
public enum ModelChooser {
    /// What a row writes in a summary's `by` (`by.provider`, `by.model`): the identity "retry once by another model"
    /// compares (D15), so a row with the decliner's model is skipped on every device.
    public struct Identity: Hashable, Sendable {
        public var provider: String
        public var model: String
        public init(provider: String, model: String) { self.provider = provider; self.model = model }
    }

    public struct Input: Sendable {
        /// The effective list (already filtered for sync off, D7).
        public var list: EffectiveList
        public var selfID: UUID
        /// Automatic summaries are on here (`settings.autoSummaries`).
        public var selfAuto: Bool
        /// This device's rows that are ready now (from `LanguageProviders.ownRows()`, on the main actor).
        public var ownReady: Set<RowRef>
        /// What this device's rows write in `by`, from the providers (it wins over the stored report's).
        public var ownIdentity: [RowRef: Identity]
        /// This device's local rows whose server is not running while its app is installed and not running (D23).
        public var openable: Set<RowRef>
        /// This recording's failures per row: the row is not tried before the date (D13).
        public var rowBackoff: [RowRef: Date]
        /// This device's rows that declined these inputs in this run (D15).
        public var declinedBy: Set<RowRef>
        /// The model that declined, set only when the stored summary is a decline that is not stale (D15).
        public var decliner: Identity?
        /// Rows whose server app is being opened, held until the date (D23).
        public var opening: [RowRef: Date]
        public var recordingID: UUID
        /// When the summary became due: for a first summary the recording's end, for a remake its `remakeAt`, for a
        /// retry the stored summary's `by.madeAtDate`.
        public var dueAt: Date
        /// When this device first had the recording ready and settled, this run (in memory).
        public var firstSeenHere: Date
        /// When the recording was made (D12).
        public var createdAt: Date
        /// An automatic job (false: by hand, D11).
        public var automatic: Bool
        public var now: Date

        public init(list: EffectiveList, selfID: UUID, selfAuto: Bool, ownReady: Set<RowRef>,
                    ownIdentity: [RowRef: Identity] = [:], openable: Set<RowRef> = [], rowBackoff: [RowRef: Date] = [:],
                    declinedBy: Set<RowRef> = [], decliner: Identity? = nil, opening: [RowRef: Date] = [:],
                    recordingID: UUID, dueAt: Date, firstSeenHere: Date, createdAt: Date, automatic: Bool, now: Date) {
            self.list = list; self.selfID = selfID; self.selfAuto = selfAuto; self.ownReady = ownReady
            self.ownIdentity = ownIdentity; self.openable = openable; self.rowBackoff = rowBackoff
            self.declinedBy = declinedBy; self.decliner = decliner; self.opening = opening
            self.recordingID = recordingID; self.dueAt = dueAt; self.firstSeenHere = firstSeenHere
            self.createdAt = createdAt; self.automatic = automatic; self.now = now
        }
    }

    public enum Choice: Sendable, Equatable {
        /// Run on this device's row; the plan starts with the row (D16).
        case run(RowRef, plan: [RowRef])
        /// An available row on another device has until then to deliver (D9).
        case elsewhere(RowRef, until: Date)
        /// Another device reports a job on this recording (D30).
        case working(device: UUID, until: Date)
        /// A higher row is waited for: its server app is being opened (D23), or the custom wait runs (D10).
        case waitForHigher(RowRef, until: Date)
        /// Every row that could run is backed off after failures.
        case backoff(until: Date)
        case noModel
    }

    public struct Result: Sendable, Equatable {
        public var choice: Choice
        /// The first of this device's rows passed over because its server is not running while its app could be
        /// opened (D23). Returned with whatever choice was reached.
        public var wantsServer: RowRef?
        public init(choice: Choice, wantsServer: RowRef? = nil) { self.choice = choice; self.wantsServer = wantsServer }
    }

    /// D8: another device's row counts as seen for this long after its device's `activeAt`.
    public static let freshFor = SummaryPolicy.freshFor
    /// D9: how long an available row on another device gets to deliver.
    public static let handOverAfter = SummaryPolicy.handOverAfter
    /// D9: the extra time per place of the own row this device would run.
    public static let staggerStep = SummaryPolicy.staggerStep
    /// D9: at most this many steps.
    public static let maxStaggerSteps = 10
    /// D30: another device's job report holds the others this long at most.
    public static let jobHold = SummaryPolicy.jobHold
    /// D23: a row whose server app is being opened is waited for this long.
    public static let openingHold = SummaryPolicy.openingHold
    /// Rule 3: rows of a device not seen for this long are passed over.
    public static let notSeenFor: TimeInterval = 30 * 24 * 3600

    public static func choose(_ i: Input) -> Result {
        let now = i.now
        func clamp(_ d: Date) -> Date { min(d, now) }
        func isOwn(_ r: ListedRow) -> Bool { r.ref.device == i.selfID }
        func identity(_ r: ListedRow) -> Identity? { isOwn(r) ? (i.ownIdentity[r.ref] ?? r.identity) : r.identity }
        func isDecliner(_ r: ListedRow) -> Bool { i.decliner != nil && identity(r) == i.decliner }
        func backedOff(_ r: ListedRow) -> Bool { i.rowBackoff[r.ref].map { $0 > now } ?? false }
        /// This device's row, choosable, ready, not declined here, not the decliner's model, and (unless by hand) not
        /// backed off.
        func runnable(_ r: ListedRow, ignoringBackoff: Bool = false) -> Bool {
            isOwn(r) && r.ref.key.isChoosable && i.ownReady.contains(r.ref) && !i.declinedBy.contains(r.ref)
                && (ignoringBackoff || !backedOff(r)) && !isDecliner(r)
        }
        let rows = i.list.rows

        // 1. By hand: this device's rows only.
        if !i.automatic {
            let own = rows.filter { runnable($0, ignoringBackoff: true) }
            guard let first = own.first else { return Result(choice: .noModel) }
            return Result(choice: .run(first.ref, plan: own.map(\.ref)))
        }

        // 2. Another device is working on it.
        for d in i.list.devices where d.id != i.selfID {
            guard let job = d.report?.job, job.r == i.recordingID, !d.away else { continue }
            let seen = clamp(d.activeAt)
            let started = Date(timeIntervalSince1970: TimeInterval(job.s))
            guard now.timeIntervalSince(seen) <= freshFor, now.timeIntervalSince(started) < jobHold else { continue }
            return Result(choice: .working(device: d.id, until: min(seen + freshFor, started + jobHold)))
        }

        // 3. The walk.
        let ownIndex = rows.firstIndex { runnable($0) }
        let stagger = staggerStep * Double(min(ownIndex ?? 0, maxStaggerSteps))
        let waitEnd = min(clamp(i.dueAt), i.firstSeenHere).addingTimeInterval(TimeInterval(i.list.waitMinutes) * 60)
        let waiting = i.list.waitMinutes > 0 && now < waitEnd

        func passedOver(_ r: ListedRow) -> Bool {
            // This device is running, so its own `activeAt` never makes its rows look gone.
            !r.ref.key.isChoosable || (!isOwn(r) && now.timeIntervalSince(clamp(r.device.activeAt)) > notSeenFor)
                || isDecliner(r)
        }
        /// Rule 5: a row on another device is available.
        func available(_ r: ListedRow) -> Bool { isAvailable(r, createdAt: i.createdAt, now: now) }
        /// Rule 5: until when an available row on another device is waited for; nil when it is not available or did
        /// not deliver in time.
        func elsewhereUntil(_ r: ListedRow) -> Date? {
            guard available(r) else { return nil }
            let deadline = handOverDeadline(dueAt: i.dueAt, firstSeenHere: i.firstSeenHere,
                                            readySince: r.readySince ?? r.device.activeAt, stagger: stagger, now: now)
            guard now < deadline else { return nil }
            return min(deadline, clamp(r.device.activeAt) + freshFor)
        }

        /// Another device's row of a group (a Claude model, `ModelList.groupKey`) whose model this device can run now:
        /// the model runs at Anthropic whichever device asks, so this device runs it itself rather than hand it over.
        func ownTwin(_ r: ListedRow) -> Bool {
            guard !isOwn(r), i.selfAuto, let g = ModelList.groupKey(r.ref.key) else { return false }
            return rows.contains { isOwn($0) && $0.ref.key == g && runnable($0) }
        }

        var earliestBackoff: Date?
        var wantsServer: RowRef?
        for (index, r) in rows.enumerated() where !passedOver(r) {
            if isOwn(r) {
                // 4. A row on this device.
                guard i.selfAuto else { continue }
                if runnable(r) {
                    var plan = [r.ref]
                    for later in rows[(index + 1)...] where !passedOver(later) {
                        if isOwn(later) {
                            if runnable(later) { plan.append(later.ref) }
                        } else if !ownTwin(later), elsewhereUntil(later) != nil {
                            break
                        }
                    }
                    return Result(choice: .run(r.ref, plan: plan), wantsServer: wantsServer)
                }
                if let until = i.rowBackoff[r.ref], until > now {
                    earliestBackoff = min(earliestBackoff ?? until, until)
                    continue
                }
                // A row that declined these inputs is not waited for.
                if i.declinedBy.contains(r.ref) { continue }
                if let until = i.opening[r.ref], until > now {
                    return Result(choice: .waitForHigher(r.ref, until: until), wantsServer: wantsServer)
                }
                if i.openable.contains(r.ref), wantsServer == nil { wantsServer = r.ref }
                if waiting { return Result(choice: .waitForHigher(r.ref, until: waitEnd), wantsServer: wantsServer) }
                continue
            }
            // 5. A row on another device: waited for until its deadline, then passed over. A group's row this device
            // can run too is not waited for: this device's row of it comes next and runs.
            if ownTwin(r) { continue }
            if let until = elsewhereUntil(r) {
                return Result(choice: .elsewhere(r.ref, until: until), wantsServer: wantsServer)
            }
            if available(r) { continue }
            // 6. Not available: only the custom wait holds for it.
            if waiting { return Result(choice: .waitForHigher(r.ref, until: waitEnd), wantsServer: wantsServer) }
        }
        // 7.
        if let earliestBackoff { return Result(choice: .backoff(until: earliestBackoff), wantsServer: wantsServer) }
        return Result(choice: .noModel, wantsServer: wantsServer)
    }

    /// Rule 5: a row on another device is available for a recording made at `createdAt`: its device is not away, the
    /// row is ready, automatic summaries are on there, the device was seen in the last `freshFor`, and a handheld's row
    /// is not asked for a recording older than its 30-day window (D12).
    public static func isAvailable(_ r: ListedRow, createdAt: Date, now: Date) -> Bool {
        let d = r.device
        guard !d.away, r.status == .ready, d.auto,
              now.timeIntervalSince(min(d.activeAt, now)) <= freshFor else { return false }
        return !(d.platform != .mac && now.timeIntervalSince(createdAt) > SummaryPolicy.handheldWindow)
    }

    /// D9: `max(clamp(dueAt), firstSeenHere, clamp(readySince)) + handOverAfter + stagger`, where `readySince` is the
    /// row's ready-since, or its device's `activeAt` when it reported none.
    static func handOverDeadline(dueAt: Date, firstSeenHere: Date, readySince: Date, stagger: TimeInterval,
                                 now: Date) -> Date {
        max(min(dueAt, now), firstSeenHere, min(readySince, now)).addingTimeInterval(handOverAfter + stagger)
    }
}
