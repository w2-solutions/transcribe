import Foundation

/// When the Mac app keeps the Mac awake (`CaptureActivity`: a user-initiated activity with idle system sleep
/// disabled), and the reason it gives macOS (shown by `pmset -g assertions`). Pure, so the rule is tested here.
///
/// Playback counts only while always-on holds the microphone: always-on sets `kAudioHardwarePropertySleepingIsAllowed`
/// to 1 for its capture's life, and that HAL property covers every audio IO of the process, the player's output
/// included, so without an activity of its own a recording played while always-on listens would no longer stop idle
/// sleep. With always-on not listening, coreaudiod's own IO assertion keeps the Mac awake during playback, as before
/// always-on, and nothing is added.
public enum KeepAwake {
    public static let recordingReason = "Recording a conversation"
    public static let playingReason = "Playing a recording"

    /// The reason to keep the Mac awake, or nil to let it sleep. A recording or a dictation comes first.
    public static func reason(recording: Bool, dictating: Bool, playing: Bool, alwaysOnHolds: Bool) -> String? {
        if recording || dictating { return recordingReason }
        if playing, alwaysOnHolds { return playingReason }
        return nil
    }
}
