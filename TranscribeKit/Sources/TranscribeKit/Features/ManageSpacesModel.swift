import Foundation
import TranscribeCore

// Manage Spaces (redesign of 2026-12-16; board Spaces-Manage; `spaces.md` "Manage spaces"): the rows in space order
// with their count lines, the "No space" count, and the new order after a drag or a Move Up / Move Down. Pure: the
// view reads the folders, recordings and voices with `@Query` and hands their plain values in, and writes the order
// with `LibraryStoring.reorderSpaces`.
//
// Built in tranche 2.9 (`ManageSpacesModelTests`).

/// What Manage Spaces shows and how its order changes.
public enum ManageSpacesModel {
    /// One space's row: its name and "42 recordings · 6 people".
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        /// `SpaceCounts.line`.
        public var line: String
        /// Its place in the list from 0 (the row's test id, `spaces.manage.row.<i>`).
        public var index: Int
        /// Move Up / Move Down are offered (not first / not last).
        public var canMoveUp: Bool
        public var canMoveDown: Bool

        public init(id: UUID, name: String, line: String, index: Int, canMoveUp: Bool, canMoveDown: Bool) {
            self.id = id; self.name = name; self.line = line; self.index = index
            self.canMoveUp = canMoveUp; self.canMoveDown = canMoveDown
        }
    }

    /// Recordings and people per space, and the recordings in no space.
    public struct Counts: Equatable, Sendable {
        public var bySpace: [UUID: SpaceCounts]
        public var noSpace: Int

        public init(bySpace: [UUID: SpaceCounts] = [:], noSpace: Int = 0) {
            self.bySpace = bySpace; self.noSpace = noSpace
        }
    }

    /// The rows, in the order of `spaces` (already in space order, `Spaces.items`). A space missing from `counts`
    /// reads "No recordings · No people".
    public static func rows(_ spaces: [SpaceItem], counts: [UUID: SpaceCounts]) -> [Row] {
        spaces.enumerated().map { i, space in
            Row(id: space.id, name: space.name, line: (counts[space.id] ?? SpaceCounts()).line, index: i,
                canMoveUp: i > 0, canMoveDown: i < spaces.count - 1)
        }
    }

    /// The counts as the store's `spaceCounts()` and `noSpaceCount()` read them, from plain values: recordings by
    /// `Recording.spaceID`, people by `VoiceProfile.tagIDs` ("You" included, as the store counts), and in no space every
    /// recording with no `spaceID` or one that names no space here, so the two add up to every recording.
    public static func counts(spaceIDs: Set<UUID>, recordingSpaceIDs: [UUID?], voiceTagIDs: [[UUID]]) -> Counts {
        var bySpace: [UUID: SpaceCounts] = [:]
        for id in spaceIDs { bySpace[id] = SpaceCounts() }
        var noSpace = 0
        for spaceID in recordingSpaceIDs {
            if let spaceID, spaceIDs.contains(spaceID) {
                bySpace[spaceID, default: SpaceCounts()].recordings += 1
            } else {
                noSpace += 1
            }
        }
        for tags in voiceTagIDs {
            for id in Set(tags) where spaceIDs.contains(id) {
                bySpace[id, default: SpaceCounts()].people += 1
            }
        }
        return Counts(bySpace: bySpace, noSpace: noSpace)
    }

    /// "5 recordings", "1 recording", "No recordings" (the "No space" row).
    public static func noSpaceLine(_ n: Int) -> String { Spaces.recordingsText(n) }

    // MARK: Order

    /// The order after a list move (`onMove`'s `IndexSet` and destination, which counts places before the move).
    /// Indexes past the end are ignored; nothing to move gives `ids` unchanged.
    public static func moved(_ ids: [UUID], from source: IndexSet, to destination: Int) -> [UUID] {
        let valid: [Int] = source.filter { $0 >= 0 && $0 < ids.count }
        guard !valid.isEmpty else { return ids }
        let moving = valid.map { ids[$0] }
        let before = valid.filter { $0 < destination }.count
        var rest = ids
        for i in valid.sorted(by: >) { rest.remove(at: i) }
        let place = Swift.min(Swift.max(destination - before, 0), rest.count)
        rest.insert(contentsOf: moving, at: place)
        return rest
    }

    /// The order with `id` moved `offset` places (-1 Move Up, +1 Move Down); nil when it cannot move that far or is
    /// not in the list.
    public static func moving(_ id: UUID, by offset: Int, in ids: [UUID]) -> [UUID]? {
        guard offset != 0, let i = ids.firstIndex(of: id) else { return nil }
        let j = i + offset
        guard j >= 0, j < ids.count else { return nil }
        var out = ids
        out.remove(at: i)
        out.insert(id, at: j)
        return out
    }

    /// The order after the row `dragged` is dropped on the row `target`: it takes the target's place (the target moves
    /// one along, away from where the dragged row came from). nil when either is not in the list or they are the same.
    public static func dropping(_ dragged: UUID, onto target: UUID, in ids: [UUID]) -> [UUID]? {
        guard dragged != target, let from = ids.firstIndex(of: dragged), let to = ids.firstIndex(of: target) else {
            return nil
        }
        return moving(dragged, by: to - from, in: ids)
    }

    /// The id a drag carries (the row's handle drags the space's id as text): a space's id when `text` is one of
    /// `ids`, else nil (text dragged in from elsewhere).
    public static func draggedID(_ text: String, in ids: [UUID]) -> UUID? {
        guard let id = UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines)), ids.contains(id) else {
            return nil
        }
        return id
    }
}
