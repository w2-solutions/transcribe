import Foundation
import TranscribeCore

// Spaces (redesign of 2026-12-16, `spaces.md`; boards Spaces-How and Spaces-Manage): a space is a `Folder` of kind
// space (V11, `Folder.kind`), in `spaceOrder`; a recording is in at most one (`Recording.spaceID`); people in a space are
// the voices whose `VoiceProfile.tagIDs` hold its id. The store's writes are `LibraryStore+Spaces.swift`.
//
// SKELETON (workstream 0.3): names and signatures are final; tranche 1.3 fills and tests them (`SpacesStoreTests`).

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
}
