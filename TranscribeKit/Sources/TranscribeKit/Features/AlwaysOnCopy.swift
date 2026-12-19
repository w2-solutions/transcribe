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

    /// A long length, as Settings' summary and the long window's labels name it: whole hours from 10 h ("14 h"),
    /// `span` below ("1 h 14 min", "48 min").
    public static func longSpan(_ seconds: TimeInterval) -> String {
        guard seconds >= 10 * 3600 else { return span(seconds) }
        return "\(Int((seconds / 3600).rounded())) h"
    }

    // MARK: The window ("Keep sound for", Mac; issue #109)

    /// The window as the end of "the last …": "hour", "day", "7 days".
    public static func windowNoun(_ w: AlwaysOnWindow) -> String {
        switch w {
        case .hour: "hour"
        case .day: "day"
        case .week: "7 days"
        }
    }

    /// The window as an age: "an hour", "a day", "7 days" ("once it's older than a day").
    public static func windowAge(_ w: AlwaysOnWindow) -> String {
        switch w {
        case .hour: "an hour"
        case .day: "a day"
        case .week: "7 days"
        }
    }

    /// "Only the last hour is kept", "Only the last 7 days are kept".
    static func onlyTheLast(_ w: AlwaysOnWindow) -> String {
        "Only the last \(windowNoun(w)) \(w == .week ? "are" : "is") kept"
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
            // The hour's buffer reaches at most an hour; a longer window (Mac) reaches further ("last 14 h").
            if Int((bufferedSeconds / 60).rounded()) == 60 { return "Listening · last hour" }
            return "Listening · last \(longSpan(bufferedSeconds))"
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
    ///
    /// The Mac's second paragraph names its window ("Keep sound for", issue #109): with the hour it says that a longer
    /// time can be chosen in Settings, so it never reads as the most that can ever be kept.
    public static func consentParagraphs(platform: DevicePlatform, musicVerified: Bool,
                                         window: AlwaysOnWindow = .hour) -> [String] {
        let noun = platform.noun
        if platform == .mac {
            let kept = window == .hour
                ? "Only the last hour of sound is kept, on this Mac, unless you choose up to 7 days in Settings."
                : "The last \(windowNoun(window)) of sound \(window == .week ? "are" : "is") kept, on this Mac (Keep sound for, in Settings)."
            return [
                "This Mac's built-in microphone stays on while Transcribe is open, even with AirPods or a headset connected. The orange dot in the menu bar shows the whole time.",
                "\(kept) Older sound is deleted while Transcribe runs, or the next time it opens, unless you save it or Keep going keeps it.",
                "Nothing is turned into text, synced, used to learn voices or shared with AI apps until you save it. Saving, and Keep going, make a normal recording.",
                "It pauses while the Mac sleeps or another user is using it, and while you record or dictate. It starts again when Transcribe opens. Mac audio is never recorded by always-on.",
                Self.law,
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

    /// The law, last on both consent sheets.
    static let law = "Recording people without their agreement is against the law in many places, including most of Australia. Tell people when Transcribe is listening."

    // MARK: Settings

    public static let settingsHeader = "Always-on"
    public static let settingsToggle = "Always-on listening"

    /// The footnote under the switch. While on with Keep going on (`keepGoing`), it says that nothing is deleted. It
    /// names the window (an hour; the Mac's "Keep sound for"), and that turning it off asks what to do with what was not
    /// saved (issue #109).
    public static func settingsFootnote(on: Bool, keepGoing: Bool = false, platform: DevicePlatform,
                                        window: AlwaysOnWindow = .hour) -> String {
        if on, keepGoing {
            return "Listening with the built-in microphone, even with AirPods connected. Keep going is on, so nothing is deleted until you turn it off. Turning this off saves what Keep going kept."
        }
        return on
            ? "Listening with the built-in microphone, even with AirPods connected. \(onlyTheLast(window)) on this \(platform.noun). Turning this off asks whether to delete what wasn’t saved or keep it until it expires."
            : "Keeps the last \(windowNoun(window)) of sound from this \(platform.noun)'s built-in microphone, so you can save something after it's said. Nothing is turned into text or synced until you save it."
    }

    /// The footnote while always-on is off and still keeps sound it held (Keep Until It Expires).
    public static func keptWhileOffFootnote(window: AlwaysOnWindow) -> String {
        "Always-on is off. The sound it kept is deleted once it's older than \(windowAge(window)). Until then you can save it, or delete it now."
    }

    /// Settings' line on what the buffer holds: "Holding 14 h · 520 MB · oldest yesterday 9:05 am". Nil while it
    /// holds nothing.
    public static func held(_ summary: BufferSummary, now: Date, locale: Locale = .current,
                            timeZone: TimeZone = .current) -> String? {
        guard summary.audioSeconds > 0, let oldest = summary.oldest else { return nil }
        let when = relativeTime(oldest, now: now, locale: locale, timeZone: timeZone)
        return "Holding \(longSpan(summary.audioSeconds)) · \(size(summary.bytes)) · oldest \(when)"
    }

    /// A size on disk: "under 1 MB", "520 MB", "1.2 GB".
    public static func size(_ bytes: Int64) -> String {
        if bytes < 1_000_000 { return "under 1 MB" }
        if bytes < 1_000_000_000 { return "\(Int((Double(bytes) / 1_000_000).rounded())) MB" }
        return String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }

    /// "today 9:05 am", "yesterday 9:05 am", "Mon 9:05 am" (within the week), else "12 Dec 9:05 am".
    public static func relativeTime(_ date: Date, now: Date, locale: Locale = .current,
                                    timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        let time = DisplayFormat.time(date, locale: locale, timeZone: timeZone)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "today \(time)"
        case 1: return "yesterday \(time)"
        case 2...6:
            let f = DateFormatter(); f.locale = locale; f.timeZone = timeZone; f.dateFormat = "EEE"
            return "\(f.string(from: date)) \(time)"
        default: return "\(DisplayFormat.dayMonth(date, locale: locale, timeZone: timeZone)) \(time)"
        }
    }

    /// Save… (Settings → Always-on): opens the always-on panel to save from what is kept.
    public static let saveKept = "Save…"
    /// Delete All (Settings → Always-on) and its confirmation.
    public static let deleteAll = "Delete All"
    public static let deleteAllTitle = "Delete all unsaved sound?"
    public static func deleteAllMessage(heldSeconds: TimeInterval, platform: DevicePlatform) -> String {
        "The \(longSpan(heldSeconds)) of sound always-on kept on this \(platform.noun) is deleted now. Recordings you saved stay."
    }

    // MARK: "Keep sound for" (Mac)

    public static let windowTitle = "Keep sound for"

    /// A choice of the picker: "1 hour", "1 day", "7 days".
    public static func windowOption(_ w: AlwaysOnWindow) -> String {
        switch w {
        case .hour: "1 hour"
        case .day: "1 day"
        case .week: "7 days"
        }
    }

    public static let windowFootnote = "Sound that isn't saved is deleted once it's older than this. A longer time keeps more of other people's speech on this Mac, using about 36 MB for each hour of listening. Above 10 GB, or with under 5 GB free, the oldest sound is deleted sooner."

    /// The window consent sheet, before raising "Keep sound for" above an hour (Not Now is the default; Return never
    /// confirms).
    public static func windowConsentTitle(_ w: AlwaysOnWindow) -> String { "Keep sound for \(windowOption(w))?" }

    public static func windowConsentParagraphs(_ w: AlwaysOnWindow) -> [String] {
        [
            "Always-on will keep up to \(windowOption(w)) of sound from this Mac's built-in microphone, not only the last hour. That includes other people's speech.",
            "It stays on this Mac, and nothing is turned into text, synced, used to learn voices or shared with AI apps until you save it. You can save it, or delete all of it, in Settings → Always-on.",
            Self.law,
        ]
    }

    /// "Keep for 1 Day", "Keep for 7 Days".
    public static func windowConsentConfirm(_ w: AlwaysOnWindow) -> String {
        "Keep for \(windowOption(w).capitalized)"
    }

    // MARK: Turning off (issue #109)

    /// The question when always-on is turned off while it holds sound: "Always-on holds 3 h 20 min of sound that
    /// isn't saved."
    public static func offQuestionTitle(heldSeconds: TimeInterval) -> String {
        "Always-on holds \(longSpan(heldSeconds)) of sound that isn't saved."
    }

    public static func offQuestionMessage(window: AlwaysOnWindow) -> String {
        "Keep it, and it's deleted once it's older than \(windowAge(window)). Until then you can save it, or delete it, in Settings → Always-on."
    }

    public static let offKeep = "Keep Until It Expires"
    public static let offDelete = "Delete Now"
    public static let offCancel = "Cancel"

    /// iPhone, while notifications are denied.
    public static let notificationsDenied = "Notifications are off, so Transcribe can't tell you when always-on is paused."

    // MARK: Panel

    public static let panelTitle = "Always-on"
    public static let keepGoingTitle = "Keep going"
    public static let turnOff = "Turn Off Always-On"

    /// A save button: "Last 5 min", "Last 15 min", "Last hour", "All 7 min"; with a window over an hour, "All 14 h".
    public static func saveButton(_ choice: SaveChoiceValue) -> String {
        if choice.all { return choice.minutes > 60 ? "All \(longSpan(Double(choice.minutes) * 60))" : "All \(choice.minutes) min" }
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

    /// The footnote under the Keep going switch (issue #108's rewrite, 2026-12-19): what it keeps instead of the
    /// window, that a "break" is time Transcribe was not listening (not silence), and that turning Keep going off (not
    /// always-on) saves one recording.
    public static func keepGoingFootnote(window: AlwaysOnWindow = .hour, platform: DevicePlatform) -> String {
        let example = platform == .mac ? "for example the Mac was in sleep mode" : "for example Transcribe was closed"
        return "Keep going keeps everything instead of deleting sound after \(windowAge(window)). It saves a recording every 3 hours of audio, and whenever Transcribe stopped listening for an hour or more (\(example)), then carries on. Turning Keep going off saves what it has kept as one recording."
    }

    /// The line by the save buttons (issue #108): how far back the buffer reaches, and that a save is a copy.
    public static func saveButtonsNote(window: AlwaysOnWindow) -> String {
        "Always-on holds the last \(windowNoun(window)). Saving keeps a copy of the last few minutes and leaves everything else as it is."
    }

    // MARK: Choose Span… (Mac panel)

    public static let chooseSpan = "Choose Span…"
    public static let spanTitle = "Save a span"
    public static let spanFrom = "From"
    public static let spanTo = "To"
    public static let spanSave = "Save"
    public static let spanCancel = "Cancel"

    /// Under the two pickers: how much sound the span holds ("2 h 10 min of sound"), that a long one is saved in
    /// parts, or why it cannot be saved.
    public static func spanNote(audioSeconds: TimeInterval) -> String {
        guard audioSeconds + 1e-9 >= AlwaysOnBuffer.minSaveAudio else {
            return "Choose a span with at least 3 seconds of sound."
        }
        let length = "\(audioSeconds < 60 ? "Under 1 min" : longSpan(audioSeconds)) of sound."
        guard audioSeconds > AlwaysOnBuffer.keepPartAudio else { return length }
        return "\(length) It's saved as recordings of up to 3 hours each."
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

    /// After Choose Span… (or an All over 3 h): "Saved 2 h 10 min", "Saved 7 h 12 min as 3 recordings", and, when
    /// always-on was not listening for part of it, "… Always-on wasn't listening for 4 min of it."
    public static func toastSavedSpan(audioSeconds: TimeInterval, missedSeconds: TimeInterval,
                                      parts: Int) -> AlwaysOnToastCopy {
        var text = "Saved \(longSpan(audioSeconds))"
        if parts > 1 { text += " as \(parts) recordings" }
        if missedSeconds >= missedSecondsShown {
            let missed = missedSeconds < 60 ? "1 min" : longSpan(missedSeconds)
            text += ". Always-on wasn't listening for \(missed) of it."
        }
        return AlwaysOnToastCopy(text: text, offersOpen: true)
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
