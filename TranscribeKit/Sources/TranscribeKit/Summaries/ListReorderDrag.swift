import Foundation

/// A row being dragged into another place in a list of rows of different heights (the Mac's model list,
/// `model-providers-ui.md` "Reordering"): from the rows' measured heights, the dragged row and how far the pointer has
/// moved, where the row would land and how far each row is drawn from its place. Pure, so the view only applies it.
///
/// The dragged row follows the pointer, kept within the list, and lands at the place nearest where it is drawn (see
/// `target`): the rows it has passed going down move up by its height (and the gap between rows) to make room, the rows
/// it has passed going up move down. Dropping it where it started moves nothing.
public struct ListReorderDrag: Sendable, Equatable {
    /// A move to commit on drop: the row's 0-based place before the drag, and its 0-based place after it
    /// (`ModelRanking.move(_:to:)`).
    public struct Move: Sendable, Equatable {
        public var row: Int
        public var place: Int
        public init(row: Int, place: Int) { self.row = row; self.place = place }
    }

    /// Each row's height, top first.
    public let heights: [Double]
    /// The space between two rows.
    public let spacing: Double
    /// The row being dragged, 0-based.
    public let dragged: Int
    /// How far the pointer has moved down since the drag began (negative: up), as given.
    public private(set) var translation: Double = 0

    /// Each row's top, from the top of the first.
    private let tops: [Double]

    /// Nil when there is nothing to reorder (fewer than two rows) or the dragged row is not in the list.
    public init?(heights: [Double], dragged: Int, spacing: Double = 0) {
        guard heights.count >= 2, heights.indices.contains(dragged) else { return nil }
        self.heights = heights.map { max($0, 0) }
        self.spacing = max(spacing, 0)
        self.dragged = dragged
        var tops: [Double] = []
        var y = 0.0
        for h in self.heights {
            tops.append(y)
            y += h + self.spacing
        }
        self.tops = tops
    }

    /// The pointer moved: `translation` is the whole vertical travel since the drag began.
    public mutating func update(translation: Double) {
        self.translation = translation.isFinite ? translation : 0
    }

    /// The travel, kept so the dragged row stays within the list: its top never above the first row's top, its bottom
    /// never below the last row's bottom.
    public var clampedTranslation: Double {
        let last = heights.count - 1
        let bottom = tops[last] + heights[last]
        let lowest = -tops[dragged]
        let highest = bottom - heights[dragged] - tops[dragged]
        return min(max(translation, lowest), highest)
    }

    /// The 0-based place the dragged row would land at if dropped now: the place whose top (once the rows between
    /// have made room) is nearest the dragged row's top; on a tie, the place nearer where it started. With rows of one
    /// height this is "past the middle of the next row"; with rows of different heights the first and last places are
    /// still reached at the ends of the list.
    public var target: Int {
        let top = tops[dragged] + clampedTranslation
        var best = dragged
        var bestDistance = abs(top - landingTop(dragged))
        for place in heights.indices where place != dragged {
            let distance = abs(top - landingTop(place))
            if distance < bestDistance || (distance == bestDistance && abs(place - dragged) < abs(best - dragged)) {
                best = place
                bestDistance = distance
            }
        }
        return best
    }

    /// The dragged row's top if it landed at `place`: below it, the rows between move up by its height and the gap, so
    /// its top is where its bottom meets the bottom of the row it lands in place of; above it, that row's top.
    private func landingTop(_ place: Int) -> Double {
        if place > dragged { return tops[place] + heights[place] - heights[dragged] }
        return tops[place]
    }

    /// How far `row` is drawn from its place: the dragged row by the (kept) travel; a row it has passed by the dragged
    /// row's height and the gap, up when it was passed going down, down when going up; every other row not at all.
    public func offset(of row: Int) -> Double {
        if row == dragged { return clampedTranslation }
        let room = heights[dragged] + spacing
        let to = target
        if to > dragged, row > dragged, row <= to { return -room }
        if to < dragged, row >= to, row < dragged { return room }
        return 0
    }

    /// Where the dragged row sits once it lands: the offset from its old place to the top of its target place.
    public var settledOffset: Double { landingTop(target) - tops[dragged] }

    /// The 0-based place `row` is drawn at while the drag lasts (the dragged row at its target, the rows it passed one
    /// place up or down): for the dividers between rows.
    public func shownPlace(of row: Int) -> Int {
        let to = target
        if row == dragged { return to }
        if to > dragged, row > dragged, row <= to { return row - 1 }
        if to < dragged, row >= to, row < dragged { return row + 1 }
        return row
    }

    /// The move to commit on drop; nil when the row lands where it started.
    public var move: Move? {
        let to = target
        return to == dragged ? nil : Move(row: dragged, place: to)
    }
}
