import Foundation
import TranscribeCore

/// A toast after a save: its text and which buttons it offers (Open goes to the saved recording, Delete removes it).
public struct AlwaysOnToastCopy: Sendable, Equatable {
    public var text: String
    public var offersOpen: Bool
    public var offersDelete: Bool

    public init(text: String, offersOpen: Bool = false, offersDelete: Bool = false) {
        self.text = text; self.offersOpen = offersOpen; self.offersDelete = offersDelete
    }
}

/// Every string of always-on listening (design §11), platform-aware through `DevicePlatform`. The privacy sentence is
/// `DeviceCopy`'s (`alwaysOn`), and the menu bar's item titles are `MenuBarCopy`'s.
public enum AlwaysOnCopy {
    // MARK: Durations

    /// A length of audio: "under 1 min", "48 min", "1 h 14 min", "3 h" (to the nearest minute).
    public static func span(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return "under 1 min" }
        let minutes = Int((seconds / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    // MARK: Status (pill, panel, menu bar, Settings)

    /// The status line. Listening says how far back the buffer reaches ("Listening · last 48 min", "Listening · last
    /// hour", "Listening · under 1 min" just after it starts), or, with Keep going on, how much it keeps ("Keep going · 1 h 12 min kept").
    public static func status(_ s: AlwaysOnStatus, keepGoing: Bool, keptSeconds: TimeInterval,
                              bufferedSeconds: TimeInterval, platform: DevicePlatform) -> String {
        switch s {
        case .off: return "Off"
        case .unavailable: return "Not available"
        case .starting: return "Starting…"
        case .listening:
            if keepGoing { return "Keep going · \(span(keptSeconds)) kept" }
            if bufferedSeconds < 60 { return "Listening · under 1 min" }
            if Int((bufferedSeconds / 60).rounded()) >= 60 { return "Listening · last hour" }
            return "Listening · last \(span(bufferedSeconds))"
        case .paused(let kind): return paused(kind, platform: platform)
        case .needsYou: return "Paused · open Transcribe to listen"
        }
    }

    static func paused(_ kind: AlwaysOnStatus.PauseKind, platform: DevicePlatform) -> String {
        switch kind {
        case .recording: "Paused while recording"
        case .dictating: "Paused while dictating"
        case .asleep: "Paused while the \(platform.noun) sleeps"
        case .userSwitched: "Paused · another user is using this \(platform.noun)"
        case .lowPower: "Paused · Low Power Mode"
        case .hot: "Paused · \(platform.noun) is hot"
        case .storage: "Paused · storage almost full"
        // Not "call in progress": an interruption can come from any app that takes the microphone (owner, 2026-11-28).
        case .call: "Paused · a call or another app has the microphone"
        case .micSilent: "Paused · built-in microphone is off"
        case .retrying: "Paused · trying again"
        }
    }

    /// A second line under the status, where one helps: "Saving…" while a save is written (it wins), and the Mac's
    /// silent microphone, most likely a closed lid.
    public static func statusNote(_ s: AlwaysOnStatus, platform: DevicePlatform, saving: Bool = false) -> String? {
        if saving { return Self.saving }
        return s == .paused(.micSilent) && platform == .mac ? "The Mac's lid may be closed." : nil
    }

    /// The second line while a save (or Keep going's) is being written, which can take seconds for hours of audio: the
    /// controls are greyed out meanwhile, and this says why.
    public static let saving = "Saving…"

    // MARK: Unavailable

    /// Why always-on cannot run, under the status (Settings, the panel).
    public static func unavailableFootnote(_ u: AlwaysOnStatus.Unavailable, platform: DevicePlatform) -> String {
        switch u {
        case .noBuiltInMic: "This \(platform.noun) has no built-in microphone, so always-on can't run here."
        case .otherCopy: "Always-on runs in the other copy of Transcribe that's open."
        case .micDenied:
            "Transcribe can't use the microphone. Allow it in \(platform == .mac ? "System Settings" : "Settings")."
        case .cannotMix: "Always-on can't run beside other audio on this \(platform.noun), so it's off."
        case .debugBuild: "Always-on is off in Debug builds. Launch with -alwaysOnDebug to try it."
        }
    }

    // MARK: Consent sheet

    public static let consentTitle = "Always-on listening"
    public static let consentTurnOn = "Turn On"
    public static let consentNotNow = "Not Now"

    /// The consent sheet's paragraphs, shown once per device before the first enable. The iPhone's says it notifies
    /// when an interruption pauses it, and, until music was checked to keep playing (`musicVerified`), that music may
    /// pause. The Mac's names AI apps and Mac audio and promises no notification.
    public static func consentParagraphs(platform: DevicePlatform, musicVerified: Bool) -> [String] {
        let noun = platform.noun
        let law = "Recording people without their agreement is against the law in many places, including most of Australia. Tell people when Transcribe is listening."
        if platform == .mac {
            return [
                "This Mac's built-in microphone stays on while Transcribe is open, even with AirPods or a headset connected. The orange dot in the menu bar shows the whole time.",
                "Only the last hour of sound is kept, on this Mac. Older sound is deleted while Transcribe runs, or the next time it opens, unless you save it or Keep going keeps it.",
                "Nothing is turned into text, synced, used to learn voices or shared with AI apps until you save it. Saving, and Keep going, make a normal recording.",
                "It pauses while the Mac sleeps or another user is using it, and while you record or dictate. It starts again when Transcribe opens. Mac audio is never recorded by always-on.",
                law,
            ]
        }
        var paragraphs = [
            "Your \(noun)'s built-in microphone stays on while Transcribe is open or in the background, even with AirPods connected. The orange dot shows the whole time.",
            "Only the last hour of sound is kept, on this \(noun). Older sound is deleted while Transcribe runs, or the next time it opens, unless you save it or Keep going keeps it.",
            "Nothing is turned into text, synced or used to learn voices until you save it. Saving, and Keep going, make a normal recording.",
            "It pauses for calls, Low Power Mode, a hot \(noun), low storage and while you record. If a call or another app pauses it, Transcribe sends a notification so you can turn it back on. After a restart or an update, open Transcribe to listen again.",
        ]
        if !musicVerified { paragraphs.append("Music and podcasts may pause when it starts.") }
        paragraphs.append(law)
        return paragraphs
    }

    // MARK: Settings

    public static let settingsHeader = "Always-on"
    public static let settingsToggle = "Always-on listening"

    /// The footnote under the switch. While on with Keep going on (`keepGoing`), it says that nothing is deleted.
    public static func settingsFootnote(on: Bool, keepGoing: Bool = false, platform: DevicePlatform) -> String {
        if on, keepGoing {
            return "Listening with the built-in microphone, even with AirPods connected. Keep going is on, so nothing is deleted until you turn it off. Turning this off saves what Keep going kept."
        }
        return on
            ? "Listening with the built-in microphone, even with AirPods connected. Only the last hour is kept on this \(platform.noun). Turning this off deletes what wasn’t saved."
            : "Keeps the last hour of sound from this \(platform.noun)'s built-in microphone, so you can save something after it's said. Nothing is turned into text or synced until you save it."
    }

    /// iPhone, while notifications are denied.
    public static let notificationsDenied = "Notifications are off, so Transcribe can't tell you when always-on is paused."

    // MARK: Panel

    public static let panelTitle = "Always-on"
    public static let keepGoingTitle = "Keep going"
    public static let turnOff = "Turn Off Always-On"

    /// A save button: "Last 5 min", "Last 15 min", "Last hour", "All 7 min".
    public static func saveButton(_ choice: SaveChoiceValue) -> String {
        if choice.all { return "All \(choice.minutes) min" }
        return choice.minutes == 60 ? "Last hour" : "Last \(choice.minutes) min"
    }

    /// The typed save's row reads "Last [ 10 ] min" with a Save button.
    public static let customSavePrefix = "Last"
    public static let customSaveUnit = "min"
    public static let customSaveButton = "Save"
    /// The field's prompt while it is empty, and its VoiceOver label.
    public static let customSavePrompt = "0"
    public static let customSaveFieldLabel = "Minutes to save"

    /// The line under the typed save's row when what was typed cannot be saved; nil otherwise.
    public static func customSaveHint(_ entry: CustomSave.Entry) -> String? {
        switch entry {
        case .empty, .valid: nil
        case .tooLong(let max): "Always-on has only the last \(max) min. Enter \(max) or less."
        case .notANumber(let max): "Enter a number of minutes, from 1 to \(max)."
        }
    }

    /// The footnote under the Keep going switch. `since` is Keep going's start while it is on ("since 9:05 am"); off,
    /// it names no time.
    public static func keepGoingFootnote(since: Date?, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let saves = since.map { "everything since \(DisplayFormat.time($0, locale: locale, timeZone: timeZone))" }
            ?? "everything it kept"
        return "Nothing is deleted while this is on. Turning it off saves \(saves) as a recording. Every 3 hours, and after a break of an hour or more, it saves a recording and carries on."
    }

    /// iPhone only: what happens to a recording saved in the background (it is parked until the app is in front).
    public static func backgroundProcessingFootnote(platform: DevicePlatform) -> String? {
        platform == .mac ? nil : "Recordings saved while Transcribe is in the background are transcribed when you open it."
    }

    // MARK: Toasts

    public static let toastOpen = "Open"
    public static let toastDelete = "Delete"

    /// From how many missed seconds a save says always-on was not listening for part of it (the toast, and the Mac
    /// menu bar's HUD).
    public static let missedSecondsShown: TimeInterval = 30

    /// After Save: "Saved the last 15 min", or, when always-on was not listening for part of it, "Saved 11 min.
    /// Always-on wasn't listening for 4 min of it."
    public static func toastSaved(_ choice: SaveChoiceValue, audioSeconds: TimeInterval,
                                  missedSeconds: TimeInterval) -> AlwaysOnToastCopy {
        if missedSeconds >= missedSecondsShown {
            let missed = missedSeconds < 60 ? "1 min" : span(missedSeconds)
            return AlwaysOnToastCopy(text: "Saved \(span(audioSeconds)). Always-on wasn't listening for \(missed) of it.",
                                     offersOpen: true)
        }
        let what = !choice.all && choice.minutes == 60 ? "the last hour" : "the last \(choice.minutes) min"
        return AlwaysOnToastCopy(text: "Saved \(what)", offersOpen: true)
    }

    /// Keep going saved a part (every 3 h, or before a break of an hour) and carries on.
    public static func toastKeepGoingPart(audioSeconds: TimeInterval) -> AlwaysOnToastCopy {
        AlwaysOnToastCopy(text: "Keep going saved \(span(audioSeconds)). Still keeping.", offersOpen: true)
    }

    /// Keep going was turned off (or always-on with it) and saved what it kept.
    public static func toastKeepGoingEnded(audioSeconds: TimeInterval) -> AlwaysOnToastCopy {
        AlwaysOnToastCopy(text: "Saved \(span(audioSeconds))", offersOpen: true, offersDelete: true)
    }

    public static let nothingToSave = AlwaysOnToastCopy(text: "Nothing to save yet")

    /// A save that failed for another reason (a write or store error); nothing was kept of it.
    public static let toastSaveFailed = AlwaysOnToastCopy(text: "Couldn't save. Try again.")

    public static func toastNotEnoughSpace(platform: DevicePlatform) -> AlwaysOnToastCopy {
        AlwaysOnToastCopy(text: "Not enough space to save. Free up space on this \(platform.noun) and try again.")
    }

    /// Always-on was turned off, but what Keep going kept could not be saved: that audio alone is kept, and the save
    /// is tried again the next time Transcribe opens.
    public static func toastKeepGoingNotSaved(notEnoughSpace: Bool, platform: DevicePlatform) -> AlwaysOnToastCopy {
        let why = notEnoughSpace
            ? "Not enough space to save what Keep going kept. Free up space on this \(platform.noun)"
            : "Couldn't save what Keep going kept"
        return AlwaysOnToastCopy(text: "Always-on is off. \(why), and Transcribe tries again the next time it opens.")
    }

    // MARK: Notifications (iPhone)

    /// A notification's title and body. An interruption uses general wording (owner, 2026-11-28): iOS does not say
    /// whether a call or another app took the microphone.
    public static func notification(_ kind: AlwaysOnNotice.Kind,
                                    platform: DevicePlatform = .iPhone) -> (title: String, body: String) {
        let noun = platform.noun
        switch kind {
        case .call: return ("Always-on paused", "A call or another app needed the microphone. Tap to listen again.")
        case .lowPower:
            return ("Always-on paused for Low Power Mode", "Open Transcribe with Low Power Mode off to listen again.")
        case .hot: return ("Always-on paused: \(noun) is hot", "Open Transcribe once it has cooled down to listen again.")
        case .storage:
            return ("Always-on paused: \(noun) storage is almost full", "Free up space, then open Transcribe to listen again.")
        case .stopped: return ("Always-on stopped", "Tap to listen again.")
        case .relaunched: return ("Always-on is off", "Open Transcribe to listen again.")
        }
    }
}
