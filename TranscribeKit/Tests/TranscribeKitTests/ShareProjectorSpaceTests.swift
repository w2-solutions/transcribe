import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// "Share all of Work with" (`spaces.md`, a space's page): a share rule on a space (a `.tag` rule whose folder is a
/// space) reaches the ready recordings whose `Recording.spaceID` is that space, never by `tagIDs`; a rule on an
/// ordinary tag still reaches by `tagIDs` only. A copy never carries the space. Runs on the `library` seed: tags Work,
/// Personal, Ideas; A tagged Work, B Work and Ideas, C untagged; all ready.
@Suite("Sharing: projector, spaces")
@MainActor
struct ShareProjectorSpaceTests {
    typealias ID = Seeds.ID

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    func levels(_ h: WP3Harness, _ person: UUID) throws -> [UUID: ShareLevel] {
        ShareProjector.levels(try h.store.shareProjectionInput())[person] ?? [:]
    }

    @Test func aSpaceRuleReachesTheRecordingsInTheSpace() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let club = try h.store.createSpace(name: "Footy club")
        try h.store.setSpace(club, for: ID.recordingA, byHand: true)
        try h.store.setSpace(club, for: ID.recordingC, byHand: false)
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let dana = try h.store.createPerson(label: "Dana", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(club), level: .transcript)
        try h.store.setShare(personID: dana, target: .tag(ID.tagWork), level: .summary)

        let input = try h.store.shareProjectionInput()
        #expect(input.spaceIDs == [club])
        #expect(try levels(h, sam) == [ID.recordingA: .transcript, ID.recordingC: .transcript])
        // The tag rule is unchanged: A and B by their tags, not C (in the space, untagged).
        #expect(try levels(h, dana) == [ID.recordingA: .summary, ID.recordingB: .summary])

        // Moving a recording out of the space, or into it, changes what the rule reaches.
        try h.store.moveRecording(ID.recordingC, toSpace: nil)
        try h.store.moveRecording(ID.recordingB, toSpace: club)
        #expect(try levels(h, sam) == [ID.recordingA: .transcript, ID.recordingB: .transcript])

        // Deleting the space deletes its rule: Sam gets nothing.
        try h.store.deleteSpace(id: club)
        #expect(try levels(h, sam).isEmpty)
    }

    /// A space's id that somehow sits in a recording's `tagIDs` (it never should) does not make a space rule reach it.
    @Test func aSpaceRuleNeverReachesByTagIDs() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let club = try h.store.createSpace(name: "Footy club")
        let r = try h.recording(ID.recordingC)
        r.tagIDs = [club]
        try h.context.save()
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(club), level: .summary)
        #expect(try levels(h, sam).isEmpty)
    }

    /// The pure rule every reader shares.
    @Test func reachesIsByKind() {
        let rec = UUID(), tag = UUID(), space = UUID()
        let spaces: Set<UUID> = [space]
        #expect(ShareProjector.reaches(.recording(rec), recordingID: rec, tagIDs: [], spaceID: nil, spaceIDs: spaces))
        #expect(!ShareProjector.reaches(.recording(UUID()), recordingID: rec, tagIDs: [], spaceID: nil, spaceIDs: spaces))
        #expect(ShareProjector.reaches(.tag(tag), recordingID: rec, tagIDs: [tag], spaceID: space, spaceIDs: spaces))
        #expect(!ShareProjector.reaches(.tag(tag), recordingID: rec, tagIDs: [], spaceID: tag, spaceIDs: spaces))
        #expect(ShareProjector.reaches(.tag(space), recordingID: rec, tagIDs: [], spaceID: space, spaceIDs: spaces))
        #expect(!ShareProjector.reaches(.tag(space), recordingID: rec, tagIDs: [space], spaceID: nil, spaceIDs: spaces))
    }

    /// The pure projection: a recording not ready is never reached by its space, and the copy is the same record
    /// whatever space the recording is in (a copy carries no space).
    @Test func theCopyCarriesNoSpace() throws {
        let space = UUID(), person = UUID(), ready = UUID(), queued = UUID()
        func snapshot(_ id: UUID, isReady: Bool, spaceID: UUID?) -> ShareRecordingSnapshot {
            ShareRecordingSnapshot(id: id, isReady: isReady, createdAt: Seeds.Dates.a, duration: 12, typedTitle: "Standup",
                                   summaryData: nil, language: nil, tagIDs: [], transcriptData: nil, speakers: [],
                                   spaceID: spaceID)
        }
        let rule = ActiveShareRule(id: UUID(), personID: person, target: .tag(space), level: .summary)
        let input = ShareProjectionInput(
            people: [SharePersonSnapshot(id: person, senderName: "Liam")], rules: [rule],
            recordings: [ready: snapshot(ready, isReady: true, spaceID: space),
                         queued: snapshot(queued, isReady: false, spaceID: space)],
            spaceIDs: [space])
        #expect(ShareProjector.levels(input) == [person: [ready: .summary]])

        let inSpace = ShareProjector.recordingRecord(snapshot(ready, isReady: true, spaceID: space), level: .summary, writer: "w")
        let noSpace = ShareProjector.recordingRecord(snapshot(ready, isReady: true, spaceID: nil), level: .summary, writer: "w")
        #expect(inSpace == noSpace)

        // Without the space among `spaceIDs`, the same rule reads as an ordinary tag and reaches by tags only.
        var asTag = input
        asTag.spaceIDs = []
        #expect(ShareProjector.levels(asTag).isEmpty)
    }
}
