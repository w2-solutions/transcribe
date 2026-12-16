import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// What Search offers before typing (board A2-iPhone-Search), the Mac header's menus (A2-Mac), and suggestions with
/// spaces. Pure: "now" is Tue 1 Dec 2026 10:00 in Sydney, en_AU.
@Suite("Search: before typing")
struct SearchTabModelTests {
    static let sydney = TimeZone(identifier: "Australia/Sydney")!
    static let env = SearchEnvironment(now: date(2026, 12, 1, 10, 0), timeZone: sydney, locale: Locale(identifier: "en_AU"))

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = sydney
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // The canvas board's library.
    static let spaces = [
        SpaceItem(id: UUID(), name: "Work", order: 0), SpaceItem(id: UUID(), name: "Personal", order: 1),
        SpaceItem(id: UUID(), name: "Footy club", order: 2), SpaceItem(id: UUID(), name: "Renovation", order: 3),
    ]

    static func person(_ name: String, slot: Int, recent: Int, last: Date?, isMe: Bool = false) -> SearchTabPerson {
        SearchTabPerson(person: SearchPerson(id: UUID(), name: name, slot: slot, recordingCount: recent, isMe: isMe),
                        recentCount: recent, lastRecordedAt: last)
    }

    static let people: [SearchTabPerson] = [
        person("Liam", slot: 3, recent: 9, last: date(2026, 12, 1, 9), isMe: true),
        person("Mei", slot: 5, recent: 1, last: date(2026, 11, 20)),
        person("Karan", slot: 0, recent: 4, last: date(2026, 11, 30)),
        person("Priya", slot: 2, recent: 2, last: date(2026, 11, 30)),
        person("Sam", slot: 1, recent: 2, last: date(2026, 12, 1)),
    ]

    static let tags = [
        SearchTag(id: UUID(), emoji: "🤝", title: "Clients", recordingCount: 3),
        SearchTag(id: UUID(), emoji: "🏠", title: "Home", recordingCount: 1),
        SearchTag(id: UUID(), emoji: "🩺", title: "Health", recordingCount: 1),
        SearchTag(id: UUID(), emoji: "💡", title: "Ideas", recordingCount: 0),
    ]

    static let months: [DateRangeFilter] = [.month(year: 2026, month: 12), .month(year: 2026, month: 11)]

    func sections(_ q: SearchTabQuery = SearchTabQuery(), people: [SearchTabPerson] = SearchTabModelTests.people,
                  spaces: [SpaceItem] = SearchTabModelTests.spaces,
                  tags: [SearchTag] = SearchTabModelTests.tags) -> [SearchTabSection] {
        SearchTabModel.sections(query: q, spaces: spaces, people: people, tags: tags, months: Self.months,
                                environment: Self.env)
    }

    func section(_ kind: SearchTabSection.Kind, _ all: [SearchTabSection]) -> SearchTabSection? {
        all.first { $0.kind == kind }
    }

    @Test func sectionsAreInBoardOrder() {
        let all = sections()
        #expect(all.map(\.kind) == [.spaces, .people, .tags, .when, .whose])
        #expect(all.map(\.title) == ["Spaces", "People", "Tags", "When", "Whose"])
        let spaces = section(.spaces, all)
        #expect(spaces?.pills.map(\.title) == ["Work", "Personal", "Footy club", "Renovation"])
        #expect(spaces?.pills.first?.accessibilityLabel == "Space, Work")
        #expect(section(.tags, all)?.pills.map(\.title) == ["Clients", "Home", "Health", "Ideas"])
        #expect(section(.tags, all)?.showsManageTags == true)
        #expect(section(.tags, all)?.emptyText == nil)
        #expect(section(.whose, all)?.pills.map(\.title) == ["Mine", "Shared with me"])
        #expect(section(.whose, all)?.pills.map(\.id) == ["whose.mine", "whose.shared"])
    }

    @Test func emptySectionsAreLeftOutButTagsAndWhenStay() {
        let all = sections(people: [], spaces: [], tags: [])
        #expect(all.map(\.kind) == [.tags, .when, .whose])
        #expect(section(.tags, all)?.pills.isEmpty == true)
        #expect(section(.tags, all)?.emptyText == "No tags yet")
        #expect(section(.tags, all)?.showsManageTags == true)
    }

    @Test func peopleByRecentRecordingsTheUserLast() {
        let all = sections()
        let people = section(.people, all)
        // Karan 4, then Sam and Priya with 2 each (Sam's newest is later), Mei 1, Liam (the user) last.
        #expect(people?.pills.map(\.title) == ["Karan", "Sam", "Priya", "Mei", "Liam"])
        #expect(people?.more.isEmpty == true)
        #expect(people?.pills.first?.slot == 0)
        #expect(people?.pills.first?.accessibilityLabel == "Person, Karan")
    }

    @Test func peopleBeyondTheLimitGoUnderMore() {
        var many = Self.people
        many.append(Self.person("Dana", slot: 4, recent: 3, last: nil))
        many.append(Self.person("Zoe", slot: 6, recent: 0, last: nil))
        many.append(Self.person("Abe", slot: 7, recent: 0, last: nil))
        let people = section(.people, sections(people: many))
        #expect(people?.pills.map(\.title) == ["Karan", "Dana", "Sam", "Priya", "Mei"])
        // With no recent recording and none at all: by name; the user last.
        #expect(people?.more.map(\.title) == ["Abe", "Zoe", "Liam"])
    }

    @Test func pillsShowWhatIsChosen() {
        var q = SearchTabQuery(spaceIDs: [Self.spaces[1].id], whose: .sharedWithMe)
        q.add(.library(.person(Self.people[2].person.id)))
        q.add(.library(.tag(Self.tags[0].id)))
        q.add(.library(.date(.yesterday)))
        let all = sections(q)
        #expect(section(.spaces, all)?.pills.map(\.isSelected) == [false, true, false, false])
        #expect(section(.people, all)?.pills.filter(\.isSelected).map(\.title) == ["Karan"])
        #expect(section(.tags, all)?.pills.filter(\.isSelected).map(\.title) == ["Clients"])
        #expect(section(.when, all)?.pills.filter(\.isSelected).map(\.title) == ["Yesterday"])
        #expect(section(.whose, all)?.pills.map(\.isSelected) == [false, true])
    }

    @Test func tappingAPillAddsThenRemovesItsChip() throws {
        var q = SearchTabQuery()
        let work = try #require(section(.spaces, sections(q))?.pills.first)
        guard case .toggle(let f) = work.action else { Issue.record("not a toggle"); return }
        q.toggle(f)
        #expect(q.spaceIDs == [Self.spaces[0].id])
        #expect(section(.spaces, sections(q))?.pills.first?.isSelected == true)
        q.toggle(f)
        #expect(q.spaceIDs.isEmpty)
    }

    @Test func whenOffersTheBoardsPills() {
        let when = section(.when, sections())
        #expect(when?.pills.map(\.title) == ["Today", "Yesterday", "Last 7 days", "Last 30 days", "Month", "Time of day",
                                            "Custom range…"])
        #expect(when?.pills.map(\.isMenu) == [false, false, false, false, true, true, false])
        #expect(when?.pills.map(\.id) == ["date.today", "date.yesterday", "date.last7Days", "date.last30Days", "month",
                                         "time", "custom"])
        #expect(when?.pills.last?.action == .customRange)
    }

    @Test func theMonthMenuListsPresetsThenMonths() throws {
        var q = SearchTabQuery()
        q.add(.library(.date(.month(year: 2026, month: 11))))
        let month = try #require(section(.when, sections(q))?.pills.first { $0.id == "month" })
        guard case .menu(let items) = month.action else { Issue.record("not a menu"); return }
        #expect(items.map(\.title) == ["This month", "Last month", "This year", "December 2026", "November 2026"])
        #expect(items.map(\.startsGroup) == [false, false, false, true, false])
        #expect(items.map(\.isSelected) == [false, false, false, false, true])
        #expect(items[4].id == "date.month.2026.11")
        // The pill names what is chosen.
        #expect(month.isSelected && month.title == "Nov 2026")
        #expect(month.accessibilityLabel == "Month, November 2026")
    }

    @Test func timeOfDayAndCustomRangeNameTheirChoice() throws {
        var q = SearchTabQuery()
        q.add(.library(.timeOfDay(.evening)))
        q.add(.library(.date(.custom(from: CalendarDay(year: 2026, month: 11, day: 12),
                                     to: CalendarDay(year: 2026, month: 11, day: 18)))))
        let pills = try #require(section(.when, sections(q))?.pills)
        let time = try #require(pills.first { $0.id == "time" })
        #expect(time.isSelected && time.title == "Evening")
        guard case .menu(let items) = time.action else { Issue.record("not a menu"); return }
        #expect(items.map(\.title) == ["Morning", "Afternoon", "Evening", "Night"])
        #expect(items.map(\.detail) == ["5:00–12:00", "12:00–17:00", "17:00–22:00", "22:00–5:00"])
        #expect(items.filter(\.isSelected).map(\.id) == ["time.evening"])
        let custom = try #require(pills.last)
        #expect(custom.isSelected && custom.title == "12–18 Nov")
        #expect(pills.first { $0.id == "month" }?.isSelected == false)
    }

    @Test func theMacMenusComeFromTheSameLists() {
        let q = SearchTabQuery(whose: .mine)
        let menus = SearchTabModel.macMenus(query: q, people: Self.people, tags: Self.tags, months: Self.months,
                                            environment: Self.env)
        #expect(menus.person.map(\.title) == ["Karan", "Sam", "Priya", "Mei", "Liam"])
        #expect(menus.tag.map(\.title) == ["Clients", "Home", "Health", "Ideas"])
        #expect(menus.tag.first?.emoji == "🤝")
        #expect(menus.when.map(\.id) == ["date.today", "date.yesterday", "date.last7Days", "date.last30Days", "month",
                                        "time", "custom"])
        #expect(menus.whose.map(\.title) == ["Everything", "Mine", "Shared with me"])
        #expect(menus.whose.map(\.isSelected) == [false, true, false])
        var chosen = q
        chosen.toggle(menus.whose[0].filter)
        #expect(chosen.whose == .all)
    }

    @Test func spacesAreSuggestedWhileTyping() throws {
        let q = SearchTabQuery()
        let found = SearchTabSuggestions.make(for: "meeting at foot", query: q, spaces: Self.spaces,
                                              spaceCounts: [Self.spaces[2].id: 3], people: Self.people.map(\.person),
                                              tags: Self.tags, environment: Self.env)
        let footy = try #require(found.first)
        #expect(footy.filters == [.space(Self.spaces[2].id)])
        #expect(footy.kind == .space && footy.kindName == "Space")
        #expect(footy.title == "Footy club")
        #expect(footy.accessibilityLabel == "Space, Footy club, 3 recordings")
        #expect(footy.emoji == nil)
        #expect(footy.remainingText == "meeting")
        var taken = q
        taken.accept(footy)
        #expect(taken.spaceIDs == [Self.spaces[2].id])
        #expect(taken.searchText == "meeting")
        // A chosen space is not suggested again; people, tags and dates still are.
        let again = SearchTabSuggestions.make(for: "foot", query: taken, spaces: Self.spaces, people: [], tags: [],
                                              environment: Self.env)
        #expect(again.isEmpty)
        let kar = SearchTabSuggestions.make(for: "kar", query: q, spaces: Self.spaces, people: Self.people.map(\.person),
                                            tags: Self.tags, environment: Self.env)
        #expect(kar.first?.kind == .person && kar.first?.title == "Karan")
        let yest = SearchTabSuggestions.make(for: "yesterday", query: q, spaces: Self.spaces, people: [], tags: [],
                                             environment: Self.env)
        #expect(yest.first?.filters == [.library(.date(.yesterday))])
        #expect(yest.first?.kindName == "Date")
    }
}
