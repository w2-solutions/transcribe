import Foundation
import TranscribeCore

/// One section of the Voices screen's "Group by tag" (V11, `voice-tags.md`): a tag and the saved voices carrying it,
/// or "No tag" (`tag == nil`) for saved voices carrying none of the tags there are.
public struct VoiceTagSection: Identifiable {
    /// nil: the "No tag" section, always last.
    public let tag: Tag?
    public let voices: [SavedVoiceRow]
    /// The tag's id; nil for "No tag".
    public var id: UUID? { tag?.id }

    public init(tag: Tag?, voices: [SavedVoiceRow]) {
        self.tag = tag
        self.voices = voices
    }
}

/// The Voices screen's tag chips, filter and "Group by tag" (V11, `voice-tags.md`), built as the Library's
/// (`LibraryQuery.groupedByTag`). Tags only sort and show voices here: nothing in matching reads them. Main-actor
/// only, because it reads `Tag` models.
@MainActor
public enum VoiceTagGrouping {
    /// The tags to offer as chips: those at least one of the saved voices carries, in display order
    /// (`Folder.displayOrder`). A tag only recordings carry is left out, so a chip never filters to nothing.
    public static func chipTags(_ voices: [SavedVoiceRow], tags: [Tag]) -> [Tag] {
        let carried = Set(voices.flatMap(\.tagIDs))
        return tags.filter { carried.contains($0.id) && !$0.isSpace }.sorted(by: Folder.displayOrder)   // V11: never a space
    }

    /// The saved voices carrying the tag, in their incoming order; all of them for nil.
    public static func filtered(_ voices: [SavedVoiceRow], tagID: UUID?) -> [SavedVoiceRow] {
        guard let tagID else { return voices }
        return voices.filter { $0.tagIDs.contains(tagID) }
    }

    /// One section per tag that holds at least one of the voices, in display order, then "No tag" (`tag == nil`) last
    /// for voices with no tag among `tags` (ids of tags that have not arrived count as none). A voice with several
    /// tags appears in each of its sections; voices keep their incoming order in every section. Empty sections are
    /// left out.
    public static func sections(_ voices: [SavedVoiceRow], tags: [Tag]) -> [VoiceTagSection] {
        let byID = Dictionary(tags.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var members: [UUID: [SavedVoiceRow]] = [:]
        var untagged: [SavedVoiceRow] = []
        for v in voices {
            let known = Set(v.tagIDs).filter { byID[$0] != nil }
            if known.isEmpty { untagged.append(v) }
            for id in known { members[id, default: []].append(v) }
        }
        var sections = byID.values.sorted(by: Folder.displayOrder).compactMap { tag in
            members[tag.id].map { VoiceTagSection(tag: tag, voices: $0) }
        }
        if !untagged.isEmpty { sections.append(VoiceTagSection(tag: nil, voices: untagged)) }
        return sections
    }

    /// How many of the saved voices carry each tag. Tags no voice carries are absent (read them as 0).
    public static func counts(_ profiles: [VoiceProfile]) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for p in profiles { for id in p.tagIDSet { counts[id, default: 0] += 1 } }
        return counts
    }
}

/// The Voices screen's and the voice profile's tag wording (V11, `voice-tags.md`). The tag picker's own strings are
/// `TagCopy`.
public enum VoiceTagCopy {
    /// "1 voice", "3 voices": a tag's count in the picker opened from a voice profile.
    public static func count(_ n: Int) -> String { n == 1 ? "1 voice" : "\(n) voices" }

    /// A grouped Voices section header's VoiceOver label: "Work, 2 voices", or "No tag, 1 voice".
    public static func sectionAccessibilityLabel(_ title: String?, count: Int) -> String {
        "\(title ?? TagCopy.noTag), \(Self.count(count))"
    }

    /// The section header button's VoiceOver hint: what a tap does now.
    public static func sectionAccessibilityHint(isCollapsed: Bool) -> String {
        isCollapsed ? "Shows these voices" : "Hides these voices"
    }

    /// A voice profile's tag chip's VoiceOver hint: the chip filters the Voices list.
    public static func chipHint(_ title: String) -> String { "Shows voices tagged \(title)" }

    /// The chip's context menu: "Show voices tagged Work" (Mac "Show Voices Tagged Work").
    public static func showVoicesTagged(_ title: String, mac: Bool) -> String {
        mac ? "Show Voices Tagged \(title)" : "Show voices tagged \(title)"
    }
}
