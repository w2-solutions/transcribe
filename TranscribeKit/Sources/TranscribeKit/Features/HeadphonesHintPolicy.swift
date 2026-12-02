import Foundation
import TranscribeCore

/// When the recording window says "Use headphones so the other side isn't recorded twice." (redesign §5.6): only in a
/// Both recording, only while the Mac plays through its own speakers, and only while Mac audio has actually carried
/// sound in the last few seconds, so a quiet Mac never nags. Pure; `RecordingView` feeds it from the recorder's
/// system levels and its output-route poll.
public enum HeadphonesHintPolicy {
    /// How long after Mac audio last carried sound the hint stays.
    public static let recentWindow: TimeInterval = 5
    /// A Mac audio level above this is sound.
    public static let soundThreshold: Float = 0.02

    /// The last time Mac audio carried sound: `now` when this level is sound, else `previous`.
    public static func lastSound(previous: Date?, systemLevel: Float, now: Date) -> Date? {
        systemLevel > soundThreshold ? now : previous
    }

    public static func shows(sources: CaptureSources, outputIsBuiltInSpeakers: Bool, lastMacAudioSound: Date?,
                             now: Date) -> Bool {
        guard sources == .both, outputIsBuiltInSpeakers, let lastMacAudioSound else { return false }
        return now.timeIntervalSince(lastMacAudioSound) <= recentWindow
    }
}
