import Foundation
import TranscribeCore

/// Tags on saved voices (V11, `voice-tags.md`). The Voices screen's chips, filter and "Group by tag" went with that
/// screen at the swap of 2026-12-16; what is left is what the tag picker still shows. Tags never change matching.
/// Main-actor only, because it reads `VoiceProfile` models.
@MainActor
public enum VoiceTagGrouping {
    /// How many of the saved voices carry each tag. Tags no voice carries are absent (read them as 0).
    public static func counts(_ profiles: [VoiceProfile]) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for p in profiles { for id in p.tagIDSet { counts[id, default: 0] += 1 } }
        return counts
    }
}

/// The tag wording that counts voices (V11, `voice-tags.md`). The tag picker's own strings are `TagCopy`.
public enum VoiceTagCopy {
    /// "1 voice", "3 voices": a tag's count in the picker opened from a voice profile.
    public static func count(_ n: Int) -> String { n == 1 ? "1 voice" : "\(n) voices" }
}
