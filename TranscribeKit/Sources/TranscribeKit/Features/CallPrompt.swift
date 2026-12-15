import Foundation
import TranscribeCore

/// What the Mac is doing besides the calls, for `CallPromptRules`.
public struct CallPromptConditions: Equatable, Sendable {
    /// Settings → Recording → "Ask to record calls" (`AppSettings.askToRecordCalls`).
    public var enabled: Bool
    /// Launch has finished, so a recording can start.
    public var launched: Bool
    /// A recording runs or is starting.
    public var recording: Bool
    /// A dictation runs.
    public var dictating: Bool

    public init(enabled: Bool, launched: Bool, recording: Bool, dictating: Bool) {
        self.enabled = enabled; self.launched = launched; self.recording = recording; self.dictating = dictating
    }
}

/// When the Mac asks whether to record a call another app is in (decided 2026-12-14; pure, `CallPromptRulesTests`).
/// Call detection (`CallRule`) reports each call's start and end by process; the rules keep which calls go on and which
/// were answered, and say which one to ask about now:
///
/// - Only a call whose process has a bundle id is asked about (a system daemon or a tool has no app to name).
/// - The newest unanswered call going on is asked about, while the setting is on, launch has finished and nothing
///   records or dictates. A dictation only hides the prompt until it ends.
/// - Not Now and Record answer a call. A recording answers every call going on while it runs, and every call that
///   starts during it, so a call that was recorded (or stopped being recorded) is never asked about afterwards.
/// - The prompt goes when its call ends. The same process starting a call with the same bundle id within
///   `sameCallGap` of the end is the same call coming back (a mute that stops the call app's microphone for 5 s or
///   more ends a call, and unmuting starts it again): it keeps its answer. The gap is short because one process can
///   carry meeting after meeting (Teams' does): a muted call that comes back later is asked about again, which costs
///   less than missing the next meeting.
/// - Nothing records unless the user chooses Record: the rules only ever say what to ask.
public struct CallPromptRules: Sendable {
    /// A call that starts again in the same process this soon after it ended is the same call.
    public static let sameCallGap: TimeInterval = 30

    /// The call to ask about.
    public struct Prompt: Equatable, Sendable {
        public let pid: Int32
        public let bundleID: String
        public init(pid: Int32, bundleID: String) { self.pid = pid; self.bundleID = bundleID }
    }

    private struct Call {
        var bundleID: String
        var order: Int
        var answered: Bool
    }

    private struct Ended {
        var bundleID: String
        var at: TimeInterval
        var answered: Bool
    }

    private var calls: [Int32: Call] = [:]
    private var ended: [Int32: Ended] = [:]
    private var nextOrder = 0
    /// Nothing is asked before the first conditions arrive.
    private var conditions = CallPromptConditions(enabled: false, launched: false, recording: false, dictating: false)

    public init() {}

    /// The Mac's state changed. A recording answers every call going on.
    public mutating func update(_ conditions: CallPromptConditions) {
        self.conditions = conditions
        if conditions.recording { answerAll() }
    }

    /// A process started a call (`now`: seconds on a monotonic clock).
    public mutating func callStarted(pid: Int32, bundleID: String?, at now: TimeInterval) {
        forgetEnded(before: now - Self.sameCallGap)
        guard let bundleID else { return }
        if calls[pid]?.bundleID == bundleID { return }
        var answered = conditions.recording
        if let previous = ended.removeValue(forKey: pid), previous.bundleID == bundleID {
            answered = answered || previous.answered
        }
        calls[pid] = Call(bundleID: bundleID, order: nextOrder, answered: answered)
        nextOrder += 1
    }

    /// A process's call ended.
    public mutating func callEnded(pid: Int32, at now: TimeInterval) {
        forgetEnded(before: now - Self.sameCallGap)
        guard let call = calls.removeValue(forKey: pid) else { return }
        ended[pid] = Ended(bundleID: call.bundleID, at: now, answered: call.answered)
    }

    /// Not Now or Record. An answer that comes just after its call ended still holds if the call comes back.
    public mutating func answer(_ prompt: Prompt) {
        if calls[prompt.pid]?.bundleID == prompt.bundleID { calls[prompt.pid]?.answered = true }
        if ended[prompt.pid]?.bundleID == prompt.bundleID { ended[prompt.pid]?.answered = true }
    }

    /// Record: the recording it starts answers every call going on, so they are answered at once.
    public mutating func recordChosen(_ prompt: Prompt) {
        answer(prompt)
        answerAll()
    }

    /// The call to ask about now, if any.
    public var prompt: Prompt? { asked.map { Prompt(pid: $0.key, bundleID: $0.value.bundleID) } }

    /// Tells the call asked about from every other, an earlier one of the same process included.
    public var promptCall: Int? { asked?.value.order }

    private var asked: (key: Int32, value: Call)? {
        guard conditions.enabled, conditions.launched, !conditions.recording, !conditions.dictating else { return nil }
        return calls.filter { !$0.value.answered }.max { $0.value.order < $1.value.order }
    }

    private mutating func answerAll() {
        for pid in calls.keys { calls[pid]?.answered = true }
    }

    private mutating func forgetEnded(before cutoff: TimeInterval) {
        ended = ended.filter { $0.value.at >= cutoff }
    }
}

/// Every string of the call prompt and its setting (Mac only).
public enum CallPromptCopy {
    public static let namePlaceholder = "Meeting name (optional)"
    public static let notNow = "Not Now"
    public static let record = "Record"
    public static let settingsHeader = "Calls"
    public static let settingTitle = "Ask to record calls"
    public static let settingsFootnote = "When another app on this Mac starts a call, Transcribe asks at the top right "
        + "of the screen whether to record it. Nothing is recorded unless you choose Record. It notices a call only "
        + "from which apps are using the microphone and speakers, without listening to the call or reading your screen "
        + "or calendar."

    /// "Microsoft Teams is in a call", or "A call started" when the app has no name to show.
    public static func title(appName: String?) -> String {
        guard let name = appName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return "A call started"
        }
        return "\(name) is in a call"
    }

    /// What Record will capture, from the plan a start from the prompt follows (`RecordStartPlan`, origin
    /// `.callPrompt`): before Mac audio's one-time OK it records the microphone only, and says so.
    public static func body(_ plan: RecordStartPlan) -> String {
        let what = switch plan.sources {
        case .microphone: "Records your microphone."
        case .macAudio: "Records Mac audio."
        default: "Records your microphone and Mac audio."
        }
        return what + " Let everyone know you're recording."
    }
}

/// Which app a call's process stands for.
public enum CallApp {
    /// The parts of a bundle id that mark a helper process: a browser's or an Electron app's ".helper", and Teams'
    /// ".modulehost" (real Teams calls run in `com.microsoft.teams2.modulehost`).
    private static let helperParts: Set<String> = ["helper", "modulehost"]

    /// An app's audio may run in a helper whose bundle id is the app's with a helper part and more after it
    /// (`com.google.Chrome.helper.renderer`): the app's bundle id is what comes before. Any other id is its own.
    public static func appBundleID(_ bundleID: String) -> String {
        let parts = bundleID.split(separator: ".", omittingEmptySubsequences: false)
        guard let helper = parts.indices.dropFirst().first(where: { helperParts.contains(parts[$0].lowercased()) }) else {
            return bundleID
        }
        return parts[..<helper].joined(separator: ".")
    }
}
