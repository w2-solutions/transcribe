import Foundation

public struct SpeakerSegment: Sendable, Hashable {
    public var speakerKey: SpeakerKey
    public var range: TimeRange
    public var quality: Float
    public init(speakerKey: SpeakerKey, range: TimeRange, quality: Float = 1) {
        self.speakerKey = speakerKey; self.range = range; self.quality = quality
    }
}

/// Which model decided when each person speaks (for logs and diagnostics; not persisted).
public enum SpeakerSeparator: String, Sendable, Equatable {
    case nemotron3          // NVIDIA Nemotron 3 Diarization (primary on the real engine)
    case communityOne       // pyannote community-1 offline pipeline (fallback)
    case unspecified        // fakes and older callers
}

public struct SpeakerSeparation: Sendable {
    public var segments: [SpeakerSegment]               // sorted by start; may overlap
    public var centroids: [SpeakerKey: VoiceVector]     // L2-normalised fallback vectors (may be empty)
    public var separator: SpeakerSeparator
    public init(segments: [SpeakerSegment], centroids: [SpeakerKey: VoiceVector],
                separator: SpeakerSeparator = .unspecified) {
        self.segments = segments; self.centroids = centroids; self.separator = separator
    }
}

/// Persisted label state of a speaker within one recording.
public enum SpeakerLabelState: String, Sendable, Codable, CaseIterable {
    case unnamed        // "Speaker N", dashed amber chip
    case suggested      // "Karan?" ask
    case autoLabelled   // matched automatically (filled chip + recognised badge)
    case named          // named/confirmed/corrected by the user
}

/// Speaker colour slots (redesign round 2, decision D4). The palette has 12 slots (`SpeakerPalette` in
/// TranscribeDesign): 0 to 5 are the app icon's six prism colours, the only ones ever assigned by default; 6 to 11 are
/// six more a person's colour can be set to on the Voice profile screen. A stored slot is an Int that syncs
/// (`VoiceProfile.colourSlot`, `RecordingSpeaker.colourSlot`); builds from before this round draw any slot modulo 6.
public enum SpeakerSlots {
    /// How many slots default assignment uses (0 to 5, the icon's colours).
    public static let defaultCount = 6
    /// How many slots the palette has (0 to 11).
    public static let paletteCount = 12

    /// Whether a person's colour can be set to `slot` (0 to 11).
    public static func isValid(_ slot: Int) -> Bool { (0..<paletteCount).contains(slot) }

    /// `slot` brought into the palette: 0 to 11 as is; anything else wraps (a negative wraps from the end).
    public static func wrapped(_ slot: Int) -> Int { ((slot % paletteCount) + paletteCount) % paletteCount }

    /// Whether `slot` is one default assignment may give (0 to 5).
    public static func isDefault(_ slot: Int) -> Bool { (0..<defaultCount).contains(slot) }
}
