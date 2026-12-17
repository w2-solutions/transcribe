import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Search's space filter and the store helpers on a real store: the `library` seed (A Wed 18 Nov 14:29, Liam and Karan;
/// B Wed 18 Nov 14:24, Liam and Karan; C Tue 17 Nov 09:02, Liam and an unnamed voice, the only one saying "supplier")
/// plus two spaces: "Supplier room" (A, by hand) and "Home" (B, filed); C in no space.
@Suite("Search: spaces on the store")
@MainActor
struct SearchSpacesTests {
    typealias ID = Seeds.ID

    static let supplierRoom = UUID(uuidString: "5A000000-0000-4000-8000-000000000001")!
    static let home = UUID(uuidString: "5A000000-0000-4000-8000-000000000002")!

    /// Tue 1 Dec 2026 12:00 in the device's time zone (the seed's dates are in it too).
    static var env: SearchEnvironment {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
        return SearchEnvironment(now: now, timeZone: .current, locale: Locale(identifier: "en_AU"))
    }

    @MainActor struct Library {
        let container: ModelContainer
        let recordings: [Recording]
        let profiles: [VoiceProfile]
        let folders: [Folder]
        let paths: AppPaths

        /// Tags of kind tag only, as Search passes them.
        var tags: [Folder] { folders.filter { !$0.isSpace } }
        var spaceNames: [UUID: String] {
            Dictionary(folders.filter(\.isSpace).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        }

        func ids(_ q: SearchTabQuery, names: Bool = true) -> [UUID] {
            q.ownResults(recordings, tags: tags, profiles: profiles, spaceNames: names ? spaceNames : [:],
                         environment: SearchSpacesTests.env).map(\.id)
        }
    }

    func seed() throws -> Library {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("searchspaces-\(UUID().uuidString)", isDirectory: true))
        try Seeds.apply(.library, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        let c = container.mainContext
        let room = Folder(id: Self.supplierRoom, name: "Supplier room", createdAt: Seeds.Dates.c)
        room.kind = .space
        room.spaceOrder = 0
        let home = Folder(id: Self.home, name: "Home", createdAt: Seeds.Dates.c)
        home.kind = .space
        home.spaceOrder = 1
        c.insert(room)
        c.insert(home)
        let recordings = try c.fetch(FetchDescriptor<Recording>())
        for r in recordings {
            switch r.id {
            case ID.recordingA: r.setSpace(Self.supplierRoom, byHand: true)
            case ID.recordingB: r.setSpace(Self.home, byHand: false)
            default: break
            }
        }
        try c.save()
        return Library(container: container, recordings: recordings,
                       profiles: try c.fetch(FetchDescriptor<VoiceProfile>()), folders: try c.fetch(FetchDescriptor<Folder>()),
                       paths: paths)
    }

    @Test func aSpaceChipKeepsThatSpacesRecordings() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        #expect(lib.ids(SearchTabQuery()) == [ID.recordingA, ID.recordingB, ID.recordingC])
        #expect(lib.ids(SearchTabQuery(spaceIDs: [Self.supplierRoom])) == [ID.recordingA])
        #expect(lib.ids(SearchTabQuery(spaceIDs: [Self.home])) == [ID.recordingB])
        #expect(lib.ids(SearchTabQuery(spaceIDs: [Self.supplierRoom, Self.home])) == [ID.recordingA, ID.recordingB])
        #expect(lib.ids(SearchTabQuery(spaceIDs: [UUID()])).isEmpty)
        #expect(lib.ids(SearchTabQuery.opening(selectedSpace: Self.home)) == [ID.recordingB])
    }

    @Test func spacesCombineWithTheOtherFilters() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        var ideas = SearchTabQuery(spaceIDs: [Self.supplierRoom, Self.home])
        ideas.add(.library(.tag(ID.tagIdeas)))
        #expect(lib.ids(ideas) == [ID.recordingB])
        var karan = SearchTabQuery(spaceIDs: [Self.home])
        karan.add(.library(.person(ID.karan)))
        #expect(lib.ids(karan) == [ID.recordingB])
        var day = SearchTabQuery(spaceIDs: [Self.supplierRoom])
        day.add(.library(.date(.day(CalendarDay(year: 2026, month: 11, day: 17)))))
        #expect(lib.ids(day).isEmpty)
    }

    @Test func whoseSharedWithMeHasNoOwnRecordings() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        #expect(lib.ids(SearchTabQuery(whose: .sharedWithMe)).isEmpty)
        #expect(lib.ids(SearchTabQuery(whose: .mine)) == [ID.recordingA, ID.recordingB, ID.recordingC])
    }

    @Test func theKeywordFindsASpaceByName() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        var q = SearchTabQuery()
        q.searchText = "supplier"
        // C says it; A is in "Supplier room".
        #expect(lib.ids(q, names: false) == [ID.recordingC])
        #expect(lib.ids(q) == [ID.recordingA, ID.recordingC])
        q.add(.space(Self.supplierRoom))
        #expect(lib.ids(q) == [ID.recordingA])
        q.spaceIDs = [Self.home]
        #expect(lib.ids(q).isEmpty)
        // A recording found both ways is listed once.
        var liam = SearchTabQuery()
        liam.searchText = "liam"
        #expect(lib.ids(liam) == [ID.recordingA, ID.recordingB, ID.recordingC])
        // A space's name never makes it a tag: the tag filter still needs the tag.
        var tagged = SearchTabQuery()
        tagged.searchText = "home"
        tagged.add(.library(.tag(ID.tagIdeas)))
        #expect(lib.ids(tagged) == [ID.recordingB])
    }

    @Test func peopleAreReadFromNamedSpeakers() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let people = SearchTabModel.people(lib.profiles, environment: Self.env)
        let liam = try #require(people.first { $0.person.id == ID.liam })
        let karan = try #require(people.first { $0.person.id == ID.karan })
        #expect(liam.person.recordingCount == 3 && liam.recentCount == 3 && liam.person.isMe)
        #expect(karan.person.recordingCount == 2 && karan.recentCount == 2)
        #expect(karan.lastRecordedAt == Seeds.Dates.a)
        #expect(SearchTabModel.orderedPeople(people).map(\.person.name) == ["Karan", "Liam"])
        // Two months on, nothing is recent; the user is still last.
        let later = SearchEnvironment(now: Calendar.current.date(from: DateComponents(year: 2027, month: 2, day: 1))!,
                                      timeZone: .current, locale: Locale(identifier: "en_AU"))
        let old = SearchTabModel.people(lib.profiles, environment: later)
        #expect(old.allSatisfy { $0.recentCount == 0 })
        #expect(SearchTabModel.orderedPeople(old).map(\.person.name) == ["Karan", "Liam"])
    }

    @Test func tagsLeaveSpacesOut() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let tags = SearchTabModel.tags(lib.folders, recordings: lib.recordings)
        #expect(Set(tags.map(\.id)) == [ID.tagWork, ID.tagPersonal, ID.tagIdeas])
        #expect(tags.first { $0.id == ID.tagWork }?.recordingCount == 2)
        let spaces = Spaces.items(lib.folders)
        #expect(spaces.map(\.name) == ["Supplier room", "Home"])
    }
}
