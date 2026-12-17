import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Sync's same-name repair (`InvariantRepair` step 2) with spaces (V11, `spaces.md`): a space and an ordinary tag of
/// the same name never merge; two spaces of the same name (made on two devices at once) merge into the oldest, which
/// takes the loser's recordings (`spaceID`, whether set by hand kept), people, share rules and rules. Runs on the
/// `library` seed: tags Work, Personal, Ideas; A tagged Work; Liam and Karan saved. (`Testing.Tag` shadows the `Tag`
/// alias here, so the tests say `Folder`.)
@Suite("Spaces: the same-name repair")
@MainActor
struct InvariantRepairSpaceTests {
    typealias ID = Seeds.ID
    static let older = UUID(uuidString: "F0000000-0000-4000-8000-0000000005A1")!
    static let newer = UUID(uuidString: "F0000000-0000-4000-8000-0000000005A2")!

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    /// Inserts a folder as a fetch would (two devices made it), bypassing the store's name check.
    @discardableResult
    func insert(_ h: WP3Harness, id: UUID, name: String, kind: TagKind, minutes: Double,
                rules: SpaceRules? = nil) throws -> Folder {
        let f = Folder(id: id, name: name, createdAt: Seeds.Dates.d.addingTimeInterval(minutes * 60))
        f.kind = kind
        if kind == .space { f.spaceOrder = 0 }
        if let rules { f.spaceRules = rules }
        h.context.insert(f)
        try h.context.save()
        return f
    }

    func folderIDs(_ h: WP3Harness) throws -> Set<UUID> {
        Set(try h.context.fetch(FetchDescriptor<Folder>()).map(\.id))
    }

    /// The existing tag Work and a space "work" (another device made it before it saw the tag) both stay; nothing on
    /// either moves.
    @Test func aSpaceAndATagOfTheSameNameNeverMerge() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let space = try insert(h, id: Self.newer, name: "work", kind: .space, minutes: 5)
        try h.store.setSpace(space.id, for: ID.recordingC, byHand: true)
        try h.store.setPeople([ID.karan], inSpace: space.id)
        let before = try folderIDs(h)

        let result = try InvariantRepair.run(h.store, touchedRecordings: [])
        try h.context.save()
        #expect(!result.changed)
        #expect(try folderIDs(h) == before)
        #expect(try h.store.folder(space.id).isSpace)
        #expect(try h.recording(ID.recordingA).tagIDSet == [ID.tagWork])
        #expect(try h.recording(ID.recordingC).spaceID == space.id)
        #expect(try h.store.profile(ID.karan).tagIDs == [space.id])
        // The same with the tag the newer one: a tag never merges into an older space either.
        let tag = try insert(h, id: UUID(), name: "Club", kind: .tag, minutes: 9)
        _ = try insert(h, id: Self.older, name: "club", kind: .space, minutes: 1)
        try h.store.addTag(tag.id, toRecording: ID.recordingB)
        let again = try InvariantRepair.run(h.store, touchedRecordings: [])
        #expect(!again.changed)
        #expect(try h.recording(ID.recordingB).tagIDSet.contains(tag.id))
    }

    /// Two spaces called "Club": the newer merges into the older. Its recordings move with whether they were set by
    /// hand, its people and share rules move, the rules are merged; recordings, voices and the other space's members
    /// stay; running again changes nothing.
    @Test func twoSpacesOfTheSameNameMergeIntoTheOldest() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let keep = try insert(h, id: Self.older, name: "Club", kind: .space, minutes: 1,
                              rules: SpaceRules(filingDeviceIDs: ["mac"], claudeCanRead: true))
        let lose = try insert(h, id: Self.newer, name: "club ", kind: .space, minutes: 2,
                              rules: SpaceRules(filingDeviceIDs: ["iphone"], claudeCanRead: false))
        try h.store.setSpace(keep.id, for: ID.recordingA, byHand: false)
        try h.store.setSpace(lose.id, for: ID.recordingB, byHand: true)
        try h.store.setSpace(lose.id, for: ID.recordingC, byHand: false)
        try h.store.setPeople([ID.liam], inSpace: keep.id)
        try h.store.setPeople([ID.liam, ID.karan], inSpace: lose.id)
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(lose.id), level: .transcript)
        let recordings = try h.count(Recording.self)

        let result = try InvariantRepair.run(h.store, touchedRecordings: [])
        try h.context.save()
        #expect(result.changed)
        #expect(try h.store.spaces().map(\.id) == [Self.older])
        #expect(try h.count(Recording.self) == recordings)

        let a = try h.recording(ID.recordingA), b = try h.recording(ID.recordingB), c = try h.recording(ID.recordingC)
        #expect(a.spaceID == Self.older)
        #expect(a.isSpaceSetByHand == false)
        #expect(b.spaceID == Self.older)
        #expect(b.isSpaceSetByHand, "set by hand stays set by hand")
        #expect(c.spaceID == Self.older)
        #expect(c.isSpaceSetByHand == false)
        #expect(b.tagIDSet == [ID.tagWork, ID.tagIdeas], "tags are untouched")

        #expect(try h.store.profile(ID.liam).tagIDs == [Self.older])
        #expect(try h.store.profile(ID.karan).tagIDs == [Self.older])
        #expect(try h.store.shareRules().map(\.targetID) == [Self.older])
        let survivor = try h.store.folder(Self.older)
        #expect(survivor.spaceRules == SpaceRules(filingDeviceIDs: ["iphone", "mac"], claudeCanRead: false))
        #expect(survivor.name == "Club")
        #expect(survivor.spaceOrder == 0)

        // Idempotent: nothing left to merge.
        let again = try InvariantRepair.run(h.store, touchedRecordings: [])
        #expect(!again.changed)
    }

    /// Another device merged two spaces called "Club" and its delete of the newer one arrives here after the older one
    /// (in one fetch, so this device's repair never saw both): this device's recordings in the newer space move to the
    /// older one, keeping whether they were set by hand, as the repair moves them. Before the fix they were left
    /// naming a space that is gone. A space deleted with no survivor leaves `spaceID` to the deleting device's edits.
    @Test func aMergedAwaySpaceDeletedElsewhereMovesItsRecordingsHere() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let keep = try insert(h, id: Self.older, name: "Club", kind: .space, minutes: 1)
        let lose = try insert(h, id: Self.newer, name: "club", kind: .space, minutes: 2)
        try h.store.setSpace(lose.id, for: ID.recordingA, byHand: true)
        try h.store.setSpace(lose.id, for: ID.recordingB, byHand: false)

        h.store.remoteDelete(.folder(lose))
        try h.context.save()
        #expect(try h.recording(ID.recordingA).spaceID == keep.id)
        #expect(try h.recording(ID.recordingA).isSpaceSetByHand)
        #expect(try h.recording(ID.recordingB).spaceID == keep.id)
        #expect(try !h.recording(ID.recordingB).isSpaceSetByHand)

        // No space of the same name: nothing moves (the deleting device sends its cleared recordings).
        let alone = try insert(h, id: UUID(), name: "Solo", kind: .space, minutes: 3)
        try h.store.setSpace(alone.id, for: ID.recordingC, byHand: true)
        h.store.remoteDelete(.folder(alone))
        try h.context.save()
        #expect(try h.recording(ID.recordingC).spaceID == alone.id)
        // A tag of the same name is never a survivor for a space.
        _ = try insert(h, id: UUID(), name: "Duo", kind: .tag, minutes: 1)
        let duo = try insert(h, id: UUID(), name: "Duo", kind: .space, minutes: 4)
        try h.store.setSpace(duo.id, for: ID.recordingC, byHand: true)
        h.store.remoteDelete(.folder(duo))
        try h.context.save()
        #expect(try h.recording(ID.recordingC).spaceID == duo.id)
    }

    @Test func mergedRulesAreTheSameInAnyOrder() {
        let a = SpaceRules(filingDeviceIDs: ["b", "a"], claudeCanRead: true)
        let b = SpaceRules(filingDeviceIDs: ["c", "a"], claudeCanRead: true)
        let off = SpaceRules(filingDeviceIDs: [], claudeCanRead: false)
        #expect(InvariantRepair.mergedSpaceRules([a, b]) == SpaceRules(filingDeviceIDs: ["a", "b", "c"], claudeCanRead: true))
        #expect(InvariantRepair.mergedSpaceRules([b, a]) == InvariantRepair.mergedSpaceRules([a, b]))
        #expect(InvariantRepair.mergedSpaceRules([a, off]).claudeCanRead == false)
        #expect(InvariantRepair.mergeKey(Folder(name: " Work ", createdAt: Seeds.Dates.a)) == "tag|work")
    }
}
