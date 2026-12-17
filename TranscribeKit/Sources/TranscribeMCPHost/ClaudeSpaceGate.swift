import Foundation
import TranscribeCore
import TranscribeKit

/// Which of the user's own recordings Claude access may read, by space (decision 3 of the redesign, `spaces.md` "Let
/// Claude read"). Built once per tool call from every `Folder` here and the Mac's "Let Claude read recordings in no
/// space" setting, then asked about each recording before anything else reads it, so a hidden recording never reaches
/// a list, a count, a search excerpt, a summary or a read by id.
///
/// - A recording in a space reads as that space's `SpaceRules.claudeCanRead` (on by default).
/// - A recording in no space, or whose `spaceID` names no space here (one deleted on another device, one that has not
///   arrived, or a folder that is no longer a space: `schema-v11.md` "Notes"), reads as `readsNoSpace`.
/// - Shared copies are never in a space (decision 4) and are not asked about.
///
/// Claude may see the name of a space it can read (`visibleName(of:)`), never the name of one it cannot.
public struct ClaudeSpaceGate: Sendable, Equatable {
    public struct Space: Sendable, Equatable {
        public var name: String
        public var order: Int
        public var readable: Bool
        public init(name: String, order: Int, readable: Bool) {
            self.name = name; self.order = order; self.readable = readable
        }
    }

    /// Every space here, by its `Folder` id.
    public let spaces: [UUID: Space]
    /// The per-Mac "Let Claude read recordings in no space" setting (default on).
    public let readsNoSpace: Bool

    public init(spaces: [UUID: Space], readsNoSpace: Bool = true) {
        self.spaces = spaces
        self.readsNoSpace = readsNoSpace
    }

    /// The gate for these folders: the ones of kind space count, ordinary tags are ignored. A space with no order yet
    /// sorts last.
    public init(folders: [Folder], readsNoSpace: Bool = true) {
        var spaces: [UUID: Space] = [:]
        for folder in folders where folder.isSpace {
            spaces[folder.id] = Space(name: folder.name, order: folder.spaceOrder ?? Int.max,
                                      readable: folder.spaceRules.claudeCanRead)
        }
        self.init(spaces: spaces, readsNoSpace: readsNoSpace)
    }

    /// Whether Claude may read a recording whose `spaceID` is this.
    public func reads(_ spaceID: UUID?) -> Bool {
        if let spaceID, let space = spaces[spaceID] { return space.readable }
        return readsNoSpace
    }

    /// Whether any recording at all can be hidden: some space is not readable, or recordings in no space are not.
    public var hidesAnything: Bool { !readsNoSpace || spaces.values.contains { !$0.readable } }

    /// The space name Claude may see for a recording in `spaceID`: a readable space's name; nil for no space, a space
    /// that is not here, and a space Claude cannot read.
    public func visibleName(of spaceID: UUID?) -> String? {
        guard let spaceID, let space = spaces[spaceID], space.readable else { return nil }
        return space.name
    }

    /// The readable spaces whose name is the same tag name as `name` (`Tag.sameTag`: case, surrounding spaces and the
    /// emoji ignored). A hidden space is never found, so asking for it reads as asking for a name nothing has.
    public func readableSpaceIDs(named name: String) -> Set<UUID> {
        Set(spaces.filter { $0.value.readable && Tag.sameTag($0.value.name, name) }.map { $0.key })
    }

    /// The names of the spaces Claude cannot read, in space order (ties by name), for Settings → Claude ("Claude
    /// doesn't read: Personal"). Empty when every space is readable.
    public var unreadableSpaceNames: [String] {
        spaces.values.filter { !$0.readable }.sorted { a, b in
            a.order != b.order ? a.order < b.order : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }.map(\.name)
    }
}
