import Foundation

// The space switcher's choice (`spaces.md` "Space switcher", the space options of 2026-12-18): All, one space, or
// "No space" (the recordings in no space, a place of Recordings only). Pure.

/// What the space switcher has chosen. Stored per device in `AppSettings` (`spaceSelection`), never synced.
public enum SpaceSelection: Hashable, Sendable {
    case all
    case space(UUID)
    /// The recordings in no space (a `spaceID` that names no space here counts as none). Recordings only: People and
    /// Search read it as All (`AppSettings.selectedSpaceID` is nil then).
    case noSpace

    /// The chosen space's id; nil for All and No space.
    public var spaceID: UUID? {
        if case .space(let id) = self { return id }
        return nil
    }

    /// The timeline's scope for this choice (`TimelineModel.items`).
    public var scope: TimelineScope {
        switch self {
        case .all: .all
        case .space(let id): .space(id)
        case .noSpace: .noSpace
        }
    }
}

extension Spaces {
    /// The choice as it can be drawn now: a space that is gone (deleted here or on another device) reads as All, and so
    /// does No space while there is no space at all.
    public static func validSelection(_ selection: SpaceSelection, in spaces: [SpaceItem]) -> SpaceSelection {
        switch selection {
        case .all: return .all
        case .space(let id): return spaces.contains { $0.id == id } ? selection : .all
        case .noSpace: return spaces.isEmpty ? .all : .noSpace
        }
    }

    /// Whether Recordings' switcher shows "No space": while there is a space and some recording is in none, or while it
    /// is chosen (so the choice never vanishes under the user). With no space at all it never shows.
    public static func offersNoSpace(spaceCount: Int, hasRecordingInNoSpace: Bool, isSelected: Bool) -> Bool {
        guard spaceCount > 0 else { return false }
        return hasRecordingInNoSpace || isSelected
    }

    /// Whether any of `spaceIDs` (each recording's `spaceID`) is in no space: nil, or naming no space in `known`.
    public static func anyInNoSpace(_ spaceIDs: some Sequence<UUID?>, known: Set<UUID>) -> Bool {
        spaceIDs.contains { id in id.map { !known.contains($0) } ?? true }
    }
}

extension HomeScreen {
    /// Recordings' place for the switcher's choice: All, a space (with its name, for the empty state) or No space.
    public static func place(selection: SpaceSelection, spaces: [SpaceItem]) -> HomePlace {
        switch Spaces.validSelection(selection, in: spaces) {
        case .all: return HomePlace(scope: .all)
        case .noSpace: return HomePlace(scope: .noSpace)
        case .space(let id):
            return HomePlace(scope: .space(id), spaceName: spaces.first { $0.id == id }?.name)
        }
    }

    /// The stored choice once the spaces have changed: All when it names a space that is gone, or is No space with no
    /// space left; nil means "write nothing".
    public static func fallbackSelection(_ selection: SpaceSelection, spaces: [SpaceItem]) -> SpaceSelection? {
        let valid = Spaces.validSelection(selection, in: spaces)
        return valid == selection ? nil : valid
    }
}
