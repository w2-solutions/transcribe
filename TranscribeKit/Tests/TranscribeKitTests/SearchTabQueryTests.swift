import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Search's query (`SearchTabQuery`): spaces and Whose beside the Library search's filters, the chips, and shared
/// copies in the results (decision 4). Pure: "now" is Tue 1 Dec 2026 10:00 in Sydney, en_AU.
@Suite("Search: tab query")
struct SearchTabQueryTests {
    static let sydney = TimeZone(identifier: "Australia/Sydney")!
    static let env = SearchEnvironment(now: date(2026, 12, 1, 10, 0), timeZone: sydney, locale: Locale(identifier: "en_AU"))

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = sydney
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    static let work = SpaceItem(id: UUID(), name: "Work", order: 0)
    static let personal = SpaceItem(id: UUID(), name: "Personal", order: 1)
    static let karan = SearchPerson(id: UUID(), name: "Karan", slot: 0, recordingCount: 2)
    static let clients = SearchTag(id: UUID(), emoji: "💼", title: "Clients", recordingCount: 1)

    static func shared(_ key: String, title: String?, at date: Date, transcript: String = "",
                       names: [String] = [], sender: String = "Sam") -> SearchSharedCopy {
        let item = SharedItem(key: key, ownerKey: "owner", zoneName: "Share-1", recordingID: UUID(), level: .transcript,
                              title: title, createdAt: date, duration: 60, preview: "", newerFormat: false,
                              isUnseen: false)
        return SearchSharedCopy(item: item, senderName: sender, transcriptText: transcript, speakerNames: names)
    }

    static var copies: [SearchSharedCopy] {
        [
            shared("a", title: "Quote for the deck", at: date(2026, 12, 1, 9, 5),
                   transcript: "We price the hardwood option.\nComposite wins for the stairs.", names: ["Sam", "Dana"]),
            shared("b", title: nil, at: date(2026, 11, 30, 23, 30), transcript: "Late call about the José invoice."),
            shared("c", title: "Budget", at: date(2026, 11, 20, 14, 0), sender: "Priya"),
        ]
    }

    func keys(_ q: SearchTabQuery) -> [String] {
        q.sharedResults(Self.copies, environment: Self.env).map(\.item.key)
    }

    // MARK: Opening and toggling

    @Test func searchOpensWithTheSwitchersSpace() {
        #expect(SearchTabQuery.opening(selectedSpace: nil) == SearchTabQuery())
        let q = SearchTabQuery.opening(selectedSpace: Self.work.id)
        #expect(q.spaceIDs == [Self.work.id])
        #expect(q.whose == .all)
        #expect(q.hasFilterChips && q.isNarrowing)
        #expect(!SearchTabQuery().isNarrowing)
    }

    @Test func spacesToggleAndCombine() {
        var q = SearchTabQuery()
        q.toggle(.space(Self.work.id))
        q.toggle(.space(Self.personal.id))
        #expect(q.spaceIDs == [Self.work.id, Self.personal.id])
        q.toggle(.space(Self.work.id))
        #expect(q.spaceIDs == [Self.personal.id])
        #expect(q.contains(.space(Self.personal.id)) && !q.contains(.space(Self.work.id)))
    }

    @Test func whoseIsAChoiceOfOne() {
        var q = SearchTabQuery()
        #expect(q.contains(.whose(.all)))
        q.toggle(.whose(.mine))
        #expect(q.whose == .mine)
        q.toggle(.whose(.sharedWithMe))
        #expect(q.whose == .sharedWithMe)
        q.toggle(.whose(.sharedWithMe))
        #expect(q.whose == .all)
        q.toggle(.whose(.mine))
        q.toggle(.whose(.all))
        #expect(q.whose == .all)
        q.toggle(.whose(.all))
        #expect(q.whose == .all)
        q.add(.whose(.mine))
        q.remove(.whose(.sharedWithMe))
        #expect(q.whose == .mine)
    }

    @Test func libraryFiltersPassThrough() {
        var q = SearchTabQuery()
        q.toggle(.library(.person(Self.karan.id)))
        q.toggle(.library(.date(.yesterday)))
        q.toggle(.library(.timeOfDay(.morning)))
        #expect(q.library.personIDs == [Self.karan.id])
        #expect(q.library.dateRange == .yesterday)
        #expect(q.library.timeOfDay == .morning)
        q.add(.library(.date(.today)))
        #expect(q.library.dateRange == .today)
        q.searchText = "budget"
        #expect(q.library.searchText == "budget")
    }

    // MARK: Chips

    @Test func chipsFollowTheBoardsOrder() {
        var q = SearchTabQuery(whose: .mine)
        q.add(.space(Self.personal.id))
        q.add(.space(Self.work.id))
        q.add(.library(.timeOfDay(.evening)))
        q.add(.library(.tag(Self.clients.id)))
        q.add(.library(.person(Self.karan.id)))
        q.add(.library(.date(.yesterday)))
        let chips = q.chips(spaces: [Self.work, Self.personal], people: [Self.karan], tags: [Self.clients],
                            environment: Self.env)
        #expect(chips.map(\.label) == ["Work", "Personal", "Karan", "💼 Clients", "Yesterday", "Evening", "Mine"])
        #expect(chips.map(\.kind) == [.space, .space, .person, .tag, .when, .when, .whose])
        #expect(chips[0].accessibilityLabel == "Space, Work")
        #expect(chips[6].accessibilityLabel == "Whose, Mine")
        #expect(chips[3].removeAccessibilityLabel == "Remove Clients")
        #expect(chips[0].removeAccessibilityLabel == "Remove Work")
        #expect(chips[2].slot == 0)
    }

    @Test func aGoneSpaceStillHasARemovableChip() {
        let gone = UUID()
        var q = SearchTabQuery(spaceIDs: [gone])
        let chips = q.chips(spaces: [Self.work], people: [], tags: [])
        #expect(chips.map(\.label) == ["Unknown space"])
        #expect(q.removeLastChip(spaces: [Self.work], people: [], tags: []) == .space(gone))
        #expect(q.spaceIDs.isEmpty)
        #expect(q.removeLastChip(spaces: [], people: [], tags: []) == nil)
    }

    @Test func deleteInAnEmptyFieldTakesWhoseFirstThenTheRest() {
        var q = SearchTabQuery(spaceIDs: [Self.work.id], whose: .sharedWithMe)
        q.add(.library(.date(.today)))
        #expect(q.removeLastChip(spaces: [Self.work], people: [], tags: []) == .whose(.sharedWithMe))
        #expect(q.removeLastChip(spaces: [Self.work], people: [], tags: []) == .library(.date(.today)))
        #expect(q.removeLastChip(spaces: [Self.work], people: [], tags: []) == .space(Self.work.id))
        #expect(!q.hasFilterChips)
    }

    @Test func clearAllAndPruned() {
        var q = SearchTabQuery(spaceIDs: [Self.work.id, Self.personal.id], whose: .mine)
        q.add(.library(.person(Self.karan.id)))
        q.add(.library(.tag(Self.clients.id)))
        q.searchText = "deck"
        let pruned = q.pruned(spaceIDs: [Self.work.id], personIDs: [], tagIDs: [Self.clients.id])
        #expect(pruned.spaceIDs == [Self.work.id])
        #expect(pruned.library.personIDs.isEmpty)
        #expect(pruned.library.selectedTagIDs == [Self.clients.id])
        #expect(pruned.whose == .mine)
        q.clearAll()
        #expect(q == SearchTabQuery())
    }

    // MARK: Shared copies

    @Test func sharedCopiesAreInTheResultsUnlessMine() {
        #expect(keys(SearchTabQuery()) == ["a", "b", "c"])
        #expect(keys(SearchTabQuery(whose: .sharedWithMe)) == ["a", "b", "c"])
        #expect(keys(SearchTabQuery(whose: .mine)).isEmpty)
        #expect(SearchTabQuery(whose: .mine).admitsOwn && !SearchTabQuery(whose: .mine).admitsShared)
        #expect(!SearchTabQuery(whose: .sharedWithMe).admitsOwn)
    }

    @Test func aSpaceFilterLeavesSharedCopiesOut() {
        let q = SearchTabQuery(spaceIDs: [Self.work.id])
        #expect(!q.admitsShared)
        #expect(keys(q).isEmpty)
        // Whose → Shared with me with a space chip: nothing (a copy is never in a space).
        #expect(keys(SearchTabQuery(spaceIDs: [Self.work.id], whose: .sharedWithMe)).isEmpty)
    }

    @Test func aPersonOrTagFilterLeavesSharedCopiesOut() {
        var person = SearchTabQuery()
        person.add(.library(.person(Self.karan.id)))
        #expect(keys(person).isEmpty)
        var tag = SearchTabQuery()
        tag.add(.library(.tag(Self.clients.id)))
        #expect(keys(tag).isEmpty)
        // The old Library's tag chip, too.
        #expect(keys(SearchTabQuery(library: LibraryQuery(filter: .tag(Self.clients.id)))).isEmpty)
    }

    @Test func theKeywordSearchesTitleTranscriptSpeakerNamesAndSender() {
        func found(_ text: String) -> [String] {
            var q = SearchTabQuery()
            q.searchText = text
            return keys(q)
        }
        #expect(found("deck") == ["a"])
        #expect(found("COMPOSITE") == ["a"])
        #expect(found("dana") == ["a"])
        #expect(found("jose") == ["b"])
        #expect(found("priya") == ["c"])
        #expect(found("sam") == ["a", "b"])
        #expect(found("  budget  ") == ["c"])
        #expect(found("nothing like this").isEmpty)
    }

    @Test func theWhenFilterReadsWhenTheCopyWasRecorded() {
        func found(_ filters: [SearchFilter]) -> [String] {
            var q = SearchTabQuery()
            for f in filters { q.add(.library(f)) }
            return keys(q)
        }
        #expect(found([.date(.today)]) == ["a"])
        #expect(found([.date(.yesterday)]) == ["b"])
        #expect(found([.date(.last7Days)]) == ["a", "b"])
        #expect(found([.timeOfDay(.afternoon)]) == ["c"])
        #expect(found([.timeOfDay(.morning)]) == ["a"])
        // Yesterday's night runs to 5:00 today.
        #expect(found([.date(.yesterday), .timeOfDay(.night)]) == ["b"])
        #expect(found([.date(.month(year: 2026, month: 11))]) == ["b", "c"])
    }

    @Test func aSharedExcerptIsCutFromOneTurn() throws {
        let a = Self.copies[0]
        let e = try #require(a.excerpt(keyword: "composite"))
        #expect(e.parts.match == "Composite")
        #expect(a.excerpt(keyword: "deck") == nil)       // the title, not the transcript
        #expect(a.excerpt(keyword: "option. Composite") == nil)  // across two turns
        #expect(Self.copies[2].excerpt(keyword: "budget") == nil)
    }

    @Test func itemsMergeNewestFirstAndFollowWhose() {
        let own = [
            TimelineRecording(id: UUID(), createdAt: Self.date(2026, 12, 1, 9, 30), title: "Standup", duration: 600,
                              preview: ""),
            TimelineRecording(id: UUID(), createdAt: Self.date(2026, 11, 25, 12, 0), title: "Review", duration: 600,
                              preview: ""),
        ]
        let shared = Self.copies
        let all = SearchTabQuery().items(own: own, shared: shared)
        #expect(all.map(\.title) == ["Standup", "Quote for the deck", "", "Review", "Budget"])
        #expect(all.map(\.isShared) == [false, true, true, false, true])
        if case .shared(_, let sender) = all[1] { #expect(sender == "Sam") } else { Issue.record("not shared") }
        #expect(SearchTabQuery(whose: .mine).items(own: own, shared: shared).count == 2)
        #expect(SearchTabQuery(whose: .sharedWithMe).items(own: own, shared: shared).count == 3)
        #expect(SearchTabQuery(spaceIDs: [Self.work.id]).items(own: own, shared: shared).count == 2)
    }

    @Test func noResultsNamesWhatWasSearched() {
        let work = SearchTabChip(filter: .space(Self.work.id), label: "Work", accessibilityLabel: "Space, Work")
        let shared = SearchTabChip(filter: .whose(.sharedWithMe), label: "Shared with me",
                                   accessibilityLabel: "Whose, Shared with me")
        #expect(SearchTabCopy.noResults(keyword: " budget ", chips: [work]) == "Nothing found for “budget” · Work.")
        #expect(SearchTabCopy.noResults(keyword: "", chips: [shared]) == "Nothing shared with you yet")
        #expect(SearchTabCopy.noResults(keyword: "x", chips: [shared]) == "Nothing found for “x” · Shared with me.")
        #expect(SearchTabCopy.noResults(keyword: "", chips: []) == "Nothing found.")
    }
}
