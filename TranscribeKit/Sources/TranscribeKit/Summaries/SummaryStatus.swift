import Foundation
import TranscribeCore

/// Why this device's summary job waits (`SummaryStatus.held`).
public enum SummaryHold: String, Sendable, Equatable, CaseIterable {
    /// A recording, a dictation, processing, the speech models' setup or a chat answer is running.
    case busy
    /// Low Power Mode is on.
    case lowPower
    /// The device is hot (`.serious` or hotter).
    case hot
    /// Other work comes first, or the recording waits its turn (a handoff, the backfill, a remake's wait).
    case inLine
    /// The recording's speakers or their names have not all reached iCloud or arrived yet, or were just changed.
    case namesChanging
    /// iPhone: summaries are made only while Transcribe is in front.
    case inFrontOnly
}

/// A transient failure the views show (the job tries again later by itself).
public enum SummaryFailure: String, Sendable, Equatable, CaseIterable {
    /// The model failed in a way it named (a timeout, too many requests, too long, not available).
    case model
    /// Anything else.
    case unknown
}

/// What a recording's summary section shows (`summaries-engine.md` "What the views read"). One value that already
/// folds in the stored summary, the job, the device directory, local availability and eligibility, so a view never
/// combines facts itself.
public enum SummaryStatus: Sendable, Equatable {
    public enum Update: Sendable, Equatable {
        /// This device is making the summary again now.
        case updating(ChunkedSummariser.Progress)
        /// The summary is stale and a remake is coming (here, or on a device that makes summaries).
        case willUpdate
    }

    /// No section: not ready, or no speech.
    case none
    case tooShort
    /// A newer build's summary: this build cannot show it, and never replaces it.
    case newer
    case unreadable
    case ready(RecordingSummary, update: Update?)
    case declined(RecordingSummary, canRetry: Bool)
    case making(ChunkedSummariser.Progress)
    case held(SummaryHold)
    case failed(SummaryFailure, canRetry: Bool)
    /// Another device makes it, or none can (any wait other than `.here`).
    case elsewhere(SummaryWait)
    /// This device could, once Apple Intelligence is on or the model is ready, and no other device will.
    case notHere(LanguageUnavailableReason)
    /// This device's switch is off and no other device will make it.
    case off(canSummarise: Bool)

    /// Everything `resolve` reads.
    public struct Facts: Sendable, Equatable {
        public var ready: Bool
        public var noSpeech: Bool
        public var stored: StoredSummary
        public var eligibility: SummaryEligibility
        /// The stored summary is stale (`SummaryPlanner.isStale`).
        public var stale: Bool
        /// This device is summarising the recording now.
        public var running: ChunkedSummariser.Progress?
        public var here: SummarizerState
        /// This device's provider is available (Summarise and Try Again can run).
        public var available: Bool
        /// Who the user waits for when this device does not make it.
        public var wait: SummaryWait
        /// The planner's decision for this recording.
        public var decision: SummaryPlanner.Decision
        /// What holds automatic jobs on this device now, if anything.
        public var hold: SummaryHold?
        /// The last transient failure, while its backoff lasts.
        public var failure: SummaryFailure?
        /// Why the model server chosen on this device cannot run now (`serverNotRunning`, `modelNotDownloaded`);
        /// nil for every other provider and state. The device still reads `unsupported` to the other devices.
        public var serverDown: LanguageUnavailableReason?

        public init(ready: Bool = true, noSpeech: Bool = false, stored: StoredSummary = .none,
                    eligibility: SummaryEligibility = .eligible, stale: Bool = false,
                    running: ChunkedSummariser.Progress? = nil, here: SummarizerState = .ready, available: Bool = true,
                    wait: SummaryWait = .here, decision: SummaryPlanner.Decision = .nothing, hold: SummaryHold? = nil,
                    failure: SummaryFailure? = nil, serverDown: LanguageUnavailableReason? = nil) {
            self.ready = ready; self.noSpeech = noSpeech; self.stored = stored; self.eligibility = eligibility
            self.stale = stale; self.running = running; self.here = here; self.available = available
            self.wait = wait; self.decision = decision; self.hold = hold; self.failure = failure
            self.serverDown = serverDown
        }
    }

    /// The order: none; newer and unreadable; ready; declined; too short; making; then this device `ready` (held or
    /// failed); then a wait of `.making`/`.waiting`/elsewhere states; then `.off`; then `.notHere`; then
    /// `.needsSync`/`.noDevice`.
    public static func resolve(_ f: Facts) -> SummaryStatus {
        guard f.ready, !f.noSpeech, f.eligibility != .noSpeech else { return .none }
        switch f.stored {
        case .newer: return .newer
        case .unreadable: return .unreadable
        case .ready(let s):
            if let running = f.running { return .ready(s, update: .updating(running)) }
            guard f.stale else { return .ready(s, update: nil) }
            return .ready(s, update: remakeComing(f) ? .willUpdate : nil)
        case .declined(let s):
            // Final review: Try Again, the retry by another model or a remake running shows its progress (and so
            // offers no button meanwhile); a stale one with a remake coming shows that wait, not the old decline.
            if let running = f.running { return .making(running) }
            guard f.stale, remakeComing(f) else { return .declined(s, canRetry: f.available) }
        case .none:
            break
        }
        if f.eligibility == .tooShort { return .tooShort }
        if let running = f.running { return .making(running) }
        // A by-hand Summarise that failed shows its failure while the backoff lasts, also with this device's switch
        // off or its model not ready (final review).
        if f.stored.summary == nil, let failure = f.failure { return .failed(failure, canRetry: f.available) }
        if f.here == .ready {
            if let failure = f.failure { return .failed(failure, canRetry: f.available) }
            if let hold = f.hold { return .held(hold) }
            if case .wait(_, let wait) = f.decision {
                switch wait {
                case .unsettled: return .held(.namesChanging)
                case .outsideWindow, .backfill, .backoff, .handoff, .remake, .notReadyHere: return .held(.inLine)
                }
            }
            return .held(.inLine)
        }
        switch f.wait {
        case .making, .waiting, .preparingElsewhere, .aiOffElsewhere, .offElsewhere: return .elsewhere(f.wait)
        case .here, .needsSync, .noDevice: break
        }
        switch f.here {
        case .off: return .off(canSummarise: f.available)
        case .appleIntelligenceOff: return .notHere(.appleIntelligenceOff)
        case .preparing: return .notHere(.modelNotReady)
        case .unsupported:
            // This Mac makes summaries with its own model server, which is not answering: say that, not that the
            // Mac cannot make summaries.
            if let reason = f.serverDown { return .notHere(reason) }
        case .ready: break
        }
        return .elsewhere(f.wait)
    }

    /// A stale summary's remake is coming: here, or on a device that makes summaries.
    private static func remakeComing(_ f: Facts) -> Bool {
        if f.here == .ready { return true }
        switch f.wait {
        case .making, .waiting: return true
        default: return false
        }
    }
}
