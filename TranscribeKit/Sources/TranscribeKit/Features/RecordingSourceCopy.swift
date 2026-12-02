import Foundation
import TranscribeCore

/// Every user-facing string about what a recording captures (Mac audio, 2026-11-26). Only the Mac offers a choice;
/// the iPhone records the microphone only and shows none of this, except the speaker wording, which a synced
/// recording can carry to any device.
public enum RecordingSourceCopy {
    /// The choice's name in Settings → Recording, the toolbar menu and File → Record From.
    public static func title(_ sources: CaptureSources) -> String {
        switch sources {
        case .microphone: "Microphone"
        case .both: "Microphone and Mac audio"
        case .macAudio: "Mac audio only"
        }
    }

    /// The SF Symbol for a choice.
    public static func symbol(_ sources: CaptureSources) -> String {
        switch sources {
        case .microphone: "mic"
        case .both: "waveform.and.mic"
        case .macAudio: "speaker.wave.2"
        }
    }

    /// Settings → Recording: the picker's title.
    public static let pickerTitle = "Record"

    /// The submenu in File, and the toolbar menu's header.
    public static let recordFromTitle = "Record From"

    /// Settings → Recording, under the picker.
    public static let footnote = "Mac audio is the sound of calls and other apps on this Mac. Choose Microphone to leave it out. Let people know you're recording."

    // MARK: First use of Mac audio

    public static let explainerTitle = "Record your Mac's audio"
    public static let explainerBody = "Transcribe records your microphone and your Mac's audio, so both sides of a call are in the recording. macOS will ask to let Transcribe record your Mac's audio. It's listed under Screen & System Audio Recording. Transcribe records sound only, never your screen, and keeps it with the recording like the microphone's audio."
    public static let explainerContinue = "Continue"
    public static let explainerCancel = "Cancel"
    /// The explainer's way out of Mac audio: records the microphone now and makes Microphone this Mac's setting.
    public static let explainerMicrophoneOnly = "Microphone Only"

    // MARK: A recording started without a window

    /// The second line of the notice when a shortcut or the menu bar started a recording of the microphone alone
    /// because the explainer has not been seen yet (it needs a window, which they never open from another app).
    public static let microphoneOnlyUntilExplained = "Microphone only. Record once in Transcribe to add Mac audio."

    // MARK: The recording window

    /// The source line under the date: what this recording captures.
    public static func sourceLine(_ sources: CaptureSources) -> String {
        switch sources {
        case .microphone: "Recording the microphone"
        case .both: "Recording the microphone and Mac audio"
        case .macAudio: "Recording Mac audio only"
        }
    }

    /// The captions of the two level meters in a Both recording.
    public static let micMeterCaption = "Microphone"
    public static let macAudioMeterCaption = "Mac audio"

    /// Both mode while the Mac's sound plays through its own speakers: the microphone hears the call as well.
    public static let headphonesHint = "Use headphones so the other side isn't recorded twice."

    /// Mac audio has been silent while another app plays sound (usually access turned off in Privacy & Security).
    public static let silentNote = "No sound from Mac audio. If you turned off access, allow Transcribe in Privacy & Security."
    public static let openPrivacySettings = "Open Privacy Settings"

    /// Mac audio stopped mid-recording; in Both mode the microphone carries on.
    public static let lostNote = "Mac audio stopped. Recording the microphone only."

    /// The status of a recording paused because its input went away: a Mac-audio-only recording pauses when Mac audio
    /// stops (the output device went away and the tap could not be rebuilt), and uses no microphone at all.
    public static func pausedRouteLost(_ sources: CaptureSources) -> String {
        sources == .macAudio ? "Paused · Mac audio stopped" : "Paused · microphone disconnected"
    }

    /// The note for a recording notice, by what the recording captures. A lost Mac audio stream in Mac-audio-only mode
    /// pauses the recording instead (the status says so), so it has no note.
    public static func note(_ notice: RecordingNotice?, sources: CaptureSources) -> String? {
        switch notice {
        case .systemAudioSilent?: silentNote
        case .systemAudioLost?: sources == .both ? lostNote : nil
        case .systemAudioRestored?, nil: nil
        }
    }

    // MARK: Microphone denied

    /// The microphone-denied sheet in Both mode: record Mac audio alone instead.
    public static let macAudioOnlyInstead = "Record Mac audio only"

    // MARK: Speakers

    /// A speaker heard through Mac audio (the glyph on its chip): its accessibility label.
    public static let heardThroughMacAudio = "Heard through Mac audio"
    public static let heardThroughMacAudioSymbol = "speaker.wave.2"

    /// The naming sheet of a speaker heard on both streams.
    public static let mixedNotLearned = "This voice was heard on both your microphone and Mac audio, so Transcribe won't learn it from this recording."
}

/// How "Start or stop a recording" (the global shortcut) and the menu bar's New Recording start one. They follow this
/// Mac's Record setting like the record button, with one difference: the first recording of Mac audio must show the
/// explainer, which needs a window, and they never open one while another app is in front.
public enum RecordingStartPlan: Equatable, Sendable {
    /// Record these sources now. `microphoneOnlyUntilExplained`: the setting includes Mac audio, but this recording
    /// captures the microphone alone because the explainer has not been seen; the notice says so.
    case record(CaptureSources, microphoneOnlyUntilExplained: Bool)
    /// Transcribe is in front: hand over to the main window, which shows the explainer and then records.
    case explainInWindow

    /// - Parameters:
    ///   - setting: this Mac's effective source (`AppSettings.effectiveRecordingSource`).
    ///   - explained: the Mac audio explainer has been accepted once (`AppSettings.macAudioExplained`).
    ///   - appActive: Transcribe is the app in front.
    public static func withoutWindow(setting: CaptureSources, explained: Bool, appActive: Bool) -> RecordingStartPlan {
        guard setting.includesSystemAudio, !explained else { return .record(setting, microphoneOnlyUntilExplained: false) }
        return appActive ? .explainInWindow : .record(.microphone, microphoneOnlyUntilExplained: true)
    }
}
