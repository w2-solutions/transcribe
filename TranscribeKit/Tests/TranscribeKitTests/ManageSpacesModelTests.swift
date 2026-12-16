import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Manage Spaces' rows, counts and order (`spaces.md` "Manage spaces"; tranche 2.9).
@Suite("Manage spaces model")
struct ManageSpacesModelTests {
    let work = UUID(), personal = UUID(), club = UUID(), reno = UUID()

    var ids: [UUID] { [work, personal, club, reno] }

    @Test func rowsCarryTheCountLineAndWhereTheyCanMove() {
        let spaces = [SpaceItem(id: work, name: "Work", order: 0), SpaceItem(id: personal, name: "Personal", order: 1)]
        let rows = ManageSpacesModel.rows(spaces, counts: [work: SpaceCounts(recordings: 42, people: 6)])
        #expect(rows.map(\.name) == ["Work", "Personal"])
        #expect(rows.map(\.line) == ["42 recordings · 6 people", "No recordings · No people"])
        #expect(rows.map(\.index) == [0, 1])
        #expect(rows[0].canMoveUp == false && rows[0].canMoveDown == true)
        #expect(rows[1].canMoveUp == true && rows[1].canMoveDown == false)
        #expect(ManageSpacesModel.rows([], counts: [:]).isEmpty)
    }

    /// Recordings by `spaceID`, a space not here counted as no space; people by `tagIDs`, once each, tags ignored.
    @Test func countsAddUpToEveryRecording() {
        let gone = UUID(), tag = UUID()
        let counts = ManageSpacesModel.counts(
            spaceIDs: [work, personal],
            recordingSpaceIDs: [work, work, personal, nil, gone],
            voiceTagIDs: [[work], [work, tag], [work, work], [tag], []])
        #expect(counts.bySpace[work] == SpaceCounts(recordings: 2, people: 3))
        #expect(counts.bySpace[personal] == SpaceCounts(recordings: 1, people: 0))
        #expect(counts.noSpace == 2)
        #expect(counts.bySpace.count == 2)
        #expect(ManageSpacesModel.noSpaceLine(5) == "5 recordings")
        #expect(ManageSpacesModel.noSpaceLine(1) == "1 recording")
        #expect(ManageSpacesModel.noSpaceLine(0) == "No recordings")
    }

    @Test func aListMoveFollowsOnMovesDestination() {
        // Work to the end (destination counts places before the move).
        #expect(ManageSpacesModel.moved(ids, from: IndexSet(integer: 0), to: 4) == [personal, club, reno, work])
        // Renovation to the top.
        #expect(ManageSpacesModel.moved(ids, from: IndexSet(integer: 3), to: 0) == [reno, work, personal, club])
        // Onto its own place: unchanged.
        #expect(ManageSpacesModel.moved(ids, from: IndexSet(integer: 1), to: 1) == ids)
        #expect(ManageSpacesModel.moved(ids, from: IndexSet(integer: 1), to: 2) == ids)
        // Two at once keep their order.
        #expect(ManageSpacesModel.moved(ids, from: IndexSet([0, 2]), to: 4) == [personal, reno, work, club])
        // Out of range: unchanged.
        #expect(ManageSpacesModel.moved(ids, from: IndexSet(integer: 9), to: 0) == ids)
    }

    @Test func moveUpAndDownStopAtTheEnds() {
        #expect(ManageSpacesModel.moving(personal, by: -1, in: ids) == [personal, work, club, reno])
        #expect(ManageSpacesModel.moving(personal, by: 1, in: ids) == [work, club, personal, reno])
        #expect(ManageSpacesModel.moving(work, by: -1, in: ids) == nil)
        #expect(ManageSpacesModel.moving(reno, by: 1, in: ids) == nil)
        #expect(ManageSpacesModel.moving(UUID(), by: 1, in: ids) == nil)
        #expect(ManageSpacesModel.moving(work, by: 0, in: ids) == nil)
    }

    /// A dropped row takes the target's place, whichever way it travelled.
    @Test func aDropTakesTheTargetsPlace() {
        #expect(ManageSpacesModel.dropping(work, onto: club, in: ids) == [personal, club, work, reno])
        #expect(ManageSpacesModel.dropping(reno, onto: personal, in: ids) == [work, reno, personal, club])
        #expect(ManageSpacesModel.dropping(work, onto: work, in: ids) == nil)
        #expect(ManageSpacesModel.dropping(UUID(), onto: work, in: ids) == nil)
    }

    @Test func onlyASpacesOwnIDIsADrag() {
        #expect(ManageSpacesModel.draggedID(work.uuidString, in: ids) == work)
        #expect(ManageSpacesModel.draggedID(" \(club.uuidString.lowercased())\n", in: ids) == club)
        #expect(ManageSpacesModel.draggedID(UUID().uuidString, in: ids) == nil)
        #expect(ManageSpacesModel.draggedID("Work", in: ids) == nil)
    }
}
