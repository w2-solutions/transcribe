import Foundation
import TranscribeCore

/// One tag as the tag picker lists it.
public struct TagOption: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    /// How many recordings carry it; in the picker opened from a voice profile, how many saved voices (V11).
    public var count: Int
    /// The recordings being tagged all carry it (apply mode).
    public var isApplied: Bool
    public var createdAt: Date

    public init(id: UUID, name: String, count: Int = 0, isApplied: Bool = false, createdAt: Date) {
        self.id = id; self.name = name; self.count = count; self.isApplied = isApplied; self.createdAt = createdAt
    }

    /// A stored tag, with how many recordings carry it and whether the recordings being tagged all do.
    @MainActor public init(_ tag: Folder, count: Int, isApplied: Bool) {
        self.init(id: tag.id, name: tag.name, count: count, isApplied: isApplied, createdAt: tag.createdAt)
    }

    /// The tag's own emoji, or nil (`TagName.split`).
    public var emoji: String? { TagName.split(name).emoji }
    /// The name without its emoji ("Work").
    public var title: String { TagName.split(name).title }
    /// The emoji the tag draws: its own, else its default (as `Folder.displayEmoji`).
    public var displayEmoji: String { emoji ?? TagName.defaultEmoji(title: title, id: id) }

    /// `Folder.displayOrder` for options: by title (`localizedStandardCompare`), then oldest first at millisecond
    /// precision, then by id, so the picker lists tags in the order the rest of the app does.
    public static func displayOrder(_ a: TagOption, _ b: TagOption) -> Bool {
        switch a.title.localizedStandardCompare(b.title) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame:
            let ma = SyncMillis.millis(a.createdAt), mb = SyncMillis.millis(b.createdAt)
            return ma != mb ? ma < mb : a.id.uuidString < b.id.uuidString
        }
    }
}

/// What renaming a tag to a typed name does (redesign §5.9): nothing, a rename, a merge into the tag that already
/// has that name (the store merges on a taken name), or nothing allowed (empty or too long).
public enum TagRenameOutcome: Equatable, Sendable {
    case unchanged
    case rename(String)
    case merge(intoID: UUID, name: String)
    case invalid
}

/// The tag picker's list and its "Create “x”" row (redesign §4.4, §5.9). Pure; the view owns the query text.
public struct TagPickerModel: Sendable, Equatable {
    public enum Mode: Sendable, Equatable {
        /// Tagging recordings: applied tags come first.
        case apply
        /// Settings-style management: every tag in display order.
        case manage
    }

    /// The longest tag name, in characters (`Folder.maxNameLength`).
    public static let maxLength = 40

    public var options: [TagOption]
    public var query: String
    public var mode: Mode

    public init(options: [TagOption], query: String, mode: Mode) {
        self.options = options; self.query = query; self.mode = mode
    }

    /// The query trimmed and cut at 40 characters.
    public var trimmedQuery: String {
        Self.clamp(query.trimmingCharacters(in: .whitespacesAndNewlines)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The options to list: with a query, the titles that start with it (by `Folder.titleKey`, so a typed emoji is
    /// ignored) before those that contain it; in apply mode the applied tags first. Each part in display order.
    public var visibleOptions: [TagOption] {
        let key = Folder.titleKey(trimmedQuery)
        let matching = key.isEmpty ? options : options.filter { Folder.titleKey($0.name).contains(key) }
        func rank(_ option: TagOption) -> Int {
            var rank = 0
            if mode == .apply, !option.isApplied { rank += 2 }
            if !key.isEmpty, !Folder.titleKey(option.name).hasPrefix(key) { rank += 1 }
            return rank
        }
        return matching.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            return ra != rb ? ra < rb : TagOption.displayOrder(a, b)
        }
    }

    /// The name of the "Create “x”" row: the trimmed query, when it has a title and no tag already has that name or
    /// title (typing "work" finds "💼 Work"; see `exactMatch`).
    public var createName: String? {
        let name = trimmedQuery
        guard !TagName.split(name).title.isEmpty else { return nil }
        return exactMatch == nil ? name : nil
    }

    /// The tag the query names exactly, by name or by title ("work" and "💼 work" both find "💼 Work"): Return toggles
    /// it instead of creating a tag. The oldest when several match.
    public var exactMatch: TagOption? {
        let name = trimmedQuery
        guard !name.isEmpty else { return nil }
        return options.filter { Folder.sameTag($0.name, name) }.min { a, b in
            let ma = SyncMillis.millis(a.createdAt), mb = SyncMillis.millis(b.createdAt)
            return ma != mb ? ma < mb : a.id.uuidString < b.id.uuidString
        }
    }

    /// Cuts text at 40 characters: every tag text field applies this as the user types, so no "too long" error exists.
    public static func clamp(_ text: String) -> String {
        text.count > maxLength ? String(text.prefix(maxLength)) : text
    }

    /// Renaming tag `id` to `name` (a title, or a name with its own emoji): invalid when the title is empty or over 40
    /// characters; unchanged when the result is the tag's own name; a merge when another tag already has that name or
    /// title (`Folder.sameTag`); otherwise a rename (a change of case only is a rename). The tag keeps its emoji unless
    /// `name` carries one (`LibraryStore.renameTag` does the same), so `.rename` holds the full new name ("💼 Clients").
    public static func renameOutcome(id: UUID, to name: String, among options: [TagOption]) -> TagRenameOutcome {
        let typed = TagName.split(name)
        guard !typed.title.isEmpty, typed.title.count <= maxLength else { return .invalid }
        let own = options.first(where: { $0.id == id })
        let target = TagName.compose(emoji: typed.emoji ?? own?.emoji, title: typed.title)
        if let other = options.first(where: { $0.id != id && Folder.sameTag($0.name, target) }) {
            return .merge(intoID: other.id, name: other.name)
        }
        if own?.name == target { return .unchanged }
        return .rename(target)
    }

}

/// The tag picker's and tag management's wording (redesign §6, Tags).
public enum TagCopy {
    public static let title = "Tags"
    public static let manageTitle = "Manage tags"
    public static let done = "Done"
    public static let searchPrompt = "Add or find a tag"
    public static let emptyTitle = "No tags yet"
    public static let emptyMessage = "Type a name to make your first tag."
    public static let renameTitle = "Rename tag"
    public static let nameLabel = "Name"
    public static let save = "Save"
    public static let cancel = "Cancel"
    public static let merge = "Merge"
    public static let deleteButton = "Delete Tag"
    public static let updateFailed = "Couldn't update tags"
    public static let noTag = "No tag"

    /// "Delete the tag “Work”?"
    public static func deleteTitle(_ name: String) -> String { "Delete the tag “\(name)”?" }

    /// What deleting a tag does to the recordings that carry it, and (V11, `voice-tags.md`) to the saved voices that
    /// do; with sync on, on every device. With no voice carrying it the wording is as before V11.
    public static func deleteMessage(count: Int, voiceCount: Int = 0, syncOn: Bool) -> String {
        let everywhere = syncOn ? " on all your devices" : ""
        let recordings = switch count {
        case ..<1: "No recordings use it."
        case 1: "It comes off 1 recording\(everywhere). The recording stays."
        default: "It comes off \(count) recordings\(everywhere). The recordings stay."
        }
        guard voiceCount > 0 else { return recordings }
        let voices = voiceCount == 1 ? "1 saved voice" : "\(voiceCount) saved voices"
        return count < 1 ? "\(recordings) It comes off \(voices)\(everywhere)." : "\(recordings) It also comes off \(voices)."
    }

    /// "Merge with “Work”?"
    public static func mergeTitle(_ name: String) -> String { "Merge with “\(name)”?" }

    /// "Recordings tagged Wrok will be tagged Work instead.", or "Recordings and voices tagged …" when a saved voice
    /// carries the tag (V11, `voice-tags.md`).
    public static func mergeMessage(from: String, into: String, includesVoices: Bool = false) -> String {
        "\(includesVoices ? "Recordings and voices" : "Recordings") tagged \(from) will be tagged \(into) instead."
    }

    /// "Create “Client X”"
    public static func createRow(_ name: String) -> String { "Create “\(name)”" }

    /// What VoiceOver hears as the Mac picker's arrow keys move the highlight: "Work, applied, 2 recordings" (apply
    /// mode says whether the recording carries it), "Ideas, 1 recording" (managing tags).
    /// Opened from a voice profile (`countsVoices`, V11) the count is of voices: "Work, applied, 2 voices".
    public static func highlightAnnouncement(_ option: TagOption, applies: Bool, countsVoices: Bool = false) -> String {
        let count = countsVoices ? VoiceTagCopy.count(option.count)
            : "\(option.count) \(option.count == 1 ? "recording" : "recordings")"
        let title = option.title.isEmpty ? option.name : option.title
        guard applies else { return "\(title), \(count)" }
        return "\(title), \(option.isApplied ? "applied" : "not applied"), \(count)"
    }

    /// A tag chip's VoiceOver label: "Tag, Work". Pass the title (`Folder.title`), not the name with its emoji.
    public static func chipLabel(_ title: String) -> String { "Tag, \(title)" }

    /// A grouped Library section's header text after its emoji: "Work · 2", or "No tag · 1" for the untagged section
    /// (`title` nil). Pass the title (`Folder.title`); the header draws `Folder.displayEmoji` before it.
    public static func sectionHeader(_ title: String?, count: Int) -> String { "\(title ?? noTag) · \(count)" }

    /// The section header's VoiceOver label: "Work, 2 recordings".
    public static func sectionAccessibilityLabel(_ title: String?, count: Int) -> String {
        "\(title ?? noTag), \(count) \(count == 1 ? "recording" : "recordings")"
    }

    /// The section header button's VoiceOver value (D3: the header collapses its section): "Collapsed" or "Expanded".
    public static func sectionAccessibilityValue(isCollapsed: Bool) -> String { isCollapsed ? "Collapsed" : "Expanded" }

    /// The section header button's VoiceOver hint: what a tap does now.
    public static func sectionAccessibilityHint(isCollapsed: Bool) -> String {
        isCollapsed ? "Shows these recordings" : "Hides these recordings"
    }

    /// The emoji picker's title, its "no emoji" choice (the tag then draws its default) and its VoiceOver labels.
    public static let emojiPickerTitle = "Emoji"
    public static let emojiDefault = "Default"
    public static func emojiAccessibilityLabel(_ emoji: String, selected: Bool) -> String {
        selected ? "\(emoji), selected" : emoji
    }
}
