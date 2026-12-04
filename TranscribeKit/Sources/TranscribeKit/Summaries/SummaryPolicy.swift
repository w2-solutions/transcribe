import Foundation
import TranscribeCore

/// The summary jobs' constants and their small rules (`summaries-engine.md` "Decisions: the jobs"). The waits are
/// guesses until real recordings say otherwise (`summaries-engine-status.md` "Not yet verified").
public enum SummaryPolicy {
    /// A remake runs this long after the last local input change (a rename typed letter by letter makes one run).
    public static let localRemakeDelay: TimeInterval = 120
    /// A remake runs this long after a remote input change: the device that made the change usually remakes first,
    /// and its result arrives with a matching hash. With no other device that makes summaries, `localRemakeDelay`.
    public static let remoteRemakeDelay: TimeInterval = 600
    /// A summary found stale at launch is remade this long after launch.
    public static let launchRemakeDelay: TimeInterval = 120
    /// Another device's recording waits this long after it ended when a device of its channel makes summaries.
    public static let handoffWait: TimeInterval = 30 * 60
    /// On the iPhone and iPad, automatic jobs cover the recordings of the last 30 days; older ones run when opened.
    public static let handheldWindow: TimeInterval = 30 * 24 * 3600
    /// At most this many remakes (and retries by another model) start in any `remakePassGap`, however many passes
    /// run meanwhile (a rename of a frequent speaker remakes that person's summaries gradually).
    public static let remakesPerPass = 5
    /// The remake budget's window: once `remakesPerPass` started, the rest wait until this long after the first of
    /// them started, and the wake task pumps then.
    public static let remakePassGap: TimeInterval = 60
    /// The language pre-check declines only when the guessed language is at least this likely; below it the job
    /// attempts the summary and the model decides.
    public static let languageConfidence = 0.8
    /// A saved input change is hashed again this long after the last save that touched the recording (coalesced).
    public static let hashRecomputeDelay: Duration = .seconds(2)
    /// The waits after 1, 2, 3 and 4 or more transient failures in a row: 1 min, 10 min, 1 h, then 6 h.
    public static let backoffSteps: [TimeInterval] = [60, 600, 3_600, 21_600]

    /// The wait after `failures` transient failures in a row (1 or more).
    public static func backoff(failures: Int) -> TimeInterval {
        backoffSteps[min(max(failures, 1), backoffSteps.count) - 1]
    }

    /// When the next automatic try may run after a transient failure: the backoff step, or later when the model said
    /// when it takes requests again (`rateLimited(until:)`).
    public static func retryAt(failures: Int, error: LanguageError, now: Date) -> Date {
        let step = now.addingTimeInterval(backoff(failures: failures))
        if case .rateLimited(let until?) = error { return max(until, step) }
        return step
    }

    /// The failure a view shows for a transient error: `unknown` for an error the model did not name, else `model`.
    public static func failure(for error: LanguageError) -> SummaryFailure {
        if case .other = error { return .unknown }
        return .model
    }
}
