import Foundation
import TranscribeCore

/// One tag as the tag picker lists it.
public struct TagOption: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    /// How many recordings carry it.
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

    /// `Folder.displayOrder` for options: by name (`localizedStandardCompare`), then oldest first at millisecond
    /// precision, then by id, so the picker lists tags in the order the rest of the app does.
    public static func displayOrder(_ a: TagOption, _ b: TagOption) -> Bool {
        switch a.name.localizedStandardCompare(b.name) {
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

    /// The options to list: with a query, the names that start with it (by `nameKey`) before those that contain it;
    /// in apply mode the applied tags first. Each part in display order.
    public var visibleOptions: [TagOption] {
        let key = Self.nameKey(trimmedQuery)
        let matching = key.isEmpty ? options : options.filter { Self.nameKey($0.name).contains(key) }
        func rank(_ option: TagOption) -> Int {
            var rank = 0
            if mode == .apply, !option.isApplied { rank += 2 }
            if !key.isEmpty, !Self.nameKey(option.name).hasPrefix(key) { rank += 1 }
            return rank
        }
        return matching.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            return ra != rb ? ra < rb : TagOption.displayOrder(a, b)
        }
    }

    /// The name of the "Create “x”" row: the trimmed query, when it is not empty and no tag already has that name.
    public var createName: String? {
        let name = trimmedQuery
        guard !name.isEmpty else { return nil }
        let key = Self.nameKey(name)
        return options.contains { Self.nameKey($0.name) == key } ? nil : name
    }

    /// Cuts text at 40 characters: every tag text field applies this as the user types, so no "too long" error exists.
    public static func clamp(_ text: String) -> String {
        text.count > maxLength ? String(text.prefix(maxLength)) : text
    }

    /// Renaming tag `id` to `name`: invalid when the trimmed name is empty or over 40 characters; unchanged when it is
    /// the tag's own name; a merge when another tag already has the name (by `nameKey`); otherwise a rename (a change
    /// of case only is a rename).
    public static func renameOutcome(id: UUID, to name: String, among options: [TagOption]) -> TagRenameOutcome {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength else { return .invalid }
        let key = nameKey(trimmed)
        if let other = options.first(where: { $0.id != id && nameKey($0.name) == key }) {
            return .merge(intoID: other.id, name: other.name)
        }
        if options.first(where: { $0.id == id })?.name == trimmed { return .unchanged }
        return .rename(trimmed)
    }

    /// `Folder.nameKey`: trimmed and lower-cased.
    static func nameKey(_ name: String) -> String { Folder.nameKey(name) }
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

    /// What deleting a tag does to the recordings that carry it; with sync on, on every device.
    public static func deleteMessage(count: Int, syncOn: Bool) -> String {
        let everywhere = syncOn ? " on all your devices" : ""
        switch count {
        case ..<1: return "No recordings use it."
        case 1: return "It comes off 1 recording\(everywhere). The recording stays."
        default: return "It comes off \(count) recordings\(everywhere). The recordings stay."
        }
    }

    /// "Merge with “Work”?"
    public static func mergeTitle(_ name: String) -> String { "Merge with “\(name)”?" }

    /// "Recordings tagged Wrok will be tagged Work instead."
    public static func mergeMessage(from: String, into: String) -> String {
        "Recordings tagged \(from) will be tagged \(into) instead."
    }

    /// "Create “Client X”"
    public static func createRow(_ name: String) -> String { "Create “\(name)”" }

    /// What VoiceOver hears as the Mac picker's arrow keys move the highlight: "Work, applied, 2 recordings" (apply
    /// mode says whether the recording carries it), "Ideas, 1 recording" (managing tags).
    public static func highlightAnnouncement(_ option: TagOption, applies: Bool) -> String {
        let count = "\(option.count) \(option.count == 1 ? "recording" : "recordings")"
        guard applies else { return "\(option.name), \(count)" }
        return "\(option.name), \(option.isApplied ? "applied" : "not applied"), \(count)"
    }

    /// A tag chip's VoiceOver label: "Tag, Work".
    public static func chipLabel(_ name: String) -> String { "Tag, \(name)" }

    /// A grouped Library section's header: "Work · 2", or "No tag · 1" for the untagged section (`name` nil).
    public static func sectionHeader(_ name: String?, count: Int) -> String { "\(name ?? noTag) · \(count)" }

    /// The section header's VoiceOver label: "Work, 2 recordings".
    public static func sectionAccessibilityLabel(_ name: String?, count: Int) -> String {
        "\(name ?? noTag), \(count) \(count == 1 ? "recording" : "recordings")"
    }
    public static let sectionAccessibilityHint = "Shows only these recordings"
}
