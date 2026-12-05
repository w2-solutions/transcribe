import Foundation

/// How much of a recording a person gets (`sharing.md`): its summary; its transcript and summary; or its audio,
/// transcript and summary. Ordered, so the effective level of several rules is the highest. The raw value is stored in
/// `ShareRule.levelRaw` and synced as the rule's `level`, so it must never change; an unknown value (from a newer
/// build) reads as nil and makes the rule inactive here.
public enum ShareLevel: String, CaseIterable, Sendable, Codable, Comparable {
    case summary, transcript, audio

    private var rank: Int {
        switch self {
        case .summary: 0
        case .transcript: 1
        case .audio: 2
        }
    }

    public static func < (a: ShareLevel, b: ShareLevel) -> Bool { a.rank < b.rank }

    /// The copy carries the transcript and the speakers (transcript level or higher).
    public var includesTranscript: Bool { self >= .transcript }
    /// The copy carries the audio: a pointer to the owner's one copy in the `Audio` zone.
    public var includesAudio: Bool { self == .audio }
}
