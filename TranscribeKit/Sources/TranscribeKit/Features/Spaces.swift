import Foundation
import TranscribeCore

// Spaces (redesign of 2026-12-16, `spaces.md`; boards Spaces-How and Spaces-Manage): a space is a `Folder` of kind
// space (V11, `Folder.kind`), in `spaceOrder`; a recording is in at most one (`Recording.spaceID`); people in a space are
// the voices whose `VoiceProfile.tagIDs` hold its id. The store's writes are `LibraryStore+Spaces.swift`.
//
// Built in tranche 1.3 (`SpacesTests`, `SpacesStoreTests`).

/// A space as the switcher, Manage Spaces and Search draw it: plain values read from its `Folder`.
public struct SpaceItem: Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// `Folder.spaceOrder`; nil (not ordered yet) sorts last.
    public var order: Int?
    public var rules: SpaceRules

    public init(id: UUID, name: String, order: Int? = nil, rules: SpaceRules = SpaceRules()) {
        self.id = id; self.name = name; self.order = order; self.rules = rules
    }

    /// The space's values (the folder should be a space; nothing checks).
    @MainActor public init(_ folder: Folder) {
        self.init(id: folder.id, name: folder.name, order: folder.spaceOrder, rules: folder.spaceRules)
    }

    public static func == (a: SpaceItem, b: SpaceItem) -> Bool {
        a.id == b.id && a.name == b.name && a.order == b.order && a.rules == b.rules
    }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// How many recordings and people a space holds (Manage Spaces' rows).
public struct SpaceCounts: Equatable, Sendable {
    public var recordings: Int
    public var people: Int

    public init(recordings: Int = 0, people: Int = 0) {
        self.recordings = recordings; self.people = people
    }

    /// Manage Spaces' row line: "42 recordings · 6 people", "1 recording · No people".
    public var line: String { "\(Spaces.recordingsText(recordings)) · \(Spaces.peopleText(people))" }
}

/// Space queries over plain values. Pure.
public enum Spaces {
    /// A space's name: 1 to 40 characters after trimming (the tag rule).
    public static let maxNameLength = 40

    /// The spaces among `folders`, in switcher order: `spaceOrder`, then `Folder.displayOrder` for equal or missing
    /// orders.
    @MainActor public static func ordered(_ folders: [Folder]) -> [Folder] {
        folders.filter { $0.isSpace }.sorted { a, b in
            let oa = a.spaceOrder ?? Int.max
            let ob = b.spaceOrder ?? Int.max
            if oa != ob { return oa < ob }
            return Folder.displayOrder(a, b)
        }
    }

    /// `ordered(_:)` as `SpaceItem`s.
    @MainActor public static func items(_ folders: [Folder]) -> [SpaceItem] {
        ordered(folders).map { SpaceItem($0) }
    }

    /// The selected space when it still exists among `spaces`, else nil (All).
    public static func validSelection(_ selected: UUID?, in spaces: [SpaceItem]) -> UUID? {
        guard let selected else { return nil }
        return spaces.contains { $0.id == selected } ? selected : nil
    }

    /// The ordinary tags among `folders` (`kind == .tag`), in the order given: what a tag list means (the tag picker,
    /// Manage tags, tag filters and chips, "Group by tag", Search's tags). Spaces share the `Folder` table and the
    /// name space with tags but are never listed as tags (`spaces.md` "Decisions").
    @MainActor public static func plainTags(_ folders: [Folder]) -> [Folder] {
        folders.filter { !$0.isSpace }
    }

    /// The ids of the spaces among `folders`.
    @MainActor public static func spaceIDs(_ folders: [Folder]) -> Set<UUID> {
        Set(folders.filter(\.isSpace).map(\.id))
    }

    /// What a typed space name would be (New Space, Rename Space…): the tag rules (1 to 40 characters after trimming,
    /// an emoji typed first allowed), and no tag or other space already called that (`Folder.sameTag`: the same name
    /// case-insensitively, or the same title whatever the emoji), since spaces and tags share one name space.
    /// `excluding` is the space being renamed. `LibraryStore.createSpace` and `renameSpace` refuse what this refuses.
    @MainActor public static func checkName(_ name: String, among folders: [Folder], excluding: UUID? = nil) -> SpaceNameCheck {
        let typed = TagName.split(name)
        guard !typed.title.isEmpty else { return .empty }
        guard typed.title.count <= maxNameLength else { return .tooLong }
        let stored = TagName.compose(emoji: typed.emoji, title: typed.title)
        let key = Folder.nameKey(stored)
        let taken = folders.filter { $0.id != excluding && !$0.isDeleted && Folder.sameTag($0.name, stored) }
            .sorted(by: Folder.olderFirst)
        if let other = taken.first(where: { Folder.nameKey($0.name) == key }) ?? taken.first {
            return .taken(kind: other.kind, title: other.title)
        }
        return .valid(name: stored)
    }

    /// "42 recordings", "1 recording", "No recordings" (Manage Spaces).
    public static func recordingsText(_ n: Int) -> String {
        switch n {
        case 0: "No recordings"
        case 1: "1 recording"
        default: "\(n) recordings"
        }
    }

    /// "6 people", "1 person", "No people" (Manage Spaces).
    public static func peopleText(_ n: Int) -> String {
        switch n {
        case 0: "No people"
        case 1: "1 person"
        default: "\(n) people"
        }
    }
}

/// What a typed space name would be (`Spaces.checkName`).
public enum SpaceNameCheck: Equatable, Sendable {
    /// Nothing but spaces (or only an emoji): Create stays disabled, with no message.
    case empty
    /// Longer than `Spaces.maxNameLength` (text fields cut input there, so this is rare): no message.
    case tooLong
    /// A tag or another space already has the name; `title` is its name without its emoji.
    case taken(kind: TagKind, title: String)
    /// The name as it would be stored (trimmed, an emoji kept first).
    case valid(name: String)

    /// The stored name, when valid.
    public var name: String? {
        if case .valid(let name) = self { return name }
        return nil
    }

    /// The line under the name field: "A tag is already called “Work”." or "A space is already called “Work”.";
    /// nil otherwise.
    public var message: String? {
        guard case .taken(let kind, let title) = self else { return nil }
        switch kind {
        case .tag: return "A tag is already called “\(title)”."
        case .space: return "A space is already called “\(title)”."
        }
    }
}
