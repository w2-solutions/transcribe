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

    /// Settings → Recording: the picker's title (the same words as the menu's: "Record From"; it was "Default source"
    /// until the glass build of 2026-12-19).
    public static let pickerTitle = "Record From"

    /// Mac audio spelled out, where there is room to say what it is.
    public static let macAudioLong = "Mac audio (calls and other apps)"

    /// The submenu in File, and the toolbar menu's header.
    public static let recordFromTitle = "Record From"

    /// Settings → Recording, under the picker: what new recordings will capture with the default source chosen.
    public static func footnote(_ sources: CaptureSources) -> String {
        switch sources {
        case .both: footnote
        case .microphone: "New recordings use the microphone only. Let people know you’re recording."
        case .macAudio: "New recordings include your Mac’s audio (calls and other apps), without the microphone. Let people know you’re recording."
        }
    }

    /// The footnote for the default, Microphone and Mac audio.
    public static let footnote = "New recordings include your Mac’s audio (calls and other apps). Use headphones so the other side isn’t recorded twice. Let people know you’re recording."

    // MARK: The toolbar record control

    /// The record control's title.
    public static let recordTitle = "Record"

    /// The record control's help: "Record (Microphone and Mac audio) ⌘N".
    public static func recordHelp(_ sources: CaptureSources) -> String { "Record (\(title(sources))) ⌘N" }

    /// The record control's help while a dictation runs (it is disabled).
    public static let recordDisabledWhileDictating = "Finish dictating first."

    // MARK: First use of Mac audio

    public static let explainerTitle = "Record your Mac’s audio too"
    public static let explainerBody = "New recordings include the sound of calls and other apps as well as your microphone. macOS will ask to let Transcribe record your Mac’s audio. It’s listed under Screen & System Audio Recording. Transcribe records sound only, never your screen, and keeps it with the recording like the microphone’s audio."
    public static let explainerFootnote = "Let people know you’re recording. You can change this any time from the record button’s menu."
    public static let explainerContinue = "Continue"
    /// Records the microphone now and makes it the default; Mac audio is explained again if chosen later.
    public static let explainerMicrophoneOnly = "Microphone Only"
    public static let explainerCancel = "Cancel"

    /// The sidebar notice after a shortcut, the menu bar item or the call prompt recorded the microphone only because Mac audio had not
    /// been explained yet (`AppSettings.macAudioNeedsOK`).
    public static let needsOKNotice = "Mac audio needs a one-time OK"
    public static let needsOKHelp = "Click to allow Mac audio in new recordings."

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
    public static let headphonesHint = "Use headphones so the other side isn’t recorded twice."

    /// Mac audio has been silent while another app plays sound (usually access turned off in Privacy & Security).
    public static let silentNote = "No sound from Mac audio. If you turned off access, allow Transcribe in Privacy & Security."
    public static let openPrivacySettings = "Open Privacy Settings"

    /// Mac audio has been silent while another app plays sound and the Mac's output is muted, which silences Mac audio
    /// (measured 2026-12-01). No Privacy Settings: access is not the cause.
    public static let mutedNote = "Your Mac’s sound is muted, so Mac audio is recording silence. Unmute to record it."

    /// Mac audio stopped mid-recording; in Both mode the microphone carries on.
    public static let lostNote = "Mac audio stopped. Recording the microphone only."

    /// The microphone stopped mid-recording; in Both mode Mac audio carries on while it is tried again.
    public static let microphoneLostNote = "Your microphone stopped. Recording Mac audio until it’s back."

    /// The status of a recording paused because its input went away: a Mac-audio-only recording pauses when Mac audio
    /// stops (the output device went away and the tap could not be rebuilt), and uses no microphone at all.
    public static func pausedRouteLost(_ sources: CaptureSources) -> String {
        sources == .macAudio ? "Paused · Mac audio stopped" : "Paused · microphone disconnected"
    }

    /// The note for a recording notice, by what the recording captures. A lost Mac audio stream in Mac-audio-only mode
    /// pauses the recording instead (the status says so), so it has no note. Unmuted and restored take the note away.
    public static func note(_ notice: RecordingNotice?, sources: CaptureSources) -> String? {
        switch notice {
        case .systemAudioSilent?: silentNote
        case .systemAudioMuted?: mutedNote
        case .systemAudioLost?: sources == .both ? lostNote : nil
        case .microphoneLost?: sources == .both ? microphoneLostNote : nil
        case .systemAudioUnmuted?, .systemAudioRestored?, .microphoneRestored?, nil: nil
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
    public static let mixedNotLearned = "This voice was heard on both your microphone and Mac audio, so Transcribe won’t learn it from this recording."
}
