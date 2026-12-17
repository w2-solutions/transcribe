import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The iPhone Search tab's screen logic (`SearchTabScreen`, tranche 2.3): reopening with the switcher's space, when
/// results show instead of the pills, the space counts, and the results under the home's relative date sections with
/// their indices, sources
/// and excerpts. The store part runs on the `library` seed (A Wed 18 Nov 14:29, B Wed 18 Nov 14:24, C Tue 17 Nov 09:02,
/// the only one saying "supplier") with one space, "Supplier room", holding A.
@Suite("Search tab: screen")
@MainActor
struct SearchTabScreenTests {
    typealias ID = Seeds.ID

    static let work = UUID(uuidString: "5B000000-0000-4000-8000-000000000001")!
    static let personal = UUID(uuidString: "5B000000-0000-4000-8000-000000000002")!

    // MARK: Reopening

    @Test func theFirstOpeningTakesTheSwitchersSpace() {
        #expect(SearchTabScreen.reopen(lastOpened: nil, selectedSpace: Self.work) == SearchTabOpening(spaceID: Self.work))
        #expect(SearchTabScreen.reopen(lastOpened: nil, selectedSpace: nil) == SearchTabOpening(spaceID: nil))
        #expect(SearchTabOpening(spaceID: Self.work).query == SearchTabQuery(spaceIDs: [Self.work]))
        #expect(SearchTabOpening(spaceID: nil).query == SearchTabQuery())
    }

    @Test func comingBackWithTheSameSpaceKeepsTheSearch() {
        #expect(SearchTabScreen.reopen(lastOpened: SearchTabOpening(spaceID: Self.work), selectedSpace: Self.work) == nil)
        #expect(SearchTabScreen.reopen(lastOpened: SearchTabOpening(spaceID: nil), selectedSpace: nil) == nil)
    }

    @Test func anotherSpaceInTheSwitcherStartsOver() {
        #expect(SearchTabScreen.reopen(lastOpened: SearchTabOpening(spaceID: Self.work), selectedSpace: Self.personal)
                == SearchTabOpening(spaceID: Self.personal))
        #expect(SearchTabScreen.reopen(lastOpened: SearchTabOpening(spaceID: Self.work), selectedSpace: nil)
                == SearchTabOpening(spaceID: nil))
        #expect(SearchTabScreen.reopen(lastOpened: SearchTabOpening(spaceID: nil), selectedSpace: Self.work)
                == SearchTabOpening(spaceID: Self.work))
    }

    // MARK: Results or pills

    @Test func nothingChosenShowsThePills() {
        #expect(!SearchTabScreen.showsResults(SearchTabQuery(), keyword: "", opening: nil))
        #expect(!SearchTabScreen.showsResults(SearchTabQuery(), keyword: "  ", opening: SearchTabOpening(spaceID: nil)))
    }

    @Test func wordsShowResults() {
        #expect(SearchTabScreen.showsResults(SearchTabQuery(), keyword: "budget", opening: nil))
        let opened = SearchTabOpening(spaceID: Self.work)
        #expect(SearchTabScreen.showsResults(opened.query, keyword: "budget", opening: opened))
    }

    @Test func theOpeningSpaceAloneKeepsThePills() {
        let opened = SearchTabOpening(spaceID: Self.work)
        #expect(!SearchTabScreen.showsResults(opened.query, keyword: "", opening: opened))
        // Removing it leaves nothing chosen: still the pills.
        #expect(!SearchTabScreen.showsResults(SearchTabQuery(), keyword: "", opening: opened))
    }

    @Test func aChipBeyondTheOpeningShowsResults() {
        let opened = SearchTabOpening(spaceID: Self.work)
        var q = opened.query
        q.toggle(.whose(.mine))
        #expect(SearchTabScreen.showsResults(q, keyword: "", opening: opened))

        var other = SearchTabQuery()
        other.toggle(.space(Self.personal))
        #expect(SearchTabScreen.showsResults(other, keyword: "", opening: opened))

        var both = opened.query
        both.toggle(.space(Self.personal))
        #expect(SearchTabScreen.showsResults(both, keyword: "", opening: opened))

        var date = SearchTabQuery()
        date.toggle(.library(.date(.today)))
        #expect(SearchTabScreen.showsResults(date, keyword: "", opening: SearchTabOpening(spaceID: nil)))
    }

    @Test func spaceCountsCountEachSpace() {
        let counts = SearchTabScreen.spaceCounts([Self.work, nil, Self.work, Self.personal, nil])
        #expect(counts == [Self.work: 2, Self.personal: 1])
        #expect(SearchTabScreen.spaceCounts([]).isEmpty)
    }

    // MARK: Results on the store

    /// Tue 1 Dec 2026 12:00 in the device's time zone (the seed's dates are in it too).
    static var env: SearchEnvironment {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
        return SearchEnvironment(now: now, timeZone: .current, locale: Locale(identifier: "en_AU"))
    }

    struct Library {
        let container: ModelContainer
        let recordings: [Recording]
        let profiles: [VoiceProfile]
        let folders: [Folder]
        let paths: AppPaths
    }

    func seed() throws -> Library {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("searchtabscreen-\(UUID().uuidString)", isDirectory: true))
        try Seeds.apply(.library, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        let c = container.mainContext
        let room = Folder(id: Self.work, name: "Supplier room", createdAt: Seeds.Dates.c)
        room.kind = .space
        room.spaceOrder = 0
        c.insert(room)
        let recordings = try c.fetch(FetchDescriptor<Recording>())
        for r in recordings where r.id == ID.recordingA { r.setSpace(Self.work, byHand: true) }
        try c.save()
        return Library(container: container, recordings: recordings,
                       profiles: try c.fetch(FetchDescriptor<VoiceProfile>()),
                       folders: try c.fetch(FetchDescriptor<Folder>()), paths: paths)
    }

    /// Sam's copy, recorded Mon 30 Nov 10:00, whose transcript says "supplier" once.
    static func samsCopy() -> SearchSharedCopy {
        let recorded = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 10))!
        let item = SharedItem(key: "sam|zone|copy", ownerKey: "sam", zoneName: "zone", recordingID: UUID(),
                              level: .transcript, title: "Quote for the deck", createdAt: recorded, duration: 1092,
                              preview: "Sam prices the hardwood option.", newerFormat: false, isUnseen: true)
        return SearchSharedCopy(item: item, senderName: "Sam",
                                transcriptText: "Hardwood or composite.\nThe supplier can do both by Friday.",
                                speakerNames: ["Sam"])
    }

    func results(_ lib: Library, _ q: SearchTabQuery, keyword: String,
                 shared: [SearchSharedCopy] = [SearchTabScreenTests.samsCopy()]) -> SearchTabResults {
        SearchTabScreen.results(query: q, keyword: keyword, recordings: lib.recordings, folders: lib.folders,
                                profiles: lib.profiles, shared: shared, environment: Self.env,
                                locale: Locale(identifier: "en_AU"))
    }

    @Test func resultsAreTimelineSectionsWithIndicesAcrossThem() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        var mine = SearchTabQuery()
        mine.toggle(.whose(.mine))
        let all = results(lib, mine, keyword: "")
        #expect(all.count == 3)
        // Seen from Tue 1 Dec: A, B (Wed 18 Nov) and C (Tue 17 Nov) are all under "November".
        #expect(all.sections.map(\.heading) == ["November"])
        #expect(all.sections.flatMap(\.results).map(\.index) == [0, 1, 2])
        // With Sam's copy (Mon 30 Nov) under "Yesterday", the indices run on across the sections.
        let everything = results(lib, SearchTabQuery(), keyword: "")
        #expect(everything.sections.map(\.heading) == ["Yesterday", "November"])
        #expect(everything.sections.flatMap(\.results).map(\.index) == [0, 1, 2, 3])
        #expect(all.sections.flatMap(\.results).compactMap { $0.recording?.id }
                == [ID.recordingA, ID.recordingB, ID.recordingC])
        // The gutter names A's space.
        #expect(all.sections[0].results[0].row.spaceName == "Supplier room")
        #expect(all.sections[0].results[1].row.spaceName == nil)
    }

    @Test func aKeywordFindsOwnRecordingsAndSharedCopies() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let found = results(lib, SearchTabQuery(), keyword: "supplier")
        let flat = found.sections.flatMap(\.results)
        // Newest first: Sam's copy (30 Nov), then C (17 Nov) and A, whose space is named "Supplier room".
        #expect(flat.first?.shared?.item.key == "sam|zone|copy")
        #expect(flat.first?.row.sender?.name == "Sam")
        #expect(flat.contains { $0.recording?.id == ID.recordingC })
        #expect(flat.map(\.index) == Array(0..<flat.count))
        // The copy's excerpt is from its transcript, within one turn.
        let excerpt = flat.first?.excerpt(keyword: "supplier", hideFillers: false)
        #expect(excerpt.map { String($0.text[$0.matchRange]) }?.lowercased() == "supplier")
    }

    @Test func aSpaceChipLeavesSharedCopiesOut() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let found = results(lib, SearchTabQuery(spaceIDs: [Self.work]), keyword: "")
        let flat = found.sections.flatMap(\.results)
        #expect(flat.map { $0.recording?.id } == [ID.recordingA])
        #expect(flat.allSatisfy { $0.shared == nil })
    }

    @Test func sharedWithMeShowsOnlyTheCopies() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        var q = SearchTabQuery()
        q.toggle(.whose(.sharedWithMe))
        let flat = results(lib, q, keyword: "").sections.flatMap(\.results)
        #expect(flat.count == 1)
        #expect(flat.first?.row.item.isShared == true)
        #expect(results(lib, q, keyword: "", shared: []).isEmpty)
    }

    @Test func theTitleMatchIsMarked() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let flat = results(lib, SearchTabQuery(), keyword: "quote").sections.flatMap(\.results)
        let copy = try #require(flat.first { $0.shared != nil })
        let range = try #require(copy.titleMatch(keyword: " quote "))
        #expect(copy.row.title[range] == "Quote")
        #expect(copy.titleMatch(keyword: "") == nil)
        // Matched in the title only: no excerpt, the usual preview shows.
        #expect(copy.excerpt(keyword: "quote", hideFillers: false) == nil)
    }

    // MARK: Kept between searches (2026-12-17, `search-tab.md`)

    @Test func longerWordsNarrowShorterOnes() {
        #expect(SearchTabScreen.narrows(from: "sup", to: "supplier"))
        #expect(SearchTabScreen.narrows(from: "sup", to: " Supplier "))
        #expect(SearchTabScreen.narrows(from: "jose", to: "José Ruiz"))
        #expect(SearchTabScreen.narrows(from: "plie", to: "supplier"))
        #expect(!SearchTabScreen.narrows(from: "supplier", to: "sup"))
        #expect(!SearchTabScreen.narrows(from: "ab", to: "ba"))
        #expect(!SearchTabScreen.narrows(from: "", to: "supplier"))
        #expect(!SearchTabScreen.narrows(from: "  ", to: "supplier"))
        #expect(!SearchTabScreen.narrows(from: "sup", to: ""))
    }

    /// Looking only at what the shorter words found gives exactly what a search of the whole library gives.
    @Test func narrowingFromTheLastResultsFindsTheSame() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        for (short, long) in [("s", "su"), ("su", "supplier"), ("supp", "supplier room"), ("e", "the")] {
            #expect(SearchTabScreen.narrows(from: short, to: long))
            let first = results(lib, SearchTabQuery(), keyword: short)
            let candidates = first.sections.flatMap(\.results).compactMap(\.recording)
            let narrowed = SearchTabScreen.results(query: SearchTabQuery(), keyword: long, recordings: candidates,
                                                   folders: lib.folders, profiles: lib.profiles,
                                                   shared: [Self.samsCopy()], environment: Self.env,
                                                   locale: Locale(identifier: "en_AU"))
            let whole = results(lib, SearchTabQuery(), keyword: long)
            #expect(narrowed.sections.flatMap(\.results).map(\.id) == whole.sections.flatMap(\.results).map(\.id),
                    "\(short) → \(long)")
        }
    }

    /// The row cache makes each own row once and gives the rows a search without it gives.
    @Test func theRowCacheGivesTheSameRows() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let cache = SearchTabRowCache()
        var mine = SearchTabQuery()
        mine.toggle(.whose(.mine))
        let plain = results(lib, mine, keyword: "")
        let cached = SearchTabScreen.results(query: mine, keyword: "", recordings: lib.recordings,
                                             folders: lib.folders, profiles: lib.profiles, shared: [],
                                             environment: Self.env, locale: Locale(identifier: "en_AU"), rows: cache)
        #expect(cache.count == 3)
        #expect(cached.sections.flatMap(\.results).map(\.row) == plain.sections.flatMap(\.results).map(\.row))
        // A second search reads the same rows from the cache.
        let again = SearchTabScreen.results(query: SearchTabQuery(spaceIDs: [Self.work]), keyword: "",
                                            recordings: lib.recordings, folders: lib.folders, profiles: lib.profiles,
                                            shared: [], environment: Self.env, locale: Locale(identifier: "en_AU"),
                                            rows: cache)
        #expect(again.sections.flatMap(\.results).compactMap { $0.recording?.id } == [ID.recordingA])
        #expect(cache.count == 3)
        cache.removeAll()
        #expect(cache.count == 0)
    }
}
