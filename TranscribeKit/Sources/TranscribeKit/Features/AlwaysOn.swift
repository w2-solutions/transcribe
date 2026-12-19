import Foundation
import TranscribeCore

// Always-on listening: the pure rules. `AlwaysOnController` gathers the facts and runs the effects; everything that
// decides what always-on shows and does next is here, so it is tested without an engine, a clock or a microphone.
// Nothing here refers to the rolling buffer's own types: Keep going and the save choices reach it as plain values.

/// Why the last start or resume failed, as plain cases. It mirrors `AlwaysOnFailure` (TranscribeCore) without its
/// payload; `AlwaysOnController` maps one to the other.
public enum AlwaysOnFailureKind: String, Sendable, Equatable, CaseIterable {
    case needsForeground, callInProgress, noBuiltInMic, notBuiltIn, cannotMix, micDenied, lowStorage, other
}

/// A thermal state, as `ProcessInfo.ThermalState` reports it, without the Foundation type (so tests can make any).
public enum ThermalLevel: Int, Sendable, Equatable, Comparable, CaseIterable {
    case nominal, fair, serious, critical
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Everything always-on's state depends on. `AlwaysOnStatus.resolve` turns it into what the user sees, and
/// `AlwaysOnPlan.next` into what happens next.
public struct AlwaysOnFacts: Sendable, Equatable {
    /// Where the capture is: none, a start in flight, live, or paused by an interruption (iPhone).
    public enum CaptureFact: Sendable, Equatable { case none, starting, live, interrupted }

    /// The setting (`settings.alwaysOn`).
    public var enabled: Bool
    /// False in a Debug real-engine build launched without `-alwaysOnDebug`.
    public var inThisBuild: Bool
    /// The consent sheet was answered with Turn On on this device.
    public var consented: Bool
    public var platform: DevicePlatform
    /// The app's launch has finished.
    public var launched: Bool
    /// Mac: another copy of Transcribe runs, and the buffer is its.
    public var otherCopyRunning: Bool
    public var micPermission: MicPermission
    /// Who holds the microphone: a meeting recording or a dictation; nil while it is free.
    public var gateOwner: CaptureGate.Owner?
    /// Mac: from willSleep until 2 s after didWake.
    public var asleep: Bool
    /// Mac: another user's session is in front (fast user switching).
    public var userSwitched: Bool
    public var lowPower: Bool
    public var hot: Bool
    public var storageLow: Bool
    /// The app is in front. Always true on the Mac.
    public var inFront: Bool
    public var capture: CaptureFact
    public var lastFailure: AlwaysOnFailureKind?
    /// Mac: the built-in microphone delivered 10 s of exact zeros (a closed lid, a hardware switch).
    public var micSilent: Bool
    /// iPhone: always-on stopped in the background and waits for the user to open the app.
    public var needsYou: AlwaysOnStatus.NeedsReason?

    public init(enabled: Bool = true, inThisBuild: Bool = true, consented: Bool = true, platform: DevicePlatform = .current,
                launched: Bool = true, otherCopyRunning: Bool = false, micPermission: MicPermission = .granted,
                gateOwner: CaptureGate.Owner? = nil, asleep: Bool = false, userSwitched: Bool = false,
                lowPower: Bool = false, hot: Bool = false, storageLow: Bool = false, inFront: Bool = true,
                capture: CaptureFact = .none, lastFailure: AlwaysOnFailureKind? = nil, micSilent: Bool = false,
                needsYou: AlwaysOnStatus.NeedsReason? = nil) {
        self.enabled = enabled; self.inThisBuild = inThisBuild; self.consented = consented; self.platform = platform
        self.launched = launched; self.otherCopyRunning = otherCopyRunning; self.micPermission = micPermission
        self.gateOwner = gateOwner; self.asleep = asleep; self.userSwitched = userSwitched
        self.lowPower = lowPower; self.hot = hot; self.storageLow = storageLow; self.inFront = inFront
        self.capture = capture; self.lastFailure = lastFailure; self.micSilent = micSilent; self.needsYou = needsYou
    }
}

/// What always-on shows: in the pill, the panel, the menu bar and Settings.
public enum AlwaysOnStatus: Sendable, Equatable {
    /// Why always-on cannot run here at all (until something about the device or the app changes).
    public enum Unavailable: Sendable, Equatable, CaseIterable { case debugBuild, otherCopy, micDenied, noBuiltInMic, cannotMix }
    /// Why it is paused for now. It carries on by itself when the cause goes, except as `needsYou` says.
    public enum PauseKind: Sendable, Equatable, CaseIterable {
        case recording, dictating, asleep, userSwitched, lowPower, hot, storage, call, micSilent, retrying
    }
    /// iPhone: why it stopped in the background and waits for the user to open the app.
    public enum NeedsReason: Sendable, Equatable, CaseIterable { case call, stopped, condition, relaunched }

    case off
    case unavailable(Unavailable)
    case starting
    case listening
    case paused(PauseKind)
    case needsYou(NeedsReason)

    public var isUnavailable: Bool { if case .unavailable = self { true } else { false } }

    /// Whether the buffer can be saved from (and Keep going turned off): every status but off, a build without
    /// always-on and another copy owning the buffer. A microphone that is denied or missing, or a session that cannot
    /// mix, stops listening but leaves this copy's buffer on disk, and it is still pruned, so it must stay savable.
    public var allowsSaving: Bool {
        switch self {
        case .off, .unavailable(.otherCopy), .unavailable(.debugBuild): false
        default: true
        }
    }

    /// Low Power Mode, heat or storage: the pauses the device's conditions cause.
    public var isConditionPause: Bool {
        switch self {
        case .paused(.lowPower), .paused(.hot), .paused(.storage): true
        default: false
        }
    }

    /// The status for these facts. The first rule that matches wins (design §5):
    ///  1. the setting off → off;
    ///  2. not in this build → unavailable (Debug);
    ///  3. another copy running → unavailable (other copy);
    ///  4. the microphone denied → unavailable;
    ///  5. no built-in microphone, or no mixable session → unavailable;
    ///  6. launch not finished → starting;
    ///  7. a recording or a dictation holds the microphone → paused;
    ///  8. the Mac asleep, or another user in front → paused;
    ///  9. Low Power Mode, heat, low storage → paused;
    /// 10. an interruption, or a start refused for a call → paused (call);
    /// 11. waiting for the user (iPhone) → needs you;
    /// 12. a silent microphone → paused; any other failure → paused (trying again);
    /// 13. live → listening, else starting.
    public static func resolve(_ f: AlwaysOnFacts) -> AlwaysOnStatus {
        if !f.enabled { return .off }
        if !f.inThisBuild { return .unavailable(.debugBuild) }
        if f.otherCopyRunning { return .unavailable(.otherCopy) }
        if f.micPermission == .denied || f.lastFailure == .micDenied { return .unavailable(.micDenied) }
        if f.lastFailure == .noBuiltInMic { return .unavailable(.noBuiltInMic) }
        if f.lastFailure == .cannotMix { return .unavailable(.cannotMix) }
        if !f.launched { return .starting }
        switch f.gateOwner {
        case .meeting?: return .paused(.recording)
        case .dictation?: return .paused(.dictating)
        case nil: break
        }
        if f.asleep { return .paused(.asleep) }
        if f.userSwitched { return .paused(.userSwitched) }
        if f.lowPower { return .paused(.lowPower) }
        if f.hot { return .paused(.hot) }
        if f.storageLow { return .paused(.storage) }
        if f.capture == .interrupted || f.lastFailure == .callInProgress { return .paused(.call) }
        if let reason = f.needsYou { return .needsYou(reason) }
        if f.micSilent { return .paused(.micSilent) }
        if f.lastFailure != nil { return .paused(.retrying) }
        return f.capture == .live ? .listening : .starting
    }
}

/// What made the controller look at its facts again.
public enum AlwaysOnTrigger: Sendable, Equatable, CaseIterable {
    case factChange, interruptionEnded, gateFreed, mediaServicesReset, retryTimer, front, launch, heartbeat
}

/// What the controller does next.
public enum AlwaysOnAction: Sendable, Equatable {
    case none, start, resume
    /// `voluntary`: always-on decided to stop (the setting, a recording or dictation, a condition, unavailability),
    /// rather than following something the system did (sleep, a user switch, an interruption, a failure). On the
    /// iPhone a voluntary stop pauses in-app playback first, and in the background it is final until the front.
    case stop(voluntary: Bool)
}

/// The plan: from the facts and the trigger to one action (design §5).
public enum AlwaysOnPlan {
    /// The triggers that retry a paused start: the retry timer, the heartbeat and coming to the front.
    public static func isRetryTrigger(_ t: AlwaysOnTrigger) -> Bool {
        t == .retryTimer || t == .heartbeat || t == .front
    }

    /// The only triggers that may start capture on the iPhone while it is in the background: iOS lets an app that
    /// already plays or records in the background take the session back after an interruption, once the gate is
    /// freed, or after a media services reset. Never a background launch, a timer or a condition clearing.
    public static func mayStartInBackground(_ t: AlwaysOnTrigger) -> Bool {
        t == .interruptionEnded || t == .gateFreed || t == .mediaServicesReset
    }

    /// Whether always-on wants to capture in this state, for this trigger. Listening and starting always do (after
    /// launch). A pause for a failure, a silent microphone, or a start refused for a call does only when it is
    /// retried: on a retry trigger, or on one of the moments the microphone may have come back (`mayStartInBackground`:
    /// an interruption ended, the gate freed, media services reset). The latter is what lets the iPhone's background
    /// start make its one retry 1 s later (design §5): the controller retries with the trigger of the first attempt,
    /// since a retry timer never starts in the background.
    public static func wantsCapture(_ f: AlwaysOnFacts, trigger: AlwaysOnTrigger) -> Bool {
        guard f.launched else { return false }
        switch AlwaysOnStatus.resolve(f) {
        case .listening, .starting:
            return true
        case .paused(.retrying), .paused(.micSilent):
            return isRetryTrigger(trigger) || mayStartInBackground(trigger)
        case .paused(.call):
            // A start refused for a call (no capture, `lastFailure == .callInProgress`); an interrupted capture
            // resumes instead (see `next`).
            return f.capture == .none && (isRetryTrigger(trigger) || mayStartInBackground(trigger))
        default:
            return false
        }
    }

    /// The next action.
    /// - An interrupted capture that is still wanted (its status is the call pause) resumes when the interruption
    ///   ends, whatever iOS recommends, and in front on a retry trigger.
    /// - Not wanted while a capture exists (live, starting or interrupted) → stop.
    /// - Wanted with no capture → start: on the Mac whenever wanted; on the iPhone only in front, or for a trigger
    ///   that `mayStartInBackground`.
    public static func next(_ f: AlwaysOnFacts, trigger: AlwaysOnTrigger) -> AlwaysOnAction {
        let status = AlwaysOnStatus.resolve(f)
        if f.capture == .interrupted, status == .paused(.call) {
            if trigger == .interruptionEnded { return .resume }
            return f.inFront && isRetryTrigger(trigger) ? .resume : .none
        }
        let wants = wantsCapture(f, trigger: trigger)
        if !wants {
            guard f.capture != .none else { return .none }
            // A retry state not being retried right now keeps whatever capture it has.
            if case .paused(let kind) = status, kind == .retrying || kind == .micSilent || kind == .call,
               f.capture == .starting {
                return .none
            }
            return .stop(voluntary: isVoluntaryStop(status))
        }
        guard f.capture == .none else { return .none }
        if f.platform == .mac { return .start }
        return f.inFront || mayStartInBackground(trigger) ? .start : .none
    }

    /// A stop for this status is always-on's own decision, not the system's.
    static func isVoluntaryStop(_ status: AlwaysOnStatus) -> Bool {
        switch status {
        case .off, .unavailable, .paused(.recording), .paused(.dictating), .paused(.lowPower), .paused(.hot),
             .paused(.storage):
            true
        case .starting, .listening, .needsYou, .paused(.asleep), .paused(.userSwitched), .paused(.call),
             .paused(.micSilent), .paused(.retrying):
            false
        }
    }

    /// A stop on the iPhone in the background is final until the app is in front: a restart there would fail with
    /// `!rec`. Never on the Mac.
    public static func backgroundStopIsFinal(_ f: AlwaysOnFacts) -> Bool {
        f.platform != .mac && !f.inFront
    }
}

/// The backoff between retries of a failed start: 1, 2, 5, 10 and 30 s, then every 60 s.
public enum AlwaysOnRetry {
    public static let delays: [TimeInterval] = [1, 2, 5, 10, 30]
    public static let steady: TimeInterval = 60

    /// The delay before retry `n` (0 is the first).
    public static func delay(_ n: Int) -> TimeInterval {
        n < delays.count ? delays[max(0, n)] : steady
    }
}

/// The device conditions that pause always-on, with hysteresis so a value near a threshold does not flap: heat sets at
/// `.serious` or above and clears at `.fair` or below; storage sets under 1.0 GB of important free space and clears at
/// 1.2 GB or more. Low Power Mode passes straight through. An unknown free space keeps the last answer.
public struct AlwaysOnConditionsGate: Sendable, Equatable {
    public static let storagePauseBelow: Int64 = 1_000_000_000
    public static let storageResumeAt: Int64 = 1_200_000_000

    public private(set) var lowPower = false
    public private(set) var hot = false
    public private(set) var storageLow = false

    public init() {}

    @discardableResult
    public mutating func update(lowPower: Bool, thermal: ThermalLevel, freeBytes: Int64?)
        -> (lowPower: Bool, hot: Bool, storageLow: Bool) {
        self.lowPower = lowPower
        if thermal >= .serious { hot = true } else if thermal <= .fair { hot = false }
        if let freeBytes {
            if freeBytes < Self.storagePauseBelow { storageLow = true }
            else if freeBytes >= Self.storageResumeAt { storageLow = false }
        }
        return (self.lowPower, hot, storageLow)
    }
}

/// The iPhone's local notifications (one identifier, `alwaysOn`; never on the Mac and never while in front).
public enum AlwaysOnNotice {
    public enum Kind: String, Sendable, Equatable, CaseIterable { case call, lowPower, hot, storage, stopped, relaunched }

    public enum Effect: Sendable, Equatable {
        case none
        /// Replace any pending notification with this one, delivered after this many seconds.
        case schedule(Kind, after: TimeInterval)
        /// Remove the pending and delivered notification.
        case clear
    }

    /// What happened.
    public enum Event: Sendable, Equatable {
        /// The capture was interrupted.
        case interrupted
        /// The status may have changed.
        case statusChanged
        /// The app was launched in the background; `offNoticeSent` says whether this off episode already had its notice.
        case backgroundLaunch(offNoticeSent: Bool)
    }

    /// An interruption in the background waits this long before its notification shows, so a short Siri request or an
    /// alert that heals itself shows nothing.
    public static let callDelay: TimeInterval = 10

    /// The notification effect of a change from `old` to `new`:
    /// - on the Mac, nothing ever; a status that did not change, nothing;
    /// - in front, any change clears;
    /// - becoming listening clears;
    /// - an interruption in the background schedules the call notice 10 s ahead;
    /// - a background launch that finds always-on not listening posts "Always-on is off" once per off episode;
    /// - in the background, a condition pause or waiting for the user posts at once; a recording or a dictation, none.
    public static func plan(old: AlwaysOnStatus, new: AlwaysOnStatus, platform: DevicePlatform, inFront: Bool,
                            event: Event) -> Effect {
        if platform == .mac { return .none }
        // A status that did not change changes nothing.
        if event == .statusChanged && old == new { return .none }
        if inFront || new == .listening { return .clear }
        switch event {
        case .interrupted:
            return .schedule(.call, after: callDelay)
        case .backgroundLaunch(let sent):
            if sent || new == .off || new == .unavailable(.debugBuild) { return .none }
            return .schedule(.relaunched, after: 0)
        case .statusChanged:
            switch new {
            case .paused(.lowPower): return .schedule(.lowPower, after: 0)
            case .paused(.hot): return .schedule(.hot, after: 0)
            case .paused(.storage): return .schedule(.storage, after: 0)
            case .needsYou(.call): return .schedule(.call, after: 0)
            case .needsYou(.stopped): return .schedule(.stopped, after: 0)
            // The condition pause that came first has already posted its notice.
            case .needsYou(.condition): return old.isConditionPause ? .none : .schedule(.stopped, after: 0)
            // A background launch posts its own notice (`backgroundLaunch`), once per episode.
            case .needsYou(.relaunched): return .none
            case .off: return .clear
            default: return .none
            }
        }
    }
}

/// A save choice as plain values (`SaveChoice` in TranscribeCore): the last `minutes`, or all `minutes` buffered. (A
/// chosen span, `SaveChoice.span`, is never a button: it is saved from the Mac panel's Choose Span….)
public struct SaveChoiceValue: Sendable, Equatable, Hashable {
    public var minutes: Int
    public var all: Bool
    public init(minutes: Int, all: Bool) { self.minutes = minutes; self.all = all }
    public static func last(_ minutes: Int) -> SaveChoiceValue { SaveChoiceValue(minutes: minutes, all: false) }
    public static func all(_ minutes: Int) -> SaveChoiceValue { SaveChoiceValue(minutes: minutes, all: true) }
}

/// The panel's "Last N min" field, where the user types how many minutes to save (Liam, 2026-11-29). Pure: the view
/// draws what `resolve` returns. The most that can be asked for is what the buffer holds, as the save buttons show it.
public enum CustomSave {
    /// What the typed text means against the buffer.
    public enum Entry: Sendable, Equatable {
        /// Nothing typed: Save is disabled and no hint shows.
        case empty
        /// 1 to the most the buffer holds: the save it makes.
        case valid(SaveChoiceValue)
        /// More minutes than the buffer holds.
        case tooLong(max: Int)
        /// Zero, or anything that is not a whole number.
        case notANumber(max: Int)
    }

    /// The field is offered from this many buffered minutes: with one, "All 1 min" is the only save there is.
    public static let minOffered = 2
    /// The most characters the field takes: the Mac's longest window holds 10,080 minutes (7 days).
    public static let maxDigits = 5

    /// The most minutes a typed save can ask for: All's N whenever there is one (the reach, under an hour, or over it
    /// with the Mac's longer window), else 60. Nil with nothing to save.
    public static func maxMinutes(_ choices: [SaveChoiceValue]) -> Int? {
        if let all = choices.first(where: \.all) { return all.minutes }
        return choices.map(\.minutes).max()
    }

    /// Whether the panel shows the field for these save buttons.
    public static func isOffered(_ choices: [SaveChoiceValue]) -> Bool {
        (maxMinutes(choices) ?? 0) >= minOffered
    }

    /// The typed text with everything but digits taken out, cut to `maxDigits` (the view applies it as the user types).
    public static func sanitised(_ text: String) -> String {
        String(text.filter { $0.isWholeNumber }.prefix(maxDigits))
    }

    /// Reads the typed text against the save buttons the panel shows. Typing the whole reach ("20" beside "All 20
    /// min") is the All save: All's N is the reach rounded up, so the last N minutes would start before the oldest
    /// sound and the toast would count that as time always-on missed.
    public static func resolve(_ text: String, choices: [SaveChoiceValue]) -> Entry {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, let max = maxMinutes(choices) else { return .empty }
        guard typed.count <= maxDigits else {
            return typed.allSatisfy(\.isWholeNumber) ? .tooLong(max: max) : .notANumber(max: max)
        }
        var minutes = 0
        for character in typed {
            // Any script's digits (a number pad in Arabic types ٥), which `Int(_:)` does not read.
            guard let digit = character.wholeNumberValue else { return .notANumber(max: max) }
            minutes = minutes * 10 + digit
        }
        guard minutes >= 1 else { return .notANumber(max: max) }
        guard minutes <= max else { return .tooLong(max: max) }
        if minutes == max, let all = choices.first(where: \.all) { return .valid(all) }
        return .valid(.last(minutes))
    }
}

/// The answer to the question when always-on is turned off while it holds unsaved sound (issue #109): Keep Until It
/// Expires (the default) keeps it, pruned by the window, until it expires; Delete Now deletes it. Cancel leaves
/// always-on on and is no case.
public enum AlwaysOnOffChoice: Sendable, Equatable {
    case keep, delete

    /// `AlwaysOnController.disable(keepBuffer:)`.
    public var keepsBuffer: Bool { self == .keep }
}

/// What the Mac menu bar item needs from always-on.
public struct AlwaysOnMenuInput: Sendable, Equatable {
    public var status: AlwaysOnStatus
    public var keepGoingOn: Bool
    public var choices: [SaveChoiceValue]
    /// The setting is on.
    public var enabled: Bool
    /// Keep going's kept audio, for its status line.
    public var keptSeconds: TimeInterval
    /// The rolling buffer's reach, for the listening status line.
    public var bufferedSeconds: TimeInterval

    public init(status: AlwaysOnStatus, keepGoingOn: Bool = false, choices: [SaveChoiceValue] = [], enabled: Bool = true,
                keptSeconds: TimeInterval = 0, bufferedSeconds: TimeInterval = 0) {
        self.status = status; self.keepGoingOn = keepGoingOn; self.choices = choices; self.enabled = enabled
        self.keptSeconds = keptSeconds; self.bufferedSeconds = bufferedSeconds
    }
}

/// The iPhone's music check: whether music and podcasts were heard to keep playing when always-on starts. False until
/// the by-hand check on a real iPhone; while false, the consent sheet says music may pause.
public enum AlwaysOnAudio {
    public static let musicVerified = false
}
