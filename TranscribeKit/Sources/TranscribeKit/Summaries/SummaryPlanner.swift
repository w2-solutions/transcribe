import Foundation
import TranscribeCore

/// What the summary jobs do about one recording (`summaries-engine.md` "Planner", `model-providers.md` §3). Pure: every
/// fact is passed in, the chooser's route included.
///
/// - Not ready, no speech or too short: nothing.
/// - A newer or unreadable summary: nothing (never replaced automatically).
/// - A current ready summary: nothing.
/// - A current declined summary: nothing, except the retry once by another model: `summaryDeclinedHere` is not the
///   current inputs hash (with the current summary instructions, `declineKey`), and the route runs a row whose
///   identity (`by.provider`, `by.model`) differs from the decliner's (the chooser already passes over rows with the
///   decliner's identity, D15), or waits out this device's backoff or a higher row before it can. A decline made
///   under other summary instructions (`by.prompt` is not the current `promptID`: the user's own instructions may have
///   caused it) may be retried by any model, the decliner's too, once per device and instructions.
/// - A stale summary (ready or declined) is remade; no summary at all is made.
/// - Then, in order: a route with no model waits (`notReadyHere`); the recording must be settled with iCloud; while
///   sync runs, the run's first late-upgrade backfill attempt must have ended; on the iPhone and iPad an unopened
///   recording older than 30 days waits for its transcript to be opened; a store error's job backoff and the route's
///   row backoffs are waited out; an available row on another device, or another device's job, is waited for until its
///   hand-over time (`handoff`); a higher row is waited for (`higherRow`: its server app is being opened, or the custom
///   wait); a remake waits 120 s after a local input change, 10 minutes after a remote one (120 s when no other device
///   has an available row), or 120 s after launch when found stale then.
public enum SummaryPlanner {
    /// The job a recording gets.
    public enum Kind: Sendable, Equatable {
        /// Its first summary.
        case first
        /// A summary made again: the stored one is stale.
        case remake
        /// The retry once by another model of a current declined summary.
        case retryDeclined
    }

    /// Why a job does not run yet.
    public enum Wait: Sendable, Equatable {
        /// No row of the list can make it now (the status shows why).
        case notReadyHere
        /// Speakers, profiles or the record itself have not all reached iCloud or arrived.
        case unsettled
        /// The run's first late-upgrade backfill has not been tried yet.
        case backfill
        /// iPhone and iPad: older than 30 days and not opened.
        case outsideWindow
        /// A transient failure's backoff (of every row that could run, or of the job after a store error).
        case backoff(until: Date)
        /// An available row on another device, or another device that reports working on it, has until then.
        case handoff(until: Date)
        /// A higher row is waited for: its server app is being opened, or the custom wait runs.
        case higherRow(until: Date)
        /// A remake waits for the inputs to stop changing.
        case remake(at: Date)

        /// When the wait ends by the clock alone, for the wake task.
        public var until: Date? {
            switch self {
            case .backoff(let d), .handoff(let d), .higherRow(let d), .remake(let d): d
            case .notReadyHere, .unsettled, .backfill, .outsideWindow: nil
            }
        }
    }

    public enum Decision: Sendable, Equatable {
        case nothing
        case run(Kind)
        case wait(Kind, Wait)
    }

    /// A change of a recording's summary inputs this run saw, and where it came from.
    public struct InputChange: Sendable, Equatable {
        public enum Origin: Sendable, Equatable { case local, remote }
        public var origin: Origin
        public var at: Date
        public init(origin: Origin, at: Date) { self.origin = origin; self.at = at }
    }

    /// Everything the decision reads about one recording and this device.
    public struct Facts: Sendable, Equatable {
        public var ready: Bool
        public var eligibility: SummaryEligibility
        public var stored: StoredSummary
        public var currentHash: String
        /// `summaryDeclinedHere`: `declineKey` of the inputs and the instructions this device last declined.
        public var declinedHere: String?
        /// The current summary instructions (`SummaryPrompts.promptID`, nil for the default).
        public var promptID: String?
        /// The chooser's route for this recording (`ModelChooser.choose`).
        public var route: ModelChooser.Choice
        /// What the route's `.run` row writes in `by` (nil for any other route, or when unknown).
        public var routeIdentity: ModelChooser.Identity?
        /// `SyncCoordinator.isSettled(recordingID:)` (true without sync).
        public var settled: Bool
        /// `SyncCoordinator.awaitsBackfill` (false without sync).
        public var awaitsBackfill: Bool
        public var createdAt: Date
        public var duration: TimeInterval
        /// Another counted device has an available row. Without one, a remote input change came from a device that
        /// cannot remake, so the remake waits only the local delay.
        public var otherReadyDevice: Bool
        public var platform: DevicePlatform
        /// The transcript was opened in this run.
        public var opened: Bool
        /// The last input change seen in this run, if any.
        public var inputChange: InputChange?
        /// When this run's jobs started (the launch).
        public var launchedAt: Date
        /// The job's backoff after a store error (D14): it names no row.
        public var retryAt: Date?
        public var now: Date

        public init(ready: Bool = true, eligibility: SummaryEligibility = .eligible, stored: StoredSummary = .none,
                    currentHash: String, declinedHere: String? = nil, route: ModelChooser.Choice,
                    routeIdentity: ModelChooser.Identity? = nil, settled: Bool = true, awaitsBackfill: Bool = false,
                    createdAt: Date, duration: TimeInterval = 60, otherReadyDevice: Bool = true,
                    platform: DevicePlatform = .mac, opened: Bool = false, inputChange: InputChange? = nil,
                    launchedAt: Date, retryAt: Date? = nil, promptID: String? = nil, now: Date) {
            self.ready = ready; self.eligibility = eligibility; self.stored = stored; self.currentHash = currentHash
            self.declinedHere = declinedHere; self.route = route; self.routeIdentity = routeIdentity
            self.settled = settled; self.awaitsBackfill = awaitsBackfill; self.createdAt = createdAt
            self.duration = duration; self.otherReadyDevice = otherReadyDevice
            self.platform = platform; self.opened = opened; self.inputChange = inputChange
            self.launchedAt = launchedAt; self.retryAt = retryAt; self.promptID = promptID; self.now = now
        }
    }

    /// The job a recording would get by its stored summary alone, before the route is known (nil: none). A current
    /// declined summary gives `.retryDeclined`, which `decide` keeps only when the route allows the retry.
    public static func pendingKind(stored: StoredSummary, currentHash: String, changeSeen: Bool) -> Kind? {
        switch stored {
        case .newer, .unreadable: nil
        case .none: .first
        case .ready(let s): isStale(s, currentHash: currentHash, changeSeen: changeSeen) ? .remake : nil
        case .declined(let s): isStale(s, currentHash: currentHash, changeSeen: changeSeen) ? .remake : .retryDeclined
        }
    }

    /// The stored summary is a current decline: the model that declined it (D15), for the chooser's `decliner`. None
    /// for a decline made under other summary instructions than `promptID`: any model may retry that one.
    public static func decliner(stored: StoredSummary, currentHash: String, changeSeen: Bool,
                                promptID: String? = nil) -> ModelChooser.Identity? {
        guard case .declined(let s) = stored, !isStale(s, currentHash: currentHash, changeSeen: changeSeen),
              s.by.prompt == promptID else {
            return nil
        }
        return ModelChooser.Identity(provider: s.by.provider, model: s.by.model)
    }

    /// What `summaryDeclinedHere` (and this run's declined rows) record of a decline: the inputs hash, and the summary
    /// instructions it was made under when they are custom. The default's key is the hash alone, as before custom
    /// instructions existed, so a decline recorded by an older build still counts.
    public static func declineKey(_ inputsHash: String, promptID: String?) -> String {
        promptID.map { inputsHash + "|" + $0 } ?? inputsHash
    }

    public static func decide(_ f: Facts) -> Decision {
        guard f.ready, f.eligibility == .eligible else { return .nothing }
        let kind: Kind
        switch f.stored {
        case .newer, .unreadable:
            return .nothing
        case .none:
            kind = .first
        case .ready(let s):
            guard isStale(s, currentHash: f.currentHash, changeSeen: f.inputChange != nil) else { return .nothing }
            kind = .remake
        case .declined(let s):
            if isStale(s, currentHash: f.currentHash, changeSeen: f.inputChange != nil) {
                kind = .remake
            } else if retriesDeclined(s, f) {
                kind = .retryDeclined
            } else {
                return .nothing
            }
        }
        if case .noModel = f.route { return .wait(kind, .notReadyHere) }
        guard f.settled else { return .wait(kind, .unsettled) }
        guard !f.awaitsBackfill else { return .wait(kind, .backfill) }
        if f.platform != .mac, !f.opened, f.now.timeIntervalSince(f.createdAt) > SummaryPolicy.handheldWindow {
            return .wait(kind, .outsideWindow)
        }
        if let retryAt = f.retryAt, retryAt > f.now { return .wait(kind, .backoff(until: retryAt)) }
        switch f.route {
        case .noModel: return .wait(kind, .notReadyHere)
        case .backoff(let until): return .wait(kind, .backoff(until: until))
        case .elsewhere(_, let until), .working(_, let until): return .wait(kind, .handoff(until: until))
        case .waitForHigher(_, let until): return .wait(kind, .higherRow(until: until))
        case .run: break
        }
        if kind == .remake {
            let at = remakeAt(change: f.inputChange, launchedAt: f.launchedAt, otherReadyDevice: f.otherReadyDevice)
            if f.now < at { return .wait(kind, .remake(at: at)) }
        }
        return .run(kind)
    }

    /// A summary is stale when it was made from this build's input rendering and its hash differs from the current
    /// one, or from an older rendering once an input change was seen here. A newer rendering is never stale, so
    /// remakes only go upward and two app versions cannot ping-pong.
    public static func isStale(_ s: RecordingSummary, currentHash: String, changeSeen: Bool) -> Bool {
        if s.by.inputsVersion == SummaryInput.version { return s.by.inputs != currentHash }
        return s.by.inputsVersion < SummaryInput.version && changeSeen
    }

    /// The retry once by another model: this device has not declined these inputs itself under the current
    /// instructions, and the route runs a row whose identity differs from the decliner's (any row, when the decline was
    /// made under other instructions), or waits out a backoff or a higher row before one can. A route to another
    /// device (or none) leaves the retry to that device.
    static func retriesDeclined(_ s: RecordingSummary, _ f: Facts) -> Bool {
        guard f.declinedHere != declineKey(f.currentHash, promptID: f.promptID) else { return false }
        switch f.route {
        case .run:
            if s.by.prompt != f.promptID { return true }
            guard let identity = f.routeIdentity else { return false }
            return identity != ModelChooser.Identity(provider: s.by.provider, model: s.by.model)
        case .backoff, .waitForHigher: return true
        case .elsewhere, .working, .noModel: return false
        }
    }

    /// When a remake may run: 120 s after a local change, 10 minutes after a remote one, 120 s after launch when no
    /// change was seen in this run (the summary was found stale at launch). The 10 minutes let the device that made the
    /// change remake first; when no other device makes summaries (an iPhone 15 and this Mac), none can, so a remote
    /// change waits 120 s too (final review).
    public static func remakeAt(change: InputChange?, launchedAt: Date, otherReadyDevice: Bool = true) -> Date {
        guard let change else { return launchedAt.addingTimeInterval(SummaryPolicy.launchRemakeDelay) }
        switch change.origin {
        case .local: return change.at.addingTimeInterval(SummaryPolicy.localRemakeDelay)
        case .remote:
            return change.at.addingTimeInterval(otherReadyDevice ? SummaryPolicy.remoteRemakeDelay
                                                                 : SummaryPolicy.localRemakeDelay)
        }
    }
}
