import Foundation
import Testing
@testable import TranscribeKit

/// Suggestions while typing in the search field, and the chips they become. Pure: people and tags as the menus list
/// them; "now" is Tue 1 Dec 2026 10:00 in Sydney.
@Suite("Search: suggestions and chips")
struct SearchSuggestionsTests {
    static let env = SearchWhenTests.env
    static let karan = UUID(uuidString: "B0000000-0000-4000-8000-000000000002")!
    static let liam = UUID(uuidString: "B0000000-0000-4000-8000-000000000001")!
    static let jose = UUID(uuidString: "B0000000-0000-4000-8000-000000000003")!
    static let maryKate = UUID(uuidString: "B0000000-0000-4000-8000-000000000004")!
    static let work = UUID(uuidString: "F0000000-0000-4000-8000-000000000001")!
    static let ideas = UUID(uuidString: "F0000000-0000-4000-8000-000000000003")!
    static let roadWorks = UUID(uuidString: "F0000000-0000-4000-8000-000000000004")!

    static let people = SearchMenus.ordered([
        SearchPerson(id: karan, name: "Karan", slot: 1, recordingCount: 3),
        SearchPerson(id: liam, name: "Liam", slot: 0, recordingCount: 5, isMe: true),
        SearchPerson(id: jose, name: "José", slot: 2, recordingCount: 1),
        SearchPerson(id: maryKate, name: "Mary Kate", slot: 7, recordingCount: 0),
    ])
    static let tags = [
        SearchTag(id: ideas, emoji: "💡", title: "Ideas", recordingCount: 1),
        SearchTag(id: roadWorks, emoji: "🚧", title: "Road works", recordingCount: 0),
        SearchTag(id: work, emoji: "💼", title: "Work", recordingCount: 2),
    ]

    func suggest(_ text: String, _ query: LibraryQuery = LibraryQuery(), limit: Int = 6) -> [SearchSuggestion] {
        SearchSuggestions.make(for: text, query: query, people: Self.people, tags: Self.tags, environment: Self.env,
                               limit: limit)
    }

    func titles(_ text: String, _ query: LibraryQuery = LibraryQuery()) -> [String] { suggest(text, query).map(\.title) }

    @Test func peopleAreOrderedByRecordingsThenName() {
        #expect(Self.people.map(\.name) == ["Liam", "Karan", "José", "Mary Kate"])
    }

    @Test func aPersonFromTheStartOfTheirName() throws {
        let s = try #require(suggest("kar").first)
        #expect(s.filters == [.person(Self.karan)])
        #expect(s.kind == .person && s.title == "Karan" && s.slot == 1 && s.count == 3)
        #expect(s.accessibilityLabel == "Person, Karan, 3 recordings")
        #expect(s.remainingText == "")
        #expect(titles("KAR") == ["Karan"])
        #expect(titles("karan") == ["Karan"])
    }

    @Test func diacriticsAndWordStartsMatch() {
        #expect(titles("jose") == ["José"])
        #expect(titles("Jos") == ["José"])
        #expect(titles("kate") == ["Mary Kate"])   // a word inside the name
        #expect(titles("mary k") == ["Mary Kate"])   // two words
        #expect(titles("aran").isEmpty)               // not at a word start
    }

    @Test func oneCharacterSuggestsNoNames() {
        #expect(titles("k").isEmpty)
    }

    @Test func aTagByItsTitleEmojiIgnored() throws {
        let s = try #require(suggest("wor").first)
        #expect(s.filters == [.tag(Self.work)] && s.title == "💼 Work" && s.emoji == "💼" && s.kind == .tag)
        // "Work" starts with "wor"; "Road works" only has a word that does: it comes second.
        #expect(titles("wor") == ["💼 Work", "🚧 Road works"])
        #expect(titles("ide") == ["💡 Ideas"])
    }

    @Test func theTypedWordsAndAJoiningWordBecomeTheChip() throws {
        let text = "budget meeting with kar"
        let s = try #require(suggest(text).first)
        #expect(s.title == "Karan")
        #expect(String(text[s.replacedRange]) == "with kar")
        #expect(s.remainingText == "budget meeting")
        var q = LibraryQuery(searchText: text)
        q.accept(s)
        #expect(q.personIDs == [Self.karan] && q.searchText == "budget meeting")
    }

    @Test func dates() throws {
        #expect(titles("yesterday") == ["Yesterday"])
        #expect(titles("yest") == ["Yesterday"])
        #expect(titles("last week") == ["Last 7 days"])
        #expect(titles("last w") == ["Last 7 days", "Wed 25 Nov"])   // "last week", "last wednesday"
        #expect(titles("nov") == ["November 2026"])
        #expect(titles("18 nov") == ["Wed 18 Nov"])
        #expect(titles("18 n") == ["Wed 18 Nov"])
        #expect(titles("18/11") == ["Wed 18 Nov"])
        #expect(titles("november 2026") == ["November 2026"])
        #expect(titles("tuesday") == ["Tue 1 Dec"])
        #expect(titles("morning") == ["Morning"])
        #expect(titles("mor") == ["Morning"])
        #expect(titles("yesterday mor") == ["Yesterday · Morning"])
        let combined = try #require(suggest("yesterday mor").first)
        #expect(combined.title == "Yesterday · Morning")
        #expect(combined.filters == [.date(.yesterday), .timeOfDay(.morning)])
        #expect(combined.accessibilityLabel == "Date, Yesterday, Time of day, Morning, 5 am to 12 pm")
        // Numbers alone are never a date.
        #expect(titles("18").isEmpty)
        #expect(titles("2026").isEmpty)
    }

    @Test func aDateKeepsTheKeywordBeforeIt() throws {
        let text = "notes on tuesday"
        let s = try #require(suggest(text).first)
        #expect(s.filters == [.date(.day(CalendarDay(year: 2026, month: 12, day: 1)))])
        #expect(String(text[s.replacedRange]) == "on tuesday" && s.remainingText == "notes")
        var q = LibraryQuery(searchText: text, dateRange: .lastMonth)
        q.accept(s)
        #expect(q.dateRange == .day(CalendarDay(year: 2026, month: 12, day: 1)))   // replaces the date
        #expect(q.searchText == "notes")
    }

    @Test func nothingIsSuggestedForAnActiveFilter() {
        #expect(titles("kar", LibraryQuery(personIDs: [Self.karan])).isEmpty)
        #expect(titles("wor", LibraryQuery(selectedTagIDs: [Self.work])) == ["🚧 Road works"])
        #expect(titles("wor", LibraryQuery(filter: .tag(Self.work))) == ["🚧 Road works"])
        #expect(titles("yesterday", LibraryQuery(dateRange: .yesterday)).isEmpty)
        #expect(titles("morning", LibraryQuery(timeOfDay: .morning)).isEmpty)
        // Half of a combined phrase active: still offered (taking it sets the other half).
        #expect(titles("yesterday morning", LibraryQuery(dateRange: .yesterday)) == ["Yesterday · Morning"])
        // Another date active: offered, and taking it replaces that date.
        #expect(titles("yesterday", LibraryQuery(dateRange: .today)) == ["Yesterday"])
    }

    @Test func theListIsCappedAndBestFirst() {
        let many = (0..<10).map { SearchPerson(id: UUID(), name: "Sam \($0)", slot: 0, recordingCount: $0) }
        let s = SearchSuggestions.make(for: "sam", query: LibraryQuery(), people: many, tags: [], environment: Self.env)
        #expect(s.count == SearchSuggestions.defaultLimit)
        #expect(s.map(\.title) == ["Sam 9", "Sam 8", "Sam 7", "Sam 6", "Sam 5", "Sam 4"])
        #expect(suggest("kar", limit: 0).isEmpty)
        #expect(suggest("").isEmpty && suggest("   ").isEmpty)
        // An exact name beats a prefix, which beats a word inside a name.
        let mixed = [SearchPerson(id: UUID(), name: "Ann Lee", slot: 0, recordingCount: 9),
                     SearchPerson(id: UUID(), name: "Annabel", slot: 0, recordingCount: 1),
                     SearchPerson(id: UUID(), name: "Ann", slot: 0, recordingCount: 0),
                     SearchPerson(id: UUID(), name: "Lee Ann", slot: 0, recordingCount: 20)]
        #expect(SearchSuggestions.make(for: "ann", query: LibraryQuery(), people: mixed, tags: [], environment: Self.env)
            .map(\.title) == ["Ann", "Ann Lee", "Annabel", "Lee Ann"])
    }

    @Test func peopleTagsAndDatesTogether() {
        let people = [SearchPerson(id: UUID(), name: "Morgan", slot: 3, recordingCount: 2)]
        let tags = [SearchTag(id: UUID(), emoji: "☀️", title: "Morning pages", recordingCount: 4)]
        let s = SearchSuggestions.make(for: "mor", query: LibraryQuery(), people: people, tags: tags, environment: Self.env)
        #expect(s.map(\.title) == ["Morgan", "☀️ Morning pages", "Morning"])
        #expect(s.map(\.kind) == [.person, .tag, .when])
    }

    // MARK: Chips

    @Test func chipsAreInOrderWithLabels() {
        let q = LibraryQuery(searchText: "budget", selectedTagIDs: [Self.work, Self.ideas], personIDs: [Self.liam, Self.karan],
                             dateRange: .day(CalendarDay(year: 2026, month: 11, day: 18)), timeOfDay: .morning)
        let chips = q.chips(people: Self.people, tags: Self.tags, environment: Self.env)
        #expect(chips.map(\.label) == ["Karan", "Liam", "💡 Ideas", "💼 Work", "18 Nov", "Morning"])
        #expect(chips.map(\.kind) == [.person, .person, .tag, .tag, .when, .when])
        #expect(chips.map(\.accessibilityLabel) == ["Person, Karan", "Person, Liam", "Tag, Ideas", "Tag, Work",
                                                    "Date, Wednesday 18 November 2026", "Time of day, Morning, 5 am to 12 pm"])
        #expect(chips.map(\.removeAccessibilityLabel) == ["Remove Karan", "Remove Liam", "Remove Ideas", "Remove Work",
                                                          "Remove 18 Nov", "Remove Morning"])
        #expect(chips[0].slot == 1 && chips[2].emoji == "💡")
        #expect(Set(chips.map(\.id)).count == chips.count)
    }

    @Test func aDeletedPersonOrTagStillHasARemovableChip() {
        var q = LibraryQuery(selectedTagIDs: [UUID()], personIDs: [UUID()])
        let chips = q.chips(people: Self.people, tags: Self.tags, environment: Self.env)
        #expect(chips.map(\.label) == ["Unknown person", "Unknown tag"])
        for c in chips { q.remove(c.filter) }
        #expect(!q.hasFilterChips)
        let stale = LibraryQuery(selectedTagIDs: [Self.work, UUID()], personIDs: [Self.liam, UUID()])
        let pruned = stale.pruned(personIDs: Set(Self.people.map(\.id)), tagIDs: Set(Self.tags.map(\.id)))
        #expect(pruned.personIDs == [Self.liam] && pruned.selectedTagIDs == [Self.work])
    }

    @Test func addRemoveToggleAndClear() {
        var q = LibraryQuery(filter: .tag(Self.work), searchText: "x")
        q.add(.person(Self.karan))
        q.add(.date(.today))
        q.add(.date(.yesterday))   // replaces
        q.add(.timeOfDay(.evening))
        #expect(q.personIDs == [Self.karan] && q.dateRange == .yesterday && q.timeOfDay == .evening)
        #expect(q.contains(.tag(Self.work)) && !q.contains(.tag(Self.ideas)))
        q.toggle(.tag(Self.ideas))
        #expect(q.selectedTagIDs == [Self.ideas])
        q.toggle(.tag(Self.ideas))
        #expect(q.selectedTagIDs.isEmpty)
        q.remove(.date(.today))   // not the active date: nothing happens
        #expect(q.dateRange == .yesterday)
        #expect(q.removeLastChip(people: Self.people, tags: Self.tags) == .timeOfDay(.evening))
        #expect(q.removeLastChip(people: Self.people, tags: Self.tags) == .date(.yesterday))
        #expect(q.isNarrowing && q.hasFilterChips)
        q.clearAll()
        #expect(!q.hasFilterChips && q.searchText.isEmpty)
        #expect(q.filter == .tag(Self.work))   // the Library's own tag filter stays
        #expect(q.removeLastChip(people: Self.people, tags: Self.tags) == nil)
    }

    @Test func isNarrowingCountsEveryFilter() {
        #expect(!LibraryQuery().isNarrowing)
        #expect(LibraryQuery(personIDs: [Self.liam]).isNarrowing)
        #expect(LibraryQuery(dateRange: .today).isNarrowing)
        #expect(LibraryQuery(timeOfDay: .night).isNarrowing)
        #expect(LibraryQuery(searchText: " a ").isNarrowing)
        #expect(!LibraryQuery(searchText: "   ").isNarrowing)
    }
}
