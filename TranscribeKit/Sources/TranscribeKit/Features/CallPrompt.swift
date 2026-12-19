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
/// - While a recording runs, a call it covered (going on when it started, or begun during it) that ends and stays ended
///   for `sameCallGap` asks whether to stop recording (`stopPrompt`; decided 2026-12-15 by Liam), once no other covered
///   call goes on. The wait keeps a mute from asking. Keep Recording answers that end; nothing stops by itself.
public struct CallPromptRules: Sendable {
    /// A call that starts again in the same process this soon after it ended is the same call.
    public static let sameCallGap: TimeInterval = 30

    /// The call to ask about.
    public struct Prompt: Equatable, Sendable {
        public let pid: Int32
        public let bundleID: String
        public init(pid: Int32, bundleID: String) { self.pid = pid; self.bundleID = bundleID }
    }

    /// A call the recording covered has ended: whether to stop recording.
    public struct StopPrompt: Equatable, Sendable {
        public let bundleID: String
        /// The ended call's number: tells one call's end from another's.
        public let call: Int
        public init(bundleID: String, call: Int) { self.bundleID = bundleID; self.call = call }
    }

    private struct Call {
        var bundleID: String
        var order: Int
        var answered: Bool
        /// Going on during the recording that runs now.
        var recorded = false
    }

    private struct Ended {
        var bundleID: String
        var at: TimeInterval
        var answered: Bool
        var recorded: Bool
        var order: Int
    }

    private struct RecordedEnd {
        var bundleID: String
        var order: Int
        var at: TimeInterval
    }

    private var calls: [Int32: Call] = [:]
    private var ended: [Int32: Ended] = [:]
    /// The last covered call to end during the recording that runs now, until it comes back or is answered.
    private var recordedEnd: RecordedEnd?
    private var wasRecording = false
    private var nextOrder = 0
    /// Nothing is asked before the first conditions arrive.
    private var conditions = CallPromptConditions(enabled: false, launched: false, recording: false, dictating: false)

    public init() {}

    /// The Mac's state changed. A recording answers every call going on.
    public mutating func update(_ conditions: CallPromptConditions) {
        self.conditions = conditions
        if conditions.recording {
            answerAll()
            for pid in calls.keys { calls[pid]?.recorded = true }
        } else if wasRecording {
            // The recording ended: what it covered no longer asks anything.
            for pid in calls.keys { calls[pid]?.recorded = false }
            for pid in ended.keys { ended[pid]?.recorded = false }
            recordedEnd = nil
        }
        wasRecording = conditions.recording
    }

    /// A process started a call (`now`: seconds on a monotonic clock).
    public mutating func callStarted(pid: Int32, bundleID: String?, at now: TimeInterval) {
        forgetEnded(before: now - Self.sameCallGap)
        guard let bundleID else { return }
        if calls[pid]?.bundleID == bundleID { return }
        var answered = conditions.recording
        var recorded = conditions.recording
        if let previous = ended.removeValue(forKey: pid), previous.bundleID == bundleID {
            answered = answered || previous.answered
            recorded = recorded || previous.recorded
            // The same call came back (a mute): it did not end after all.
            if recordedEnd?.order == previous.order { recordedEnd = nil }
        }
        calls[pid] = Call(bundleID: bundleID, order: nextOrder, answered: answered, recorded: recorded)
        nextOrder += 1
    }

    /// A process's call ended.
    public mutating func callEnded(pid: Int32, at now: TimeInterval) {
        forgetEnded(before: now - Self.sameCallGap)
        guard let call = calls.removeValue(forKey: pid) else { return }
        ended[pid] = Ended(bundleID: call.bundleID, at: now, answered: call.answered, recorded: call.recorded,
                           order: call.order)
        if call.recorded && conditions.recording {
            recordedEnd = RecordedEnd(bundleID: call.bundleID, order: call.order, at: now)
        }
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

    /// Whether to stop recording because a call it covered ended (`now`: the same clock as the events). Only while
    /// recording, with the setting on, `sameCallGap` after the end and while no other covered call goes on.
    public func stopPrompt(at now: TimeInterval) -> StopPrompt? {
        guard conditions.enabled, conditions.launched, conditions.recording, let end = recordedEnd,
              now - end.at >= Self.sameCallGap, !calls.values.contains(where: \.recorded) else { return nil }
        return StopPrompt(bundleID: end.bundleID, call: end.order)
    }

    /// When `stopPrompt` may first ask about the covered call that ended, if one did.
    public var stopPromptDue: TimeInterval? { recordedEnd.map { $0.at + Self.sameCallGap } }

    /// Keep Recording, or Stop Recording: that call's end asks nothing more.
    public mutating func answerStop(_ stop: StopPrompt) {
        if recordedEnd?.order == stop.call { recordedEnd = nil }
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
    public static let namePlaceholder = "Recording name (optional)"
    public static let notNow = "Not Now"
    public static let record = "Record"
    public static let settingsHeader = "Calls"
    public static let settingTitle = "Ask to record calls"
    public static let settingsFootnote = "When another app on this Mac starts a call, Transcribe asks at the top right "
        + "of the screen whether to record it, and when a call it is recording ends, whether to stop. Nothing is "
        + "recorded unless you choose Record. It notices a call only from which apps are using the microphone and "
        + "speakers, without listening to the call or reading your screen or calendar."
    public static let keepRecording = "Keep Recording"
    public static let stopRecording = "Stop Recording"
    public static let endedBody = "Transcribe is still recording."

    /// "The Microsoft Teams call ended", or "The call ended" when the app has no name to show.
    public static func endedTitle(appName: String?) -> String {
        guard let name = appName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return "The call ended"
        }
        return "The \(name) call ended"
    }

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
