import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Spaces in the store (`spaces.md` "Store API", tranche 1.3): create, rename, reorder and delete a space, set a
/// recording's space, the people in a space and its rules, and the counts Manage Spaces shows. Runs on the `library`
/// seed: tags Work (oldest), Personal and Ideas; A tagged Work, B Work and Ideas, C untagged; Liam and Karan saved.
/// Every write is one save at most and none when nothing changes; that save is what queues sync (`SpacesSyncTests`).
/// (`Testing.Tag` shadows the `Tag` alias here, so the tests say `Folder`.)
@Suite("Spaces: the store")
@MainActor
struct SpacesStoreTests {
    typealias ID = Seeds.ID
    typealias SaveCounter = TagStoreTests.SaveCounter

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    func folder(_ h: WP3Harness, _ id: UUID) throws -> Folder { try h.store.folder(id) }
    func folders(_ h: WP3Harness) throws -> [Folder] { try h.context.fetch(FetchDescriptor<Folder>()) }

    // MARK: Create

    @Test func createMakesASpaceLastWithTheDefaultRules() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let saves = SaveCounter(h.context)
        let club = try h.store.createSpace(name: "  Footy club ")
        #expect(saves.value == 1)
        let f = try folder(h, club)
        #expect(f.name == "Footy club" && f.kind == .space && f.kindRaw == "space" && f.isSpace)
        #expect(f.spaceOrder == 0)
        #expect(f.spaceRulesData == nil && f.spaceRules == SpaceRules())
        #expect(f.createdAt == Seeds.Dates.d)

        let reno = try h.store.createSpace(name: "🔨 Renovation")
        #expect(try folder(h, reno).name == "🔨 Renovation")
        #expect(try folder(h, reno).spaceOrder == 1)
        #expect(try h.store.spaces().map(\.id) == [club, reno])
        #expect(saves.value == 2)

        // A space after a reorder still goes after the highest order.
        try h.store.reorderSpaces([reno, club])
        let third = try h.store.createSpace(name: "Personal stuff")
        #expect(try folder(h, third).spaceOrder == 2)
        #expect(try h.store.spaces().map(\.id) == [reno, club, third])
    }

    /// Spaces and tags share one name space: a space can't take a tag's name or another space's, by name or by title
    /// whatever the emoji; empty and over-long names are refused too. Nothing is written.
    @Test func createRefusesEmptyLongAndTakenNames() throws {
        let h = try seeded()
        defer { h.cleanup() }
        _ = try h.store.createSpace(name: "Footy club")
        let before = try folders(h).count
        let saves = SaveCounter(h.context)
        for name in ["", "   ", "work", " WORK ", "💼 Work", "footy CLUB", "⚽️ Footy club",
                     String(repeating: "a", count: Spaces.maxNameLength + 1)] {
            #expect(throws: StoreError.invalidName, "\(name)") { _ = try h.store.createSpace(name: name) }
        }
        #expect(saves.value == 0)
        #expect(try folders(h).count == before)
        // 40 characters is fine.
        _ = try h.store.createSpace(name: String(repeating: "b", count: Spaces.maxNameLength))
    }

    // MARK: Rename

    @Test func renameFollowsTheNameRulesAndNeverMerges() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let club = try h.store.createSpace(name: "Footy club")
        let reno = try h.store.createSpace(name: "Renovation")
        let saves = SaveCounter(h.context)

        try h.store.renameSpace(id: club, name: " Club ")
        #expect(try folder(h, club).name == "Club" && saves.value == 1)
        // The same name in another case is a rename of its own; the same name again writes nothing.
        try h.store.renameSpace(id: club, name: "CLUB")
        #expect(try folder(h, club).name == "CLUB" && saves.value == 2)
        try h.store.renameSpace(id: club, name: "CLUB")
        #expect(saves.value == 2)

        // A tag's name, another space's, empty: refused, nothing merged or written.
        for name in ["Personal", "renovation", "", "💡 Ideas"] {
            #expect(throws: StoreError.invalidName, "\(name)") { try h.store.renameSpace(id: club, name: name) }
        }
        #expect(try folder(h, club).name == "CLUB")
        #expect(try folder(h, reno).name == "Renovation")
        #expect(try folders(h).count == 5 && saves.value == 2)

        // An ordinary tag is not a space.
        #expect(throws: StoreError.self) { try h.store.renameSpace(id: ID.tagWork, name: "Office") }
        #expect(try folder(h, ID.tagWork).title == "Work")
    }

    /// A share rule on a space follows its name, as a tag's does.
    @Test func renameRefreshesTheShareRulesNameKey() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let club = try h.store.createSpace(name: "Footy club")
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(club), level: .summary)
        try h.store.renameSpace(id: club, name: "Club")
        let rule = try #require(try h.store.shareRules().first)
        #expect(rule.targetID == club && rule.tagNameKey == "club")
    }

    // MARK: Reorder

    @Test func reorderWritesZeroOneTwoAndSkipsWhatIsNotASpace() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let a = try h.store.createSpace(name: "Alpha")
        let b = try h.store.createSpace(name: "Bravo")
        let c = try h.store.createSpace(name: "Charlie")
        let saves = SaveCounter(h.context)

        // Unknown ids, a tag and a repeat are skipped; a space left out keeps its place after the listed ones.
        try h.store.reorderSpaces([c, ID.tagWork, UUID(), a, c])
        #expect(try h.store.spaces().map(\.id) == [c, a, b])
        #expect(try [c, a, b].map { try folder(h, $0).spaceOrder } == [0, 1, 2])
        #expect(try folder(h, ID.tagWork).spaceOrder == nil)
        #expect(saves.value == 1)

        // The same order again writes nothing.
        try h.store.reorderSpaces([c, a, b])
        #expect(saves.value == 1)

        // Equal orders (two devices reordering at once) sort by name and never jump; a reorder makes them 0, 1, 2.
        try folder(h, a).spaceOrder = 0
        try h.context.save()
        #expect(try h.store.spaces().map(\.id) == [a, c, b])
        try h.store.reorderSpaces([])
        #expect(try [a, c, b].map { try folder(h, $0).spaceOrder } == [0, 1, 2])
    }

    // MARK: Delete

    /// Deleting a space keeps every recording (in no space, `spaceSetByHand` cleared so filing may file it again) and
    /// every voice (the id leaves their lists, their other tags stay), deletes its share rules and the folder, in one
    /// save.
    @Test func deleteKeepsRecordingsAndPeople() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let club = try h.store.createSpace(name: "Footy club")
        let other = try h.store.createSpace(name: "Renovation")
        try h.store.setSpace(club, for: ID.recordingA, byHand: true)
        try h.store.setSpace(club, for: ID.recordingB, byHand: false)
        try h.store.setSpace(other, for: ID.recordingC, byHand: true)
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagWork])
        try h.store.setPeople([ID.liam, ID.karan], inSpace: club)
        try h.store.setPeople([ID.karan], inSpace: other)
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(club), level: .transcript)
        try h.store.setShare(personID: sam, target: .tag(other), level: .summary)
        let recordings = try h.count(Recording.self), voices = try h.count(VoiceProfile.self)
        let tagsOfB = try h.recording(ID.recordingB).tagIDSet
        let saves = SaveCounter(h.context)

        try h.store.deleteSpace(id: club)
        #expect(saves.value == 1)
        #expect(throws: StoreError.self) { _ = try h.store.folder(club) }
        #expect(try h.count(Recording.self) == recordings)
        #expect(try h.count(VoiceProfile.self) == voices)
        for id in [ID.recordingA, ID.recordingB] {
            let r = try h.recording(id)
            #expect(r.spaceID == nil && r.spaceSetByHand == false && !r.isSpaceSetByHand, "\(id)")
        }
        #expect(try h.recording(ID.recordingB).tagIDSet == tagsOfB, "a recording keeps its tags")
        #expect(try h.recording(ID.recordingC).spaceID == other)
        #expect(try h.recording(ID.recordingC).isSpaceSetByHand)
        #expect(try h.store.profile(ID.liam).tagIDs == [ID.tagWork])
        #expect(try h.store.profile(ID.karan).tagIDs == [other])
        #expect(try h.store.shareRules().map(\.targetID) == [other])
        #expect(try h.store.spaces().map(\.id) == [other])

        // An ordinary tag is not deleted through deleteSpace.
        #expect(throws: StoreError.self) { try h.store.deleteSpace(id: ID.tagWork) }
        #expect(try h.store.folder(ID.tagWork).title == "Work")
    }

    // MARK: A recording's space

    @Test func setSpaceByHandAndByFiling() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let club = try h.store.createSpace(name: "Footy club")
        let reno = try h.store.createSpace(name: "Renovation")
        let saves = SaveCounter(h.context)

        // Filing puts a recording in a space, not by hand.
        try h.store.setSpace(club, for: ID.recordingA, byHand: false)
        var r = try h.recording(ID.recordingA)
        #expect(r.spaceID == club && r.spaceSetByHand == false && saves.value == 1)
        // The same again writes nothing.
        try h.store.setSpace(club, for: ID.recordingA, byHand: false)
        #expect(saves.value == 1)

        // The user moves it; filing never moves it again, not even to no space.
        try h.store.moveRecording(ID.recordingA, toSpace: reno)
        r = try h.recording(ID.recordingA)
        #expect(r.spaceID == reno && r.isSpaceSetByHand && saves.value == 2)
        try h.store.setSpace(club, for: ID.recordingA, byHand: false)
        try h.store.setSpace(nil, for: ID.recordingA, byHand: false)
        #expect(r.spaceID == reno && saves.value == 2)

        // The user chooses no space: a value that syncs (`spaceSetByHand` true, `spaceID` nil).
        try h.store.setSpace(nil, for: ID.recordingA, byHand: true)
        #expect(r.spaceID == nil && r.spaceSetByHand == true && saves.value == 3)

        // Tags are untouched by a recording's space.
        #expect(r.tagIDSet == [ID.tagWork])

        // A tag, an unknown id or an unknown recording is refused; nothing is written.
        #expect(throws: StoreError.self) { try h.store.setSpace(ID.tagWork, for: ID.recordingB, byHand: true) }
        #expect(throws: StoreError.self) { try h.store.setSpace(UUID(), for: ID.recordingB, byHand: true) }
        #expect(throws: StoreError.self) { try h.store.setSpace(club, for: UUID(), byHand: true) }
        #expect(try h.recording(ID.recordingB).spaceID == nil)
        #expect(try h.recording(ID.recordingB).spaceSetByHand == nil)
        #expect(try h.recording(ID.recordingB).tagIDSet.contains(club) == false, "a space never goes in tagIDs")
        #expect(saves.value == 3)
    }

    // MARK: People

    @Test func setPeopleWritesExactlyTheseVoices() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let club = try h.store.createSpace(name: "Footy club")
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagIdeas])
        let saves = SaveCounter(h.context)

        try h.store.setPeople([ID.liam, ID.karan], inSpace: club)
        #expect(saves.value == 1)
        #expect(try h.store.profile(ID.liam).tagIDSet == [ID.tagIdeas, club])
        #expect(try h.store.profile(ID.karan).tagIDs == [club])

        try h.store.setPeople([ID.karan], inSpace: club)
        #expect(saves.value == 2)
        #expect(try h.store.profile(ID.liam).tagIDs == [ID.tagIdeas], "Liam keeps his other tags")
        #expect(try h.store.profile(ID.karan).tagIDs == [club])

        // The same set again writes nothing.
        try h.store.setPeople([ID.karan], inSpace: club)
        #expect(saves.value == 2)

        // An unknown voice is refused before anything is written; so is a tag or an unknown id as the space.
        #expect(throws: StoreError.self) { try h.store.setPeople([ID.liam, UUID()], inSpace: club) }
        #expect(throws: StoreError.self) { try h.store.setPeople([ID.liam], inSpace: ID.tagWork) }
        #expect(throws: StoreError.self) { try h.store.setPeople([ID.liam], inSpace: UUID()) }
        #expect(try h.store.profile(ID.liam).tagIDs == [ID.tagIdeas] && saves.value == 2)

        // Nobody: the last voice's list becomes a real empty list.
        try h.store.setPeople([], inSpace: club)
        #expect(try h.store.profile(ID.karan).tagIDs == [] && saves.value == 3)
    }

    // MARK: Rules

    @Test func setRulesStoresTheEncodedRules() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let club = try h.store.createSpace(name: "Footy club")
        let saves = SaveCounter(h.context)

        // The defaults on a space never given rules write nothing.
        try h.store.setRules(SpaceRules(), forSpace: club)
        #expect(try folder(h, club).spaceRulesData == nil && saves.value == 0)

        let rules = SpaceRules(filingDeviceIDs: ["device-b", "device-a"], claudeCanRead: false)
        try h.store.setRules(rules, forSpace: club)
        #expect(saves.value == 1)
        #expect(try folder(h, club).spaceRulesData == rules.encoded())
        #expect(try folder(h, club).spaceRules == SpaceRules(filingDeviceIDs: ["device-a", "device-b"], claudeCanRead: false))
        // The same rules, devices in another order: nothing.
        try h.store.setRules(SpaceRules(filingDeviceIDs: ["device-a", "device-b", "device-a"], claudeCanRead: false),
                             forSpace: club)
        #expect(saves.value == 1)
        // Back to the defaults: a value, so the change syncs.
        try h.store.setRules(SpaceRules(), forSpace: club)
        #expect(saves.value == 2)
        #expect(try folder(h, club).spaceRulesData == SpaceRules().encoded())

        #expect(throws: StoreError.self) { try h.store.setRules(rules, forSpace: ID.tagWork) }
        #expect(try folder(h, ID.tagWork).spaceRulesData == nil)
    }

    // MARK: Lists and counts

    @Test func spacesListsSpacesOnlyAndTagsListsLeaveThemOut() throws {
        let h = try seeded()
        defer { h.cleanup() }
        #expect(try h.store.spaces().isEmpty)
        let club = try h.store.createSpace(name: "Footy club")
        #expect(try h.store.spaces().map(\.id) == [club])
        let all = try folders(h)
        #expect(Set(Spaces.plainTags(all).map(\.id)) == [ID.tagWork, ID.tagPersonal, ID.tagIdeas])
        #expect(Spaces.spaceIDs(all) == [club])
        #expect(Spaces.items(all).map(\.name) == ["Footy club"])
    }

    /// A space's id in a recording's tag list (a build before V11 sees spaces as tags and can add one, or make it the
    /// legacy folder) is never resolved as one of the recording's tags: the space is shown by `spaceID` alone. Before
    /// the fix `tags` and `tags(resolvingIn:)` listed it beside the tags.
    @Test func aSpaceInARecordingsTagListIsNeverOneOfItsTags() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let club = try h.store.createSpace(name: "Footy club")
        let b = try h.recording(ID.recordingB)
        b.tagIDs = [ID.tagWork, ID.tagIdeas, club]
        try h.context.save()
        let byID = Dictionary(try folders(h).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(Set(b.tags(resolvingIn: byID).map(\.id)) == [ID.tagWork, ID.tagIdeas])
        #expect(Set(b.tags.map(\.id)) == [ID.tagWork, ID.tagIdeas])
        // A recording an older build left with the space as its only (legacy) folder has no tags.
        let c = try h.recording(ID.recordingC)
        c.tagIDs = nil
        c.folder = try folder(h, club)
        try h.context.save()
        #expect(c.tags.isEmpty)
        #expect(c.tags(resolvingIn: byID).isEmpty)
    }

    /// Recordings and people per space, zeros included; "No space" counts recordings with no space or a space that
    /// is not here, so the two add up to every recording.
    @Test func countsPerSpaceAndNoSpace() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let total = try h.count(Recording.self)
        #expect(try h.store.spaceCounts().isEmpty)
        #expect(try h.store.noSpaceCount() == total)

        let club = try h.store.createSpace(name: "Footy club")
        let reno = try h.store.createSpace(name: "Renovation")
        try h.store.setSpace(club, for: ID.recordingA, byHand: true)
        try h.store.setSpace(club, for: ID.recordingB, byHand: false)
        try h.store.setPeople([ID.liam, ID.karan], inSpace: club)
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [club, ID.tagWork])

        var counts = try h.store.spaceCounts()
        #expect(counts[club] == SpaceCounts(recordings: 2, people: 2))
        #expect(counts[reno] == SpaceCounts(recordings: 0, people: 0))
        #expect(counts[ID.tagWork] == nil, "tags are not counted as spaces")
        #expect(try h.store.noSpaceCount() == total - 2)

        // A space id that names no space here (deleted elsewhere, or not arrived) reads as no space.
        try h.recording(ID.recordingC).setSpace(UUID(), byHand: false)
        try h.context.save()
        counts = try h.store.spaceCounts()
        let noSpace = try h.store.noSpaceCount()
        #expect(counts.values.map(\.recordings).reduce(0, +) + noSpace == total)
        #expect(noSpace == total - 2)
    }
}
