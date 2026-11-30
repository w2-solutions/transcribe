import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Tags in the Library query: the selected tags (all of them must be on a recording), combined with the chip filter
/// and the search; the search matching tag names; grouping by tag; per-tag counts. On the `library` seed: A (newest,
/// Work), B (favourite, Work and Ideas), C (untagged), and Personal on no recording.
@Suite("Tags: library query")
@MainActor
struct TagQueryTests {
    typealias ID = Seeds.ID

    func librarySeed() throws -> (ModelContainer, [Recording], [Folder], AppPaths) {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("tagquery-\(UUID().uuidString)", isDirectory: true))
        try Seeds.apply(.library, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        let all = try container.mainContext.fetch(FetchDescriptor<Recording>())
        let tags = try container.mainContext.fetch(FetchDescriptor<Folder>())
        return (container, all, tags, paths)
    }

    @Test func selectedTagsMustAllBeOnTheRecording() throws {
        let (container, all, _, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        func ids(_ q: LibraryQuery) -> [UUID] { q.apply(to: all).map(\.id) }
        #expect(ids(LibraryQuery(selectedTagIDs: [])) == [ID.recordingA, ID.recordingB, ID.recordingC])
        #expect(ids(LibraryQuery(selectedTagIDs: [ID.tagWork])) == [ID.recordingA, ID.recordingB])
        #expect(ids(LibraryQuery(selectedTagIDs: [ID.tagWork, ID.tagIdeas])) == [ID.recordingB])
        #expect(ids(LibraryQuery(selectedTagIDs: [ID.tagWork, ID.tagPersonal])).isEmpty)
        #expect(ids(LibraryQuery(selectedTagIDs: [UUID()])).isEmpty)
        // Tags combine with the chip filter and the search.
        #expect(ids(LibraryQuery(filter: .favourites, selectedTagIDs: [ID.tagWork])) == [ID.recordingB])
        #expect(ids(LibraryQuery(filter: .unnamed, selectedTagIDs: [ID.tagWork])).isEmpty)
        #expect(ids(LibraryQuery(searchText: "karan", selectedTagIDs: [ID.tagIdeas])) == [ID.recordingB])
        #expect(ids(LibraryQuery(filter: .folder(ID.tagWork), selectedTagIDs: [ID.tagIdeas])) == [ID.recordingB])
        #expect(LibraryQuery(selectedTagIDs: [ID.tagWork]).isNarrowing && !LibraryQuery().isNarrowing)
    }

    /// The Library's single tag chip and the Mac sidebar's tag rows: one tag, on top of the search.
    @Test func theTagFilterShowsOneTagsRecordings() throws {
        // The container is held: its models die with it.
        let (container, all, _, paths) = try librarySeed()
        defer { withExtendedLifetime(container) { try? FileManager.default.removeItem(at: paths.root) } }
        #expect(Set(LibraryQuery(filter: .tag(ID.tagWork)).apply(to: all).map(\.id)) == [ID.recordingA, ID.recordingB])
        #expect(LibraryQuery(filter: .tag(ID.tagIdeas)).apply(to: all).map(\.id) == [ID.recordingB])
        #expect(LibraryQuery(filter: .tag(ID.tagPersonal)).apply(to: all).isEmpty)
        #expect(LibraryQuery(filter: .tag(ID.tagWork)).isNarrowing)
    }

    @Test func aTagFromTheLegacyFolderFilters() throws {
        let (container, all, tags, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let c = try #require(all.first { $0.id == ID.recordingC })
        c.folder = tags.first { $0.id == ID.tagPersonal }   // never written: its folder is its tag
        try container.mainContext.save()
        #expect(LibraryQuery(selectedTagIDs: [ID.tagPersonal]).apply(to: all).map(\.id) == [ID.recordingC])
        #expect(LibraryQuery(searchText: "person").apply(to: all, tags: tags).map(\.id) == [ID.recordingC])
    }

    @Test(arguments: [
        ("idea", [ID.recordingB]),
        ("  IDEAS ", [ID.recordingB]),
        ("deas", [ID.recordingB]),
        ("personal", []),   // a tag on no recording finds nothing
        ("zebra", []),
    ])
    func searchMatchesTagNames(_ term: String, _ expected: [UUID]) throws {
        let (container, all, tags, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        let query = LibraryQuery(searchText: term)
        // With the tags passed in, fetched from the context, or resolved per recording: the same answer.
        #expect(query.apply(to: all, tags: tags).map(\.id) == expected)
        #expect(query.apply(to: all).map(\.id) == expected)
        #expect(all.filter { query.matches($0) }.count == expected.count)
    }

    @Test func aRenamedTagIsFoundByItsNewName() throws {
        let (container, all, tags, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = LibraryStore(context: container.mainContext, paths: paths, deviceIdentity: FixedDeviceIdentity("x"),
                                 clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
        try store.renameTag(id: ID.tagIdeas, name: "Brainstorms")
        #expect(LibraryQuery(searchText: "brainstorm").apply(to: all, tags: tags).map(\.id) == [ID.recordingB])
        #expect(LibraryQuery(searchText: "idea").apply(to: all, tags: tags).isEmpty)
    }

    @Test func groupedByTag() throws {
        let (container, all, tags, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        let newestFirst = LibraryQuery().apply(to: all)
        let sections = LibraryQuery.groupedByTag(newestFirst, tags: tags)
        // Tags by name, Personal (no recordings) left out, Untagged last; B in both of its tags; incoming order kept.
        #expect(sections.map { $0.tag?.name } == ["Ideas", "Work", nil])
        #expect(sections.map(\.id) == [ID.tagIdeas, ID.tagWork, nil])
        #expect(sections[0].recordings.map(\.id) == [ID.recordingB])
        #expect(sections[1].recordings.map(\.id) == [ID.recordingA, ID.recordingB])
        #expect(sections[2].recordings.map(\.id) == [ID.recordingC])
        let oldestFirst = Array(newestFirst.reversed())
        #expect(LibraryQuery.groupedByTag(oldestFirst, tags: tags)[1].recordings.map(\.id) == [ID.recordingB, ID.recordingA])
        // No empty Untagged section; nothing at all for no recordings.
        let tagged = newestFirst.filter { $0.id != ID.recordingC }
        #expect(LibraryQuery.groupedByTag(tagged, tags: tags).map { $0.tag?.name } == ["Ideas", "Work"])
        #expect(LibraryQuery.groupedByTag([], tags: tags).isEmpty)
        // A recording whose only tag is not among the tags given (not arrived) is untagged.
        #expect(LibraryQuery.groupedByTag(newestFirst, tags: tags.filter { $0.id != ID.tagWork })
            .map { $0.recordings.map(\.id) } == [[ID.recordingB], [ID.recordingA, ID.recordingC]])
    }

    @Test func groupedByTagOrdersNamesLikeFinder() throws {
        let (container, all, _, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let names = ["Tag 10", "tag 2", "Zed", "apple"]
        let tags = names.enumerated().map { Folder(name: $1, createdAt: Seeds.Dates.c.addingTimeInterval(Double($0))) }
        for t in tags { container.mainContext.insert(t) }
        let c = try #require(all.first { $0.id == ID.recordingC })
        c.tagIDs = tags.map(\.id)
        #expect(LibraryQuery.groupedByTag([c], tags: tags).map { $0.tag?.name } == ["apple", "tag 2", "Tag 10", "Zed"])
    }

    @Test func tagCountsCountEveryTagOfEveryRecording() throws {
        let (container, all, _, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        #expect(LibraryQuery.tagCounts(all) == [ID.tagWork: 2, ID.tagIdeas: 1])
        #expect(LibraryQuery.tagCounts(all.filter(\.isFavourite)) == [ID.tagWork: 1, ID.tagIdeas: 1])
        #expect(LibraryQuery.tagCounts([]).isEmpty)
    }
}
