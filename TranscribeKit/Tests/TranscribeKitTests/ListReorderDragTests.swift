import Testing
@testable import TranscribeKit

/// The Mac model list's drag (`ListReorderDrag`, `model-providers-ui.md` "Reordering"): where a dragged row lands
/// among rows of different heights, how far each row is drawn from its place, and the one move a drop commits.
@Suite("Model list: dragging a row")
struct ListReorderDragTests {
    /// Rows 40, 60, 40 and 40 high with no gap: tops 0, 40, 100 and 140, bottom 180.
    static let heights: [Double] = [40, 60, 40, 40]

    static func drag(_ row: Int, by t: Double, heights: [Double] = heights, spacing: Double = 0) -> ListReorderDrag {
        var d = ListReorderDrag(heights: heights, dragged: row, spacing: spacing)!
        d.update(translation: t)
        return d
    }

    @Test func nothingToReorderGivesNoDrag() {
        #expect(ListReorderDrag(heights: [40], dragged: 0) == nil, "one row")
        #expect(ListReorderDrag(heights: [], dragged: 0) == nil)
        #expect(ListReorderDrag(heights: Self.heights, dragged: 4) == nil, "not in the list")
        #expect(ListReorderDrag(heights: Self.heights, dragged: -1) == nil)
    }

    @Test func aDropInPlaceMovesNothing() {
        let d = Self.drag(1, by: 0)
        #expect(d.target == 1 && d.move == nil && d.settledOffset == 0)
        #expect(Self.heights.indices.map(d.offset) == [0, 0, 0, 0])
        #expect(Self.heights.indices.map(d.shownPlace) == [0, 1, 2, 3])
        // A small wobble either way stays put too.
        #expect(Self.drag(1, by: 12).move == nil && Self.drag(1, by: -12).move == nil)
    }

    /// The first row (40 high) dragged down passes the 60-high second row once its top is nearer the second place's
    /// top (60) than its own (0); exactly halfway it stays.
    @Test func draggingDownPassesARowHalfwayToItsPlace() {
        #expect(Self.drag(0, by: 29).target == 0)
        #expect(Self.drag(0, by: 30).target == 0, "a tie stays nearer where it started")
        let d = Self.drag(0, by: 31)
        #expect(d.target == 1 && d.move == ListReorderDrag.Move(row: 0, place: 1))
        #expect(Self.heights.indices.map(d.offset) == [31, -40, 0, 0], "the passed row moves up by the dragged height")
        #expect(d.settledOffset == 60, "it lands under the 60-high row")
        #expect(Self.heights.indices.map(d.shownPlace) == [1, 0, 2, 3])
    }

    @Test func draggingUpMovesThePassedRowsDown() {
        // The 60-high second row: its own top is 40, the first place's 0.
        #expect(Self.drag(1, by: -19).target == 1)
        let d = Self.drag(1, by: -21)
        #expect(d.move == ListReorderDrag.Move(row: 1, place: 0))
        #expect(Self.heights.indices.map(d.offset) == [60, -21, 0, 0])
        #expect(d.settledOffset == -40)
        // The last row to the top: every row above moves down by its 40.
        let top = Self.drag(3, by: -140)
        #expect(top.move == ListReorderDrag.Move(row: 3, place: 0))
        #expect(Self.heights.indices.map(top.offset) == [40, 40, 40, -140])
        #expect(top.settledOffset == -140)
        #expect(Self.heights.indices.map(top.shownPlace) == [1, 2, 3, 0])
    }

    /// The pointer can go past the list; the row stays within it and still reaches the first and last places, even a
    /// tall row over a short last row.
    @Test func theRowStaysWithinTheListAndReachesBothEnds() {
        let down = Self.drag(0, by: 500)
        #expect(down.clampedTranslation == 140 && down.offset(of: 0) == 140)
        #expect(down.move == ListReorderDrag.Move(row: 0, place: 3) && down.settledOffset == 140)
        #expect(Self.heights.indices.map(down.offset) == [140, -40, -40, -40])
        let tall = Self.drag(1, by: 500)
        #expect(tall.clampedTranslation == 80, "its bottom at the list's bottom (180)")
        #expect(tall.move == ListReorderDrag.Move(row: 1, place: 3) && tall.settledOffset == 80)
        #expect(Self.heights.indices.map(tall.offset) == [0, 80, -60, -60])
        let up = Self.drag(2, by: -500)
        #expect(up.clampedTranslation == -100 && up.move == ListReorderDrag.Move(row: 2, place: 0))
        #expect(Self.drag(0, by: -50).clampedTranslation == 0 && Self.drag(0, by: -50).move == nil, "already at the top")
        #expect(Self.drag(3, by: 50).clampedTranslation == 0 && Self.drag(3, by: 50).move == nil, "already at the bottom")
    }

    @Test func theGapBetweenRowsIsMovedWithThem() {
        // 30-high rows 10 apart: tops 0, 40, 80, bottom 110.
        let d = Self.drag(2, by: -100, heights: [30, 30, 30], spacing: 10)
        #expect(d.clampedTranslation == -80)
        #expect(d.move == ListReorderDrag.Move(row: 2, place: 0) && d.settledOffset == -80)
        #expect([0, 1, 2].map(d.offset) == [40, 40, -80])
        #expect([0, 1, 2].map(d.shownPlace) == [1, 2, 0])
        let one = Self.drag(0, by: 21, heights: [30, 30, 30], spacing: 10)
        #expect(one.move == ListReorderDrag.Move(row: 0, place: 1) && one.settledOffset == 40)
        #expect([0, 1, 2].map(one.offset) == [21, -40, 0])
    }

    @Test func aTranslationThatIsNotANumberMovesNothing() {
        #expect(Self.drag(1, by: .nan).move == nil && Self.drag(1, by: .infinity).clampedTranslation == 0)
    }
}
