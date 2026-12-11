import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Tags on saved voices (schema V11, `voice-tags.md`): the same tags recordings use, set, added and removed per voice;
/// deleting, renaming onto a taken name and sync's same-name repair reach voices as they reach recordings; merging two
/// people keeps both people's tags; ids of tags not arrived are kept; and tags never change what matching reads. Runs
/// on the `library` seed: Liam and Karan saved, no voice tagged; tags Work (oldest), Personal and Ideas.
@Suite("Tags: voices in the store")
@MainActor
struct VoiceTagStoreTests {
    typealias ID = Seeds.ID
    typealias SaveCounter = TagStoreTests.SaveCounter

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    func sorted(_ ids: [UUID]) -> [UUID] { ids.sorted { $0.uuidString < $1.uuidString } }

    func voice(_ h: WP3Harness, _ id: UUID) throws -> VoiceProfile { try h.store.profile(id) }

    @Test func aVoiceStartsWithNoTagsAndIsTaggedLikeARecording() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let liam = try voice(h, ID.liam)
        #expect(liam.tagIDs == nil && liam.tagIDSet.isEmpty && !liam.hasTag(ID.tagWork))
        let saves = SaveCounter(h.context)

        // Removing a tag a voice never had, or setting no tags on a voice never tagged, writes nothing.
        try h.store.removeTag(ID.tagWork, fromVoice: ID.liam)
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [])
        #expect(liam.tagIDs == nil && saves.value == 0)

        // A set is stored sorted; one save per change, none for a repeat.
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagIdeas, ID.tagWork])
        #expect(liam.tagIDs == sorted([ID.tagIdeas, ID.tagWork]) && saves.value == 1)
        try h.store.addTag(ID.tagWork, toVoice: ID.liam)
        #expect(saves.value == 1)
        try h.store.addTag(ID.tagPersonal, toVoice: ID.liam)
        #expect(liam.tagIDs == sorted([ID.tagIdeas, ID.tagWork, ID.tagPersonal]) && saves.value == 2)
        try h.store.removeTag(ID.tagIdeas, fromVoice: ID.liam)
        #expect(liam.tagIDSet == [ID.tagWork, ID.tagPersonal] && saves.value == 3)

        // The last tag removed leaves a real "no tags".
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [])
        #expect(liam.tagIDs == [] && saves.value == 4)

        // A tag that is not on this device cannot be added; a voice that is not here cannot be tagged.
        let unknown = UUID(uuidString: "F0000000-0000-4000-8000-0000000000E1")!
        #expect(throws: StoreError.self) { try h.store.addTag(unknown, toVoice: ID.liam) }
        #expect(throws: StoreError.self) { try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [unknown]) }
        #expect(throws: StoreError.self) { try h.store.addTag(ID.tagWork, toVoice: unknown) }
        #expect(liam.tagIDs == [] && saves.value == 4)

        // Recordings are untouched by a voice's tags.
        #expect(try h.recording(ID.recordingC).tagIDSet.isEmpty)
        #expect(try h.recording(ID.recordingA).tagIDSet == [ID.tagWork])
    }

    @Test func addTagNamedFindsOrMakesTheTagOnAVoiceInOneSave() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let saves = SaveCounter(h.context)
        // "work" is the existing Work.
        #expect(try h.store.addTag(named: " work ", emoji: nil, toVoice: ID.karan) == ID.tagWork)
        #expect(try voice(h, ID.karan).tagIDs == [ID.tagWork] && saves.value == 1)
        // A new name makes the tag and tags the voice in one save; the tag is a plain tag recordings can use too.
        let family = try h.store.addTag(named: "Family", emoji: "🏡", toVoice: ID.karan)
        #expect(try h.store.folder(family).name == "🏡 Family" && saves.value == 2)
        #expect(try voice(h, ID.karan).tagIDSet == [ID.tagWork, family])
        try h.store.addTag(family, toRecording: ID.recordingC)
        #expect(try h.recording(ID.recordingC).tagIDSet == [family])
        #expect(throws: StoreError.invalidName) { _ = try h.store.addTag(named: "  ", emoji: nil, toVoice: ID.karan) }
    }

    /// Deleting a tag takes it off every voice as well as every recording; voices and recordings are kept.
    @Test func deletingATagTakesItOffEveryVoice() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagWork, ID.tagIdeas])
        try h.store.setVoiceTags(profileID: ID.karan, tagIDs: [ID.tagWork])
        try h.store.deleteTag(id: ID.tagWork)
        #expect(try voice(h, ID.liam).tagIDs == [ID.tagIdeas])
        #expect(try voice(h, ID.karan).tagIDs == [])
        #expect(try h.count(VoiceProfile.self) == 2)
        #expect(try h.recording(ID.recordingB).tagIDSet == [ID.tagIdeas])
    }

    /// Renaming a tag onto a taken name merges it: every voice with the old tag gets the surviving one, once.
    @Test func renamingOntoATakenNameMovesVoicesToTheSurvivor() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagIdeas])
        try h.store.setVoiceTags(profileID: ID.karan, tagIDs: [ID.tagIdeas, ID.tagWork])
        try h.store.renameTag(id: ID.tagIdeas, name: "work")
        #expect(try voice(h, ID.liam).tagIDs == [ID.tagWork])
        #expect(try voice(h, ID.karan).tagIDs == [ID.tagWork])
        #expect(try h.context.fetch(FetchDescriptor<Folder>()).map(\.id).contains(ID.tagIdeas) == false)
        // A plain rename changes no voice: the voice names the tag by id.
        let before = try voice(h, ID.liam).tagIDs
        try h.store.renameTag(id: ID.tagWork, name: "Office")
        #expect(try voice(h, ID.liam).tagIDs == before)
        #expect(try voice(h, ID.liam).tags(resolvingIn: try h.store.tagIndex()).map(\.title) == ["Office"])
    }

    /// Sync's same-name repair (two devices each made "Clients") keeps the oldest tag, and voices follow it as
    /// recordings do.
    @Test func theSameNameRepairMovesVoicesToTheOldestTag() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let made = Seeds.Dates.d
        let older = Folder(id: UUID(uuidString: "F0000000-0000-4000-8000-0000000000C1")!, name: "Clients",
                           createdAt: made)
        let newer = Folder(id: UUID(uuidString: "F0000000-0000-4000-8000-0000000000C2")!, name: "clients",
                           createdAt: made.addingTimeInterval(60))
        h.context.insert(older)
        h.context.insert(newer)
        try h.context.save()
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [newer.id])
        try h.store.setVoiceTags(profileID: ID.karan, tagIDs: [older.id, newer.id, ID.tagWork])
        let result = try InvariantRepair.run(h.store, touchedRecordings: [])
        try h.context.save()
        #expect(result.changed)
        #expect(try voice(h, ID.liam).tagIDs == [older.id])
        #expect(try voice(h, ID.karan).tagIDs == sorted([older.id, ID.tagWork]))
    }

    /// Merging two people keeps both people's tags on the voice that stays; a voice never tagged adds none.
    @Test func mergingTwoVoicesKeepsBothVoicesTags() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagWork])
        try h.store.setVoiceTags(profileID: ID.karan, tagIDs: [ID.tagIdeas, ID.tagWork])
        try h.store.mergeProfiles(source: ID.karan, into: ID.liam)
        #expect(try voice(h, ID.liam).tagIDs == sorted([ID.tagIdeas, ID.tagWork]))
        #expect(try h.count(VoiceProfile.self) == 1)
    }

    @Test func mergingAnUntaggedVoiceChangesNoTags() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.mergeProfiles(source: ID.karan, into: ID.liam)
        #expect(try voice(h, ID.liam).tagIDs == nil)

        let h2 = try seeded()
        defer { h2.cleanup() }
        try h2.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagWork])
        try h2.store.mergeProfiles(source: ID.karan, into: ID.liam)
        #expect(try voice(h2, ID.liam).tagIDs == [ID.tagWork])
    }

    /// An id whose tag has not arrived (written by sync) is kept when the user sets the tags they can see, skipped when
    /// shown, and shows once the tag arrives.
    @Test func tagsNotArrivedAreKeptOnAVoiceAndSkipped() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let arriving = UUID(uuidString: "F0000000-0000-4000-8000-0000000000EE")!
        let liam = try voice(h, ID.liam)
        liam.tagIDs = sorted([ID.tagWork, arriving])
        try h.context.save()
        #expect(liam.tags(resolvingIn: try h.store.tagIndex()).map(\.id) == [ID.tagWork])
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagIdeas])
        #expect(liam.tagIDSet == [ID.tagIdeas, arriving])
        try h.store.removeTag(arriving, fromVoice: ID.liam)
        #expect(liam.tagIDs == [ID.tagIdeas])
        h.context.insert(Folder(id: arriving, name: "Arrived", createdAt: Seeds.Dates.a))
        try h.store.addTag(arriving, toVoice: ID.liam)
        #expect(liam.tags(resolvingIn: try h.store.tagIndex()).map(\.title) == ["Arrived", "Ideas"])
    }

    /// A voice tag edit changes the voice's row in the save, so sync's change detector collects it.
    @Test func aVoiceTagEditMarksTheVoiceForSync() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let detector = ChangeDetector(store: h.store, clock: .frozen(Seeds.Dates.d))
        detector.startObserving()
        defer { detector.stopObserving() }
        #expect(!detector.hasCollected)
        try h.store.addTag(ID.tagIdeas, toVoice: ID.liam)
        #expect(detector.hasCollected)
        detector.discardCollected()
        try h.store.removeTag(ID.tagIdeas, fromVoice: ID.liam)
        #expect(detector.hasCollected)
    }

    /// A tag shared with someone shares recordings only: a voice carrying it adds nothing to what the people get (the
    /// projection reads recordings, never voices).
    @Test func aSharedTagOnAVoiceSharesNothing() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagPersonal), level: .audio)   // Personal is on no recording
        let before = try h.store.shareProjectionInput()
        #expect(before.recordings.isEmpty)
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagPersonal])
        try h.store.setVoiceTags(profileID: ID.karan, tagIDs: [ID.tagPersonal, ID.tagWork])
        #expect(try h.store.shareProjectionInput() == before)
    }

    /// Tags never reach voice matching: the candidates the matcher reads and the voice matching log are the same with
    /// and without tags on every voice.
    @Test func tagsNeverChangeWhatMatchingReads() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let key = try voice(h, ID.liam).embeddingModelKey
        let candidates = try h.store.matchCandidates(modelKey: key)
        let log = try h.store.matchingLog()
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagWork, ID.tagIdeas])
        try h.store.addTag(named: "Family", emoji: nil, toVoice: ID.karan)
        #expect(try h.store.matchCandidates(modelKey: key) == candidates)
        #expect(try h.store.matchingLog() == log)
    }
}
