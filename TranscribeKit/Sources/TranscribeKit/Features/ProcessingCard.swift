import Foundation
import TranscribeCore

/// The redesigned processing card's small decisions (redesign of 2026-12-16, `transcript-redesign.md` "After you
/// stop"; board R-iPhone-Processing). The card's text, steps and progress stay `ProcessingViewState`'s; this says how
/// the card shows them and which buttons it has. Pure.
///
/// `newLayout` is the redesign's root (`AppEnvironment.usesNewHome`): the old root keeps the old panel's buttons and
/// lists the steps while waiting, as its UI tests read them, until the swap (tranche 3).
public enum ProcessingCard {
    /// A step's symbol on the card.
    public enum Indicator: Equatable, Sendable {
        /// A check in a filled disc.
        case done
        /// A spinner.
        case running
        /// An empty circle.
        case waiting
        /// An empty circle with a minus (Identify speakers or Recognise voices is off).
        case skipped
    }

    public static func indicator(_ state: StepState) -> Indicator {
        switch state {
        case .done: .done
        case .active: .running
        case .waiting: .waiting
        case .skipped: .skipped
        }
    }

    /// The accessibility value of `processing.step.<i>`: done | running | waiting, and skipped for a step that will not
    /// run.
    public static func value(_ state: StepState) -> String {
        switch indicator(state) {
        case .done: "done"
        case .running: "running"
        case .waiting: "waiting"
        case .skipped: "skipped"
        }
    }

    /// The state word VoiceOver reads after the step's title ("Separating speakers, in progress").
    public static func spokenState(_ state: StepState) -> String {
        switch indicator(state) {
        case .done: "done"
        case .running: "in progress"
        case .waiting: "waiting"
        case .skipped: "skipped"
        }
    }

    /// Whether a step's title reads as active (semibold ink) rather than not started (regular, secondary).
    public static func titleIsStrong(_ state: StepState) -> Bool {
        switch indicator(state) {
        case .done, .running: true
        case .waiting, .skipped: false
        }
    }

    /// Whether the card lists the three steps with the progress bar. On the new layout a recording that waits
    /// (for setup, for a recording to finish, or after the system stopped background work) shows its waiting reason
    /// (the card's heading and message, and setup's own progress while it waits for setup) in place of the steps; a
    /// recording waiting its turn behind another one still lists them. The old layout always lists them.
    public static func showsSteps(_ mode: ProcessingViewState.Mode, newLayout: Bool) -> Bool {
        guard newLayout else { return true }
        switch mode {
        case .waiting(.waitingForTurn): return true
        case .waiting: return false
        case .running, .finished, .failed: return true
        }
    }

    /// The card's buttons, top to bottom.
    public struct Buttons: Equatable, Sendable {
        /// "Try again", in place of the leave button, while the recording waits for a setup that failed.
        public var retry: Bool
        /// The prominent leave button ("Continue in background", or "Back to Recordings" while an iPhone recording
        /// waits for setup); nil when there is none (the Mac's new layout: its window stays).
        public var leave: String?
        /// The quiet button that folds the card into the progress pill: "Show transcript now", or "Hide" on the Mac's
        /// new layout.
        public var collapse: String

        public init(retry: Bool, leave: String?, collapse: String) {
            self.retry = retry; self.leave = leave; self.collapse = collapse
        }
    }

    public static let showTranscriptNow = "Show transcript now"
    public static let hide = "Hide"
    public static let tryAgain = "Try again"

    /// - Parameters:
    ///   - waitingForSetup: `ProcessingViewState.isWaitingForModels`.
    ///   - setupFailed: `ProcessingViewState.isWaitingForFailedSetup`.
    public static func buttons(platform: DevicePlatform, newLayout: Bool, waitingForSetup: Bool,
                               setupFailed: Bool) -> Buttons {
        let isMac = platform == .mac
        let collapse = isMac && newLayout ? hide : showTranscriptNow
        if setupFailed { return Buttons(retry: true, leave: nil, collapse: collapse) }
        if isMac && newLayout { return Buttons(retry: false, leave: nil, collapse: collapse) }
        let leave = DeviceCopy(platform: platform).processingLeaveButton(waitingForSetup: waitingForSetup)
        return Buttons(retry: false, leave: leave, collapse: collapse)
    }
}
