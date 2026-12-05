import Foundation
import TranscribeCore

/// What the summary jobs do about one recording (`summaries-engine.md` "Planner"). Pure: every fact is passed in.
///
/// - Not ready, no speech or too short: nothing.
/// - A newer or unreadable summary: nothing (never replaced automatically).
/// - A current ready summary: nothing.
/// - A current declined summary: nothing, except the retry once by another model: this device is `ready`, its
///   provider kind or model id differs from the summary's `by.provider`/`by.model`, and `summaryDeclinedHere` is not
///   the current inputs hash.
/// - A stale summary (ready or declined) is remade; no summary at all is made.
/// - Then, in order: this device must be `ready`; the recording must be settled with iCloud; while sync runs, the
///   run's first late-upgrade backfill attempt must have ended; on the iPhone and iPad an unopened recording older
///   than 30 days waits for its transcript to be opened; a transient failure waits out its backoff; another device's
///   recording waits until 30 minutes after it ended when a device of its channel makes summaries; a remake waits 120 s
///   after a local input change, 10 minutes after a remote one (120 s when no other device makes summaries), or 120 s
///   after launch when found stale then.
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
        /// This device does not make summaries now (the status shows who does).
        case notReadyHere
        /// Speakers, profiles or the record itself have not all reached iCloud or arrived.
        case unsettled
        /// The run's first late-upgrade backfill has not been tried yet.
        case backfill
        /// iPhone and iPad: older than 30 days and not opened.
        case outsideWindow
        /// A transient failure's backoff.
        case backoff(until: Date)
        /// Another device's recording, which its own device usually summarises first.
        case handoff(until: Date)
        /// A remake waits for the inputs to stop changing.
        case remake(at: Date)

        /// When the wait ends by the clock alone, for the wake task.
        public var until: Date? {
            switch self {
            case .backoff(let d), .handoff(let d), .remake(let d): d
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
        public var declinedHere: String?
        /// What this device can do about summaries now.
        public var here: SummarizerState
        /// This device's provider kind (`by.provider`) and model id (`by.model`; nil when unknown).
        public var providerKind: String
        public var modelID: String?
        /// `SyncCoordinator.isSettled(recordingID:)` (true without sync).
        public var settled: Bool
        /// `SyncCoordinator.awaitsBackfill` (false without sync).
        public var awaitsBackfill: Bool
        /// Recorded on this device's channel (or with no channel).
        public var own: Bool
        public var createdAt: Date
        public var duration: TimeInterval
        /// Another device of the recording's channel makes summaries (`ready`, active in the last 30 days).
        public var otherReadyDeviceOfChannel: Bool
        /// Another device makes summaries (`ready`, active in the last 30 days), of any channel. Without one, a remote
        /// input change came from a device that cannot remake, so the remake waits only the local delay.
        public var otherReadyDevice: Bool
        public var platform: DevicePlatform
        /// The transcript was opened in this run.
        public var opened: Bool
        /// The last input change seen in this run, if any.
        public var inputChange: InputChange?
        /// When this run's jobs started (the launch).
        public var launchedAt: Date
        /// The backoff after a transient failure.
        public var retryAt: Date?
        public var now: Date

        public init(ready: Bool = true, eligibility: SummaryEligibility = .eligible, stored: StoredSummary = .none,
                    currentHash: String, declinedHere: String? = nil, here: SummarizerState = .ready,
                    providerKind: String = LanguageProviderKind.apple.rawValue, modelID: String? = nil,
                    settled: Bool = true, awaitsBackfill: Bool = false, own: Bool = true, createdAt: Date,
                    duration: TimeInterval = 60, otherReadyDeviceOfChannel: Bool = false, otherReadyDevice: Bool = true,
                    platform: DevicePlatform = .mac, opened: Bool = false, inputChange: InputChange? = nil,
                    launchedAt: Date, retryAt: Date? = nil, now: Date) {
            self.ready = ready; self.eligibility = eligibility; self.stored = stored; self.currentHash = currentHash
            self.declinedHere = declinedHere; self.here = here; self.providerKind = providerKind; self.modelID = modelID
            self.settled = settled; self.awaitsBackfill = awaitsBackfill; self.own = own; self.createdAt = createdAt
            self.duration = duration; self.otherReadyDeviceOfChannel = otherReadyDeviceOfChannel
            self.otherReadyDevice = otherReadyDevice
            self.platform = platform; self.opened = opened; self.inputChange = inputChange
            self.launchedAt = launchedAt; self.retryAt = retryAt; self.now = now
        }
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
        guard f.here == .ready else { return .wait(kind, .notReadyHere) }
        guard f.settled else { return .wait(kind, .unsettled) }
        guard !f.awaitsBackfill else { return .wait(kind, .backfill) }
        if f.platform != .mac, !f.opened, f.now.timeIntervalSince(f.createdAt) > SummaryPolicy.handheldWindow {
            return .wait(kind, .outsideWindow)
        }
        if let retryAt = f.retryAt, retryAt > f.now { return .wait(kind, .backoff(until: retryAt)) }
        switch kind {
        case .first:
            if !f.own, f.otherReadyDeviceOfChannel {
                let until = f.createdAt.addingTimeInterval(max(0, f.duration) + SummaryPolicy.handoffWait)
                if f.now < until { return .wait(kind, .handoff(until: until)) }
            }
        case .remake:
            let at = remakeAt(change: f.inputChange, launchedAt: f.launchedAt, otherReadyDevice: f.otherReadyDevice)
            if f.now < at { return .wait(kind, .remake(at: at)) }
        case .retryDeclined:
            break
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

    /// The retry once by another model: this device is `ready`, its provider kind or model id differs from the one
    /// that declined, and it has not declined these inputs itself.
    static func retriesDeclined(_ s: RecordingSummary, _ f: Facts) -> Bool {
        guard f.here == .ready, f.declinedHere != f.currentHash else { return false }
        if s.by.provider != f.providerKind { return true }
        guard let model = f.modelID else { return false }
        return s.by.model != model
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
