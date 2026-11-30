import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The tag store API (schema V6; a tag is a `Folder`): find-or-create by name, rename (merging onto a taken name),
/// delete, per-recording and bulk edits, the primary tag (`Recording.folder`) kept inside the set, ids of tags not
/// arrived kept, and tags read from the legacy folder while a recording's tags were never written. Runs on the
/// `library` seed: Work (oldest), Personal, Ideas; A tagged Work, B Work and Ideas (Work primary), C untagged.
@Suite("Tags: store")
@MainActor
struct TagStoreTests {
    typealias ID = Seeds.ID

    /// Counts the context's saves, so a no-op can be shown to save nothing. `didSave` is posted on the saving
    /// thread, the main thread here.
    final class SaveCounter: @unchecked Sendable {
        private(set) var value = 0
        private var token: (any NSObjectProtocol)?
        init(_ context: ModelContext) {
            token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) {
                [weak self] _ in self?.value += 1
            }
        }
        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    func sorted(_ ids: [UUID]) -> [UUID] { ids.sorted { $0.uuidString < $1.uuidString } }

    // MARK: Names

    @Test func nameKeyIsTheRepairKey() throws {
        for name in ["Work", " work ", "WORK\n", "Café", "  ", "Client X"] {
            #expect(Folder.nameKey(name) == InvariantRepair.folderKey(name), "\(name)")
        }
        let a = Folder(id: UUID(uuidString: "F0000000-0000-4000-8000-0000000000B0")!, name: "a", createdAt: Seeds.Dates.c)
        let b = Folder(id: UUID(uuidString: "F0000000-0000-4000-8000-0000000000A0")!, name: "b",
                       createdAt: Seeds.Dates.c.addingTimeInterval(0.0004))   // the same millisecond: the id decides
        let c = Folder(name: "c", createdAt: Seeds.Dates.a)
        for (x, y) in [(a, b), (b, a), (a, c), (c, b)] {
            #expect(Folder.olderFirst(x, y) == InvariantRepair.older(x, y))
        }
        #expect(Folder.olderFirst(b, a) && Folder.olderFirst(a, c))
    }

    /// A tag name is 1 to 40 characters after trimming; the tag fields cut input at that length, and the store refuses
    /// anything longer, however it arrives.
    @Test func aTagNameLongerThanTheLimitIsRefused() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let longest = String(repeating: "a", count: Folder.maxNameLength)
        let tooLong = longest + "a"
        #expect(Folder.maxNameLength == 40)
        #expect(throws: StoreError.invalidName) { _ = try h.store.createTag(name: tooLong) }
        #expect(throws: StoreError.invalidName) { try h.store.renameTag(id: ID.tagIdeas, name: tooLong) }
        #expect(throws: StoreError.invalidName) { try h.store.addTag(named: tooLong, toRecording: ID.recordingA) }
        // Surrounding spaces do not count towards the limit.
        _ = try h.store.createTag(name: "  \(longest)  ")
    }

    @Test func createTagTrimsAndFindsTheExistingTag() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let saves = SaveCounter(h.context)
        #expect(throws: StoreError.invalidName) { _ = try h.store.createTag(name: " \n ") }
        // Same name ignoring case and surrounding spaces: the existing tag, nothing saved.
        #expect(try h.store.createTag(name: "  wORK ") == ID.tagWork)
        #expect(try saves.value == 0 && (try h.count(Folder.self)) == 3)
        // A new name is trimmed and saved once.
        let client = try h.store.createTag(name: "  Client X ")
        #expect(try h.store.folder(client).name == "Client X" && (try h.store.folder(client).createdAt) == Seeds.Dates.d)
        #expect(try saves.value == 1 && (try h.count(Folder.self)) == 4)
        #expect(try h.store.createTag(name: "client x") == client)
        // Two same-name tags (made before tags, or with sync off): the oldest is the one.
        let older = Folder(name: "ideas", createdAt: Seeds.Dates.tagWork.addingTimeInterval(-60))
        h.context.insert(older)
        try h.context.save()
        #expect(try h.store.createTag(name: "Ideas") == older.id)
        #expect(try h.count(Recording.self) == 3)
    }

    @Test func renameTagRenamesOrMergesIntoTheTakenName() throws {
        let h = try seeded()
        defer { h.cleanup() }
        #expect(throws: StoreError.invalidName) { try h.store.renameTag(id: ID.tagIdeas, name: "  ") }
        #expect(throws: StoreError.self) { try h.store.renameTag(id: UUID(), name: "x") }
        // A plain rename, and one in other letter case, keep the tag.
        try h.store.renameTag(id: ID.tagPersonal, name: " Home ")
        #expect(try h.store.folder(ID.tagPersonal).name == "Home")
        try h.store.renameTag(id: ID.tagPersonal, name: "HOME")
        #expect(try h.store.folder(ID.tagPersonal).name == "HOME" && (try h.count(Folder.self)) == 3)

        // C has Home as a derived tag (its folder, never written); A has Home written as its primary tag.
        try h.store.move(recordingID: ID.recordingC, toFolder: ID.tagPersonal)
        try h.store.setTags(recordingID: ID.recordingA, tagIDs: [ID.tagPersonal])
        #expect(try h.recording(ID.recordingA).folder?.id == ID.tagPersonal)
        // B has Work and Ideas; renaming Work to "ideas" merges Work into Ideas, which keeps its own name.
        try h.store.renameTag(id: ID.tagWork, name: " ideas")
        #expect(throws: StoreError.self) { try h.store.folder(ID.tagWork) }
        #expect(try h.store.folder(ID.tagIdeas).name == "💡 Ideas")
        let b = try h.recording(ID.recordingB)
        #expect(b.tagIDs == [ID.tagIdeas] && b.folder?.id == ID.tagIdeas)

        // Renaming Home to "Ideas" merges it too: A's primary tag moves to the survivor, C's folder follows unwritten.
        try h.store.renameTag(id: ID.tagPersonal, name: "Ideas")
        let a = try h.recording(ID.recordingA), c = try h.recording(ID.recordingC)
        #expect(a.tagIDs == [ID.tagIdeas] && a.folder?.id == ID.tagIdeas)
        #expect(c.tagIDs == nil && c.folder?.id == ID.tagIdeas && c.tags.map(\.title) == ["Ideas"])
        #expect(try h.count(Folder.self) == 1 && (try h.count(Recording.self)) == 3)
    }

    @Test func deleteTagUntagsEveryRecordingAndKeepsThem() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.move(recordingID: ID.recordingC, toFolder: ID.tagWork)   // C: Work, derived from its folder
        try h.store.deleteTag(id: ID.tagWork)
        let a = try h.recording(ID.recordingA), b = try h.recording(ID.recordingB), c = try h.recording(ID.recordingC)
        #expect(a.tagIDs == [] && a.folder == nil)
        // B keeps Ideas, which becomes its primary tag.
        #expect(b.tagIDs == [ID.tagIdeas] && b.folder?.id == ID.tagIdeas)
        #expect(c.tagIDs == nil && c.folder == nil && c.tags.isEmpty)
        #expect(try h.count(Recording.self) == 3 && (try h.count(Folder.self)) == 2)
        #expect(throws: StoreError.self) { try h.store.deleteTag(id: ID.tagWork) }
        // A tag on no recording just goes.
        try h.store.deleteTag(id: ID.tagPersonal)
        #expect(try h.count(Folder.self) == 1 && (try h.count(Recording.self)) == 3)
    }

    // MARK: A recording's tags

    @Test func setTagsWritesTheSetAndKeepsThePrimaryInside() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let saves = SaveCounter(h.context)
        // The same set (written or derived) saves nothing.
        try h.store.setTags(recordingID: ID.recordingB, tagIDs: [ID.tagIdeas, ID.tagWork])
        try h.store.setTags(recordingID: ID.recordingC, tagIDs: [])
        #expect(try saves.value == 0 && (try h.recording(ID.recordingC).tagIDs) == nil)

        // Sorted by uuidString; the primary stays while it is in the set.
        try h.store.setTags(recordingID: ID.recordingC, tagIDs: [ID.tagIdeas, ID.tagPersonal, ID.tagWork])
        let c = try h.recording(ID.recordingC)
        #expect(c.tagIDs == sorted([ID.tagIdeas, ID.tagPersonal, ID.tagWork]))
        #expect(c.folder?.id == ID.tagWork)   // none before: the oldest
        try h.store.setTags(recordingID: ID.recordingC, tagIDs: [ID.tagIdeas, ID.tagPersonal])
        #expect(c.folder?.id == ID.tagPersonal)   // Work went: the oldest left
        try h.store.setTags(recordingID: ID.recordingC, tagIDs: [ID.tagIdeas, ID.tagPersonal, ID.tagWork])
        #expect(c.folder?.id == ID.tagPersonal)   // the current primary stays
        #expect(c.tags.map(\.title) == ["Ideas", "Personal", "Work"])

        // An empty set is a real "no tags", never nil.
        try h.store.setTags(recordingID: ID.recordingC, tagIDs: [])
        #expect(c.tagIDs == [] && c.folder == nil && c.tags.isEmpty)
        #expect(saves.value == 4)

        // An id new to the recording must be a tag here; nothing changes when one is not.
        #expect(throws: StoreError.self) { try h.store.setTags(recordingID: ID.recordingA, tagIDs: [ID.tagIdeas, UUID()]) }
        #expect(try h.recording(ID.recordingA).tagIDs == [ID.tagWork])
        #expect(throws: StoreError.self) { try h.store.setTags(recordingID: UUID(), tagIDs: []) }
        #expect(saves.value == 4)
    }

    @Test func tagsNotArrivedAreKeptAndSkipped() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let arriving = UUID(uuidString: "F0000000-0000-4000-8000-0000000000EE")!
        let a = try h.recording(ID.recordingA)
        a.tagIDs = sorted([ID.tagWork, arriving])   // as sync writes a set whose second tag has not arrived
        try h.context.save()
        #expect(a.tags.map(\.id) == [ID.tagWork] && a.tagIDSet == [ID.tagWork, arriving])
        // No screen can show it, so setting the tags the user sees keeps it; removing it by id works.
        try h.store.setTags(recordingID: ID.recordingA, tagIDs: [ID.tagIdeas])
        #expect(a.tagIDSet == [ID.tagIdeas, arriving] && a.folder?.id == ID.tagIdeas)
        try h.store.removeTag(arriving, fromRecording: ID.recordingA)
        #expect(a.tagIDs == [ID.tagIdeas])
        // Once it arrives it shows, by name.
        h.context.insert(Folder(id: arriving, name: "Arrived", createdAt: Seeds.Dates.a))
        a.tagIDs = sorted([ID.tagIdeas, arriving])
        #expect(a.tags.map(\.title) == ["Arrived", "Ideas"])
    }

    @Test func addAndRemoveOneTag() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let saves = SaveCounter(h.context)
        // C has no tags written: adding one writes the full set.
        try h.store.addTag(ID.tagIdeas, toRecording: ID.recordingC)
        let c = try h.recording(ID.recordingC)
        #expect(c.tagIDs == [ID.tagIdeas] && c.folder?.id == ID.tagIdeas)
        try h.store.addTag(ID.tagIdeas, toRecording: ID.recordingC)       // already there
        try h.store.removeTag(ID.tagPersonal, fromRecording: ID.recordingC) // not there
        #expect(saves.value == 1)
        try h.store.addTag(ID.tagWork, toRecording: ID.recordingC)
        #expect(c.tagIDSet == [ID.tagIdeas, ID.tagWork] && c.folder?.id == ID.tagIdeas)
        try h.store.removeTag(ID.tagIdeas, fromRecording: ID.recordingC)
        #expect(c.tagIDs == [ID.tagWork] && c.folder?.id == ID.tagWork)
        #expect(throws: StoreError.self) { try h.store.addTag(UUID(), toRecording: ID.recordingC) }
        #expect(throws: StoreError.self) { try h.store.addTag(ID.tagWork, toRecording: UUID()) }
        #expect(saves.value == 3)
    }

    @Test func addTagNamedFindsOrMakesTheTagInOneSave() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let saves = SaveCounter(h.context)
        let client = try h.store.addTag(named: " Client X ", toRecording: ID.recordingA)
        #expect(saves.value == 1)
        let a = try h.recording(ID.recordingA)
        #expect(try h.store.folder(client).name == "Client X")
        #expect(a.tagIDSet == [ID.tagWork, client] && a.folder?.id == ID.tagWork)
        // An existing name is picked, not duplicated; already on the recording saves nothing.
        #expect(try h.store.addTag(named: "client x", toRecording: ID.recordingA) == client)
        #expect(try h.store.addTag(named: "IDEAS", toRecording: ID.recordingA) == ID.tagIdeas)
        #expect(try saves.value == 2 && (try h.count(Folder.self)) == 4)
        #expect(throws: StoreError.invalidName) { try h.store.addTag(named: " ", toRecording: ID.recordingA) }
        // A missing recording fails before any tag is made.
        #expect(throws: StoreError.self) { try h.store.addTag(named: "Orphan", toRecording: UUID()) }
        #expect(try h.count(Folder.self) == 4 && saves.value == 2)
    }

    @Test func bulkAddAndRemoveSkipMissingRecordings() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let saves = SaveCounter(h.context)
        let all = [ID.recordingA, ID.recordingB, ID.recordingC, UUID()]
        try h.store.addTag(ID.tagPersonal, toRecordings: all)
        #expect(saves.value == 1)
        for id in [ID.recordingA, ID.recordingB, ID.recordingC] { #expect(try h.recording(id).hasTag(ID.tagPersonal)) }
        #expect(try h.recording(ID.recordingC).folder?.id == ID.tagPersonal)
        #expect(try h.recording(ID.recordingA).folder?.id == ID.tagWork)
        try h.store.addTag(ID.tagPersonal, toRecordings: all)   // nothing to do
        #expect(saves.value == 1)
        try h.store.removeTag(ID.tagWork, fromRecordings: all)
        #expect(saves.value == 2)
        #expect(try h.recording(ID.recordingA).tagIDs == [ID.tagPersonal] && (try h.recording(ID.recordingA).folder?.id == ID.tagPersonal))
        #expect(try h.recording(ID.recordingB).tagIDSet == [ID.tagIdeas, ID.tagPersonal])
        #expect(throws: StoreError.self) { try h.store.addTag(UUID(), toRecordings: all) }
        try h.store.removeTag(UUID(), fromRecordings: all)
        #expect(try saves.value == 2 && (try h.count(Recording.self)) == 3)
    }

    @Test func thePrimaryTagRule() {
        let old = Folder(name: "Old", createdAt: Seeds.Dates.c), mid = Folder(name: "Mid", createdAt: Seeds.Dates.b)
        let new = Folder(name: "New", createdAt: Seeds.Dates.a)
        let index = Dictionary(uniqueKeysWithValues: [old, mid, new].map { ($0.id, $0) })
        let set: Set<UUID> = [mid.id, new.id]
        #expect(LibraryStore.primaryTagID(preferred: new.id, current: mid.id, among: set, index: index) == new.id)
        #expect(LibraryStore.primaryTagID(preferred: old.id, current: mid.id, among: set, index: index) == mid.id)
        #expect(LibraryStore.primaryTagID(preferred: nil, current: old.id, among: set, index: index) == mid.id)
        #expect(LibraryStore.primaryTagID(preferred: nil, current: nil, among: set.union([UUID()]), index: index) == mid.id)
        #expect(LibraryStore.primaryTagID(preferred: nil, current: nil, among: [UUID()], index: index) == nil)
        #expect(LibraryStore.primaryTagID(preferred: nil, current: nil, among: [], index: index) == nil)
    }

    @Test func tagsShowInNameOrder() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let ten = try h.store.createTag(name: "Tag 10"), two = try h.store.createTag(name: "tag 2")
        let apple = try h.store.createTag(name: "apple")
        try h.store.setTags(recordingID: ID.recordingC, tagIDs: [ten, two, apple, ID.tagWork])
        let c = try h.recording(ID.recordingC)
        #expect(c.tags.map(\.title) == ["apple", "tag 2", "Tag 10", "Work"])
        let byID = try h.store.tagIndex()
        #expect(c.tags(resolvingIn: byID).map(\.id) == c.tags.map(\.id))
        c.tagIDs = [ID.tagWork, ID.tagWork]   // a duplicate shows once
        #expect(c.tags(resolvingIn: byID).map(\.id) == [ID.tagWork])
    }

    /// A tag edit changes the recording's row in the save, so sync's change detector collects the recording (the way a
    /// folder move is collected); the tag field itself joins the record's fields with sync.
    @Test func aTagEditMarksTheRecordingForSync() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let detector = ChangeDetector(store: h.store, clock: .frozen(Seeds.Dates.d))
        detector.startObserving()
        defer { detector.stopObserving() }
        #expect(!detector.hasCollected)
        try h.store.addTag(ID.tagIdeas, toRecording: ID.recordingA)
        #expect(detector.hasCollected)
        detector.discardCollected()
        try h.store.removeTag(ID.tagIdeas, fromRecordings: [ID.recordingA])
        #expect(detector.hasCollected)
    }

    // MARK: Seeds

    @Test func theLibrarySeedHasThreeTags() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let tags = try h.context.fetch(FetchDescriptor<Folder>()).sorted(by: Folder.displayOrder)
        #expect(tags.map(\.name) == Seeds.expectedTagNames(.library))
        #expect(Set(tags.map(\.id)) == [ID.tagWork, ID.tagPersonal, ID.tagIdeas])
        #expect(try h.store.folder(ID.tagWork).name == "💼 Work" && (try h.store.folder(ID.tagIdeas).name == "💡 Ideas"))
        // Work and Ideas carry their own emoji; Personal draws its keyword default.
        #expect(try h.store.folder(ID.tagPersonal).emoji == nil && (try h.store.folder(ID.tagPersonal).displayEmoji) == "🙂")
        let a = try h.recording(ID.recordingA), b = try h.recording(ID.recordingB), c = try h.recording(ID.recordingC)
        #expect(a.tagIDs == [ID.tagWork] && a.folder?.id == ID.tagWork)
        #expect(b.tagIDs == sorted([ID.tagWork, ID.tagIdeas]) && b.folder?.id == ID.tagWork)
        #expect(b.tags.map(\.title) == ["Ideas", "Work"])
        #expect(c.tagIDs == nil && c.folder == nil && c.tags.isEmpty)
        #expect(LibraryQuery.tagCounts([a, b, c]) == [ID.tagWork: 2, ID.tagIdeas: 1])
    }

    @Test(arguments: SeedName.allCases)
    func everySeedHasItsDocumentedTags(_ seed: SeedName) throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(seed)
        let names = try h.context.fetch(FetchDescriptor<Folder>()).sorted(by: Folder.displayOrder).map(\.name)
        #expect(names == Seeds.expectedTagNames(seed))
    }
}
