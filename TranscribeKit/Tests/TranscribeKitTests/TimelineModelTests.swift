import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// The home timeline (`home-timeline.md` "The timeline", "A row"; tranche 1.1): the union of the library and shared
// copies under All only, Whose, a space that is gone, the four groupings and their headings across midnight, the week's
// first day and the year's end, the gutter, and the row's wording.
@Suite("TimelineModel")
struct TimelineModelTests {
    // MARK: Fixtures

    static let sydney = TimeZone(identifier: "Australia/Sydney")!
    static let au = Locale(identifier: "en_AU")
    static let us = Locale(identifier: "en_US")

    static func cal(_ locale: Locale = au) -> Calendar { TimelineModel.calendar(timeZone: sydney, locale: locale) }

    static func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0, _ s: Int = 0,
                     locale: Locale = au) -> Date {
        cal(locale).date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    /// Wednesday 16 December 2026, 3:30 pm in Sydney (the canvas seed's clock).
    static let now = date(2026, 12, 16, 15, 30)

    static func own(_ at: Date, title: String = "Rec", duration: TimeInterval = 60, space: UUID? = nil,
                    tags: [UUID] = [], speakers: [RowSpeaker] = [], unseen: Bool = false,
                    id: UUID = UUID()) -> TimelineRecording {
        TimelineRecording(id: id, createdAt: at, title: title, duration: duration, preview: "Preview of \(title)",
                          spaceID: space, tagIDs: tags, speakers: speakers, isUnseen: unseen)
    }

    static func sharedItem(_ at: Date, key: String = UUID().uuidString, owner: String = "owner-sam",
                           title: String? = "Quote for the deck", duration: Double = 18 * 60,
                           unseen: Bool = false) -> SharedItem {
        SharedItem(key: key, ownerKey: owner, zoneName: "zone", recordingID: UUID(), level: .transcript, title: title,
                   createdAt: at, duration: duration, preview: "Sam prices the hardwood option.", newerFormat: false,
                   isUnseen: unseen)
    }

    static func shared(_ at: Date, sender: String = "Sam", title: String? = "Quote for the deck",
                       owner: String = "owner-sam", unseen: Bool = false) -> TimelineItem {
        .shared(sharedItem(at, owner: owner, title: title, unseen: unseen), senderName: sender)
    }

    static func sections(_ items: [TimelineItem], _ grouping: TimelineGrouping, scope: TimelineScope = .all,
                         spaceNames: [UUID: String] = [:], now: Date = now, locale: Locale = au,
                         senderSlots: [String: Int] = [:]) -> [TimelineSection] {
        TimelineModel.sections(items, grouping: grouping, scope: scope, spaceNames: spaceNames, now: now,
                               calendar: cal(locale), locale: locale, senderSlots: senderSlots)
    }

    static func headings(_ sections: [TimelineSection]) -> [String] { sections.map(\.heading) }

    static func person(_ name: String, seconds: Double, ordinal: Int, slot: Int? = nil,
                       profile: UUID? = UUID(), label: SpeakerLabelState = .named) -> RowSpeaker {
        RowSpeaker(name: name, label: label, cleanSeconds: seconds, ordinal: ordinal, slot: slot, profileID: profile)
    }

    static func voice(_ ordinal: Int, seconds: Double, slot: Int? = nil,
                      label: SpeakerLabelState = .unnamed) -> RowSpeaker {
        RowSpeaker(name: "Speaker \(ordinal + 1)", label: label, cleanSeconds: seconds, ordinal: ordinal, slot: slot)
    }

    // MARK: Basics (kept from the skeleton)

    @Test func groupingsAndWhose() {
        #expect(TimelineGrouping.allCases == [.day, .week, .month, .year])
        #expect(TimelineGrouping.day.title == "Day")
        #expect(WhoseFilter.allCases == [.all, .mine, .sharedWithMe])
    }

    @Test func anOwnItemsIdAndDate() {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 1_000)
        let item = TimelineItem.own(TimelineRecording(id: id, createdAt: date, title: "Weekly sync", duration: 60,
                                                      preview: ""))
        #expect(item.id == "recording:\(id.uuidString)")
        #expect(item.createdAt == date && item.title == "Weekly sync" && !item.isShared)
        #expect(TimelineSection(start: date, heading: "Today", rows: [TimelineRow(item: item, time: "2:24 pm")]).count == 1)
    }

    @Test func theCalendarStartsTheWeekOnTheLocalesFirstDay() {
        #expect(Self.cal(Self.au).firstWeekday == 2)
        #expect(Self.cal(Self.us).firstWeekday == 1)
        #expect(Self.cal().timeZone == Self.sydney)
    }

    // MARK: Items: scope, Whose, spaces

    @Test func allIsTheUnionNewestFirst() {
        let a = Self.own(Self.date(2026, 12, 16, 14, 24), title: "Physio")
        let b = Self.own(Self.date(2026, 12, 15, 16, 10), title: "Handover")
        let s = Self.shared(Self.date(2026, 12, 16, 11, 5))
        let items = TimelineModel.items(own: [b, a], shared: [s], scope: .all, whose: .all)
        #expect(items.map(\.title) == ["Physio", "Quote for the deck", "Handover"])
    }

    @Test func sharedCopiesShowUnderAllOnlyNeverInASpaceOrNoSpace() {
        let work = UUID()
        let inWork = Self.own(Self.date(2026, 12, 15), title: "Work one", space: work)
        let loose = Self.own(Self.date(2026, 12, 14), title: "Loose")
        let s = Self.shared(Self.date(2026, 12, 16))
        let inSpace = TimelineModel.items(own: [inWork, loose], shared: [s], scope: .space(work), whose: .all)
        #expect(inSpace.map(\.title) == ["Work one"])
        let none = TimelineModel.items(own: [inWork, loose], shared: [s], scope: .noSpace, whose: .all)
        #expect(none.map(\.title) == ["Loose"])
        // Whose is home's choice under All only: in a space it changes nothing, and never brings shared copies in.
        let sharedInSpace = TimelineModel.items(own: [inWork, loose], shared: [s], scope: .space(work),
                                                whose: .sharedWithMe)
        #expect(sharedInSpace.map(\.title) == ["Work one"])
    }

    @Test func whoseFiltersUnderAll() {
        let mine = Self.own(Self.date(2026, 12, 15), title: "Mine")
        let s = Self.shared(Self.date(2026, 12, 16))
        #expect(TimelineModel.items(own: [mine], shared: [s], scope: .all, whose: .mine).map(\.title) == ["Mine"])
        #expect(TimelineModel.items(own: [mine], shared: [s], scope: .all, whose: .sharedWithMe).map(\.title)
                == ["Quote for the deck"])
        #expect(TimelineModel.items(own: [mine], shared: [s], scope: .all, whose: .all).count == 2)
    }

    @Test func anOwnItemPassedAsSharedIsIgnored() {
        let stray = TimelineItem.own(Self.own(Self.date(2026, 12, 15), title: "Stray"))
        #expect(TimelineModel.items(own: [], shared: [stray], scope: .all, whose: .all).isEmpty)
    }

    @Test func aRecordingInASpaceThatIsGoneCountsAsNoSpace() {
        let work = UUID(), gone = UUID()
        let dangling = Self.own(Self.date(2026, 12, 15), title: "Dangling", space: gone)
        let filed = Self.own(Self.date(2026, 12, 14), title: "Filed", space: work)
        let spaces: Set<UUID> = [work]
        let none = TimelineModel.items(own: [dangling, filed], shared: [], scope: .noSpace, whose: .all,
                                       spaces: spaces)
        #expect(none.map(\.title) == ["Dangling"])
        if case .own(let r) = none.first { #expect(r.spaceID == nil) } else { Issue.record("expected an own item") }
        #expect(TimelineModel.items(own: [dangling, filed], shared: [], scope: .space(gone), whose: .all,
                                    spaces: spaces).isEmpty)
        // Without the spaces that exist, every spaceID is trusted.
        #expect(TimelineModel.items(own: [dangling], shared: [], scope: .space(gone), whose: .all).count == 1)
        // The gutter shows no name for a space not in `spaceNames`.
        let rows = Self.sections(TimelineModel.items(own: [dangling, filed], shared: [], scope: .all, whose: .all),
                                 .day, spaceNames: [work: "Work"]).flatMap(\.rows)
        #expect(rows.map(\.spaceName) == [nil, "Work"])
    }

    @Test func theSameTimeIsOrderedByIDSoTheOrderIsStable() {
        let at = Self.date(2026, 12, 16, 9)
        let a = Self.own(at, title: "A", id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        let b = Self.own(at, title: "B", id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
        #expect(TimelineModel.items(own: [b, a], shared: [], scope: .all, whose: .all).map(\.title) == ["A", "B"])
        #expect(TimelineModel.items(own: [a, b], shared: [], scope: .all, whose: .all).map(\.title) == ["A", "B"])
    }

    @Test func sharedItemsCarryTheirSectionsSenderName() {
        let one = Self.sharedItem(Self.date(2026, 12, 16), owner: "o1")
        let section = SharedSection(ownerKey: "o1", name: "Sam", zoneNames: ["zone"], items: [one])
        #expect(TimelineModel.sharedItems([section]) == [.shared(one, senderName: "Sam")])
    }

    // MARK: Day

    @Test func dayHeadingsTodayYesterdayThenDates() {
        let items = TimelineModel.items(own: [
            Self.own(Self.date(2026, 12, 16, 14, 24)),
            Self.own(Self.date(2026, 12, 15, 16, 10)),
            Self.own(Self.date(2026, 12, 15, 11, 30)),
            Self.own(Self.date(2026, 12, 15, 9, 5)),
            Self.own(Self.date(2026, 12, 10, 19, 30)),
            Self.own(Self.date(2025, 12, 4, 10)),
        ], shared: [], scope: .all, whose: .all)
        let sections = Self.sections(items, .day)
        #expect(Self.headings(sections) == ["Today", "Yesterday", "Thu 10 Dec", "Thu 4 Dec 2025"])
        #expect(sections.map(\.count) == [1, 3, 1, 1])
        #expect(sections[1].start == Self.date(2026, 12, 15, 0, 0))
    }

    @Test func midnightSplitsTheDays() {
        let items = TimelineModel.items(own: [
            Self.own(Self.date(2026, 12, 16, 0, 0, 0), title: "Just after"),
            Self.own(Self.date(2026, 12, 15, 23, 59, 59), title: "Just before"),
        ], shared: [], scope: .all, whose: .all)
        let sections = Self.sections(items, .day)
        #expect(Self.headings(sections) == ["Today", "Yesterday"])
        #expect(sections.map { $0.rows.map(\.title) } == [["Just after"], ["Just before"]])
    }

    @Test func aDayInTheFutureShowsItsDate() {
        let items = [TimelineItem.own(Self.own(Self.date(2026, 12, 18, 9)))]
        #expect(Self.headings(Self.sections(items, .day)) == ["Fri 18 Dec"])
    }

    @Test func yesterdayAcrossTheYearsEnd() {
        let newYear = Self.date(2026, 1, 1, 10)
        let items = TimelineModel.items(own: [
            Self.own(Self.date(2026, 1, 1, 8)),
            Self.own(Self.date(2025, 12, 31, 22)),
            Self.own(Self.date(2025, 12, 30, 22)),
        ], shared: [], scope: .all, whose: .all)
        #expect(Self.headings(Self.sections(items, .day, now: newYear)) == ["Today", "Yesterday", "Tue 30 Dec 2025"])
    }

    @Test func sectionsSortItemsThatAreNotInOrder() {
        let older = TimelineItem.own(Self.own(Self.date(2026, 12, 15), title: "Older"))
        let newer = TimelineItem.own(Self.own(Self.date(2026, 12, 16, 9), title: "Newer"))
        let sections = Self.sections([older, newer], .day)
        #expect(Self.headings(sections) == ["Today", "Yesterday"])
        #expect(Self.sections([], .day).isEmpty)
    }

    // MARK: Week

    @Test func weeksStartOnMondayInAustralia() {
        let items = TimelineModel.items(own: [
            Self.own(Self.date(2026, 12, 14, 0, 0), title: "Monday this week"),
            Self.own(Self.date(2026, 12, 13, 23, 59), title: "Sunday last week"),
            Self.own(Self.date(2026, 12, 7, 9), title: "Monday last week"),
            Self.own(Self.date(2026, 12, 6, 9), title: "Week across months"),
            Self.own(Self.date(2026, 11, 18, 9), title: "November week"),
        ], shared: [], scope: .all, whose: .all)
        let sections = Self.sections(items, .week)
        #expect(Self.headings(sections) == ["This week", "Last week", "30 Nov – 6 Dec", "16–22 Nov"])
        #expect(sections.map(\.count) == [1, 2, 1, 1])
    }

    @Test func weeksStartOnSundayInTheUS() {
        let at = { (y: Int, m: Int, d: Int, h: Int) in Self.date(y, m, d, h, locale: Self.us) }
        let items = TimelineModel.items(own: [
            Self.own(at(2026, 12, 13, 9), title: "Sunday this week"),
            Self.own(at(2026, 12, 12, 9), title: "Saturday last week"),
            Self.own(at(2026, 12, 5, 9), title: "Week across months"),
        ], shared: [], scope: .all, whose: .all)
        let sections = Self.sections(items, .week, locale: Self.us)
        #expect(Self.headings(sections) == ["This week", "Last week", "29 Nov – 5 Dec"])
    }

    @Test func weeksAcrossTheYearsEnd() {
        // Thursday 1 January 2026: the week runs Monday 29 December 2025 to Sunday 4 January 2026.
        let newYear = Self.date(2026, 1, 1, 10)
        let items = TimelineModel.items(own: [
            Self.own(Self.date(2025, 12, 30, 9), title: "This week, last year"),
            Self.own(Self.date(2025, 12, 24, 9), title: "Last week"),
            Self.own(Self.date(2025, 12, 17, 9), title: "Earlier"),
        ], shared: [], scope: .all, whose: .all)
        #expect(Self.headings(Self.sections(items, .week, now: newYear)) == ["This week", "Last week", "15–21 Dec 2025"])

        // Seen from later in 2026 the same week names both years; a week wholly in 2025 names it once.
        let later = Self.date(2026, 3, 4, 10)
        let old = TimelineModel.items(own: [
            Self.own(Self.date(2026, 1, 2, 9)),
            Self.own(Self.date(2025, 12, 17, 9)),
        ], shared: [], scope: .all, whose: .all)
        #expect(Self.headings(Self.sections(old, .week, now: later)) == ["29 Dec 2025 – 4 Jan 2026", "15–21 Dec 2025"])
    }

    // MARK: Month and year

    @Test func monthHeadingsAddTheYearWhenNotThisYear() {
        let items = TimelineModel.items(own: [
            Self.own(Self.date(2026, 12, 1, 0, 0)),
            Self.own(Self.date(2026, 11, 30, 23, 59)),
            Self.own(Self.date(2026, 11, 2)),
            Self.own(Self.date(2025, 12, 20)),
        ], shared: [], scope: .all, whose: .all)
        let sections = Self.sections(items, .month)
        #expect(Self.headings(sections) == ["December", "November", "December 2025"])
        #expect(sections.map(\.count) == [1, 2, 1])
    }

    @Test func monthsAcrossTheYearsEnd() {
        let newYear = Self.date(2026, 1, 1, 10)
        let items = TimelineModel.items(own: [
            Self.own(Self.date(2026, 1, 1, 0, 0)),
            Self.own(Self.date(2025, 12, 31, 23, 59, 59)),
        ], shared: [], scope: .all, whose: .all)
        #expect(Self.headings(Self.sections(items, .month, now: newYear)) == ["January", "December 2025"])
    }

    @Test func yearHeadings() {
        let items = TimelineModel.items(own: [
            Self.own(Self.date(2026, 1, 1, 0, 0)),
            Self.own(Self.date(2025, 12, 31, 23, 59, 59)),
            Self.own(Self.date(2025, 3, 1)),
        ], shared: [], scope: .all, whose: .all)
        let sections = Self.sections(items, .year)
        #expect(Self.headings(sections) == ["2026", "2025"])
        #expect(sections.map(\.count) == [1, 2])
    }

    // MARK: The gutter

    @Test func theGuttersTimeFollowsTheGrouping() {
        let item = TimelineItem.own(Self.own(Self.date(2026, 12, 16, 14, 24)))
        #expect(Self.sections([item], .day)[0].rows[0].time == "2:24 pm")
        #expect(Self.sections([item], .week)[0].rows[0].time == "Wed 2:24 pm")
        #expect(Self.sections([item], .month)[0].rows[0].time == "16 Dec")
        #expect(Self.sections([item], .year)[0].rows[0].time == "16 Dec")
        let morning = TimelineItem.own(Self.own(Self.date(2026, 12, 16, 11, 5)))
        #expect(Self.sections([morning], .day, locale: Self.us)[0].rows[0].time == "11:05 am")
    }

    @Test func theSpaceNameShowsUnderAllForOwnRecordingsOnly() {
        let personal = UUID()
        let mine = TimelineItem.own(Self.own(Self.date(2026, 12, 16, 14, 24), space: personal))
        let loose = TimelineItem.own(Self.own(Self.date(2026, 12, 16, 12)))
        let copy = Self.shared(Self.date(2026, 12, 16, 11, 5))
        let names = [personal: "Personal"]
        let all = Self.sections([mine, copy, loose], .day, spaceNames: names).flatMap(\.rows)
        #expect(all.map(\.spaceName) == ["Personal", nil, nil])
        let inSpace = Self.sections([mine], .day, scope: .space(personal), spaceNames: names).flatMap(\.rows)
        #expect(inSpace.map(\.spaceName) == [nil])
    }

    // MARK: Rows

    @Test func durations() {
        #expect(TimelineRow.duration(0) == "0 s")
        #expect(TimelineRow.duration(45.9) == "45 s")
        #expect(TimelineRow.duration(60) == "1 min")
        #expect(TimelineRow.duration(27 * 60 + 40) == "27 min")
        #expect(TimelineRow.duration(42 * 60 + 10) == "42 min")
        #expect(TimelineRow.duration(3600) == "1 h")
        #expect(TimelineRow.duration(3600 + 4 * 60 + 59) == "1 h 4 min")
        #expect(TimelineRow.duration(-5) == "0 s")
        #expect(TimelineRow.duration(.nan) == "0 s")
    }

    @Test func anOwnRowsText() {
        let health = UUID(), home = UUID()
        let liam = Self.person("Liam", seconds: 700, ordinal: 0, slot: 3)
        let priya = Self.voice(1, seconds: 400, slot: 2, label: .suggested)
        let r = Self.own(Self.date(2026, 12, 16, 14, 24), title: "Physio appointment", duration: 27 * 60,
                         tags: [health, home], speakers: [liam, priya], unseen: true)
        let row = TimelineRow(item: .own(r), time: "2:24 pm", spaceName: "Personal")
        #expect(row.title == "Physio appointment")
        #expect(row.duration == "27 min")
        #expect(row.preview == "Preview of Physio appointment")
        #expect(row.peopleLine == "Liam and 1 other")
        #expect(row.people.map(\.initial) == ["L", "?"])
        #expect(row.people.map(\.slot) == [3, 2])
        #expect(row.people.map(\.isNamed) == [true, false])
        #expect(row.primaryTagID == health && row.moreTagCount == 1)
        #expect(row.isUnseen && row.sender == nil && row.kind == "recording")
        // No candidates, no ask.
        #expect(row.ask == nil)
        #expect(row.accessibilitySummary(tagNames: ["Health", "Home"])
                == "Physio appointment, 27 minutes, Liam and 1 other, tagged Health, Home.")
    }

    @Test func aSharedRowNamesItsSenderAndShowsNoPeopleOrTags() {
        let item = Self.shared(Self.date(2026, 12, 16, 11, 5), unseen: true)
        let row = Self.sections([item], .day, spaceNames: [:])[0].rows[0]
        #expect(row.kind == "shared")
        #expect(row.sender == TimelineSender(name: "Sam", initial: "S", slot: TimelineSender.defaultSlot))
        #expect(row.sender?.marker == "From Sam")
        #expect(row.title == "Quote for the deck" && row.duration == "18 min")
        #expect(row.people.isEmpty && row.peopleLine.isEmpty && row.tagIDs.isEmpty && row.ask == nil)
        #expect(row.isUnseen && row.spaceName == nil)
        #expect(row.accessibilitySummary(tagNames: ["Ignored"]) == "From Sam, Quote for the deck, 18 minutes.")
    }

    /// The row's shared marker (`sharing-ui.md` "Markers"): an own recording says who it is shared with, after its
    /// tags; a shared copy never does, whatever it is given.
    @Test func aRowSaysWhoItIsSharedWith() {
        let r = Self.own(Self.date(2026, 12, 16, 14, 24), title: "Physio appointment", duration: 27 * 60)
        let row = TimelineRow(item: .own(r), time: "2:24 pm")
        #expect(row.accessibilitySummary(tagNames: ["Health"], sharedWith: ["Sam"])
                == "Physio appointment, 27 minutes, tagged Health, shared with Sam.")
        #expect(row.accessibilitySummary(sharedWith: ["Sam", "Alex"])
                == "Physio appointment, 27 minutes, shared with Sam and Alex.")
        #expect(row.accessibilitySummary() == "Physio appointment, 27 minutes.")

        let shared = Self.sections([Self.shared(Self.date(2026, 12, 16, 11, 5))], .day, spaceNames: [:])[0].rows[0]
        #expect(shared.accessibilitySummary(sharedWith: ["Alex"]) == "From Sam, Quote for the deck, 18 minutes.")
    }

    @Test func aSendersLinkedVoiceGivesTheirColour() {
        let item = Self.shared(Self.date(2026, 12, 16, 11, 5), owner: "owner-sam")
        let row = Self.sections([item], .day, senderSlots: ["owner-sam": 0])[0].rows[0]
        #expect(row.sender?.slot == 0)
    }

    @Test func aSharedCopyWithoutATitleOrSenderName() {
        let item = Self.shared(Self.date(2026, 12, 10, 14, 24), sender: "  ", title: nil)
        let row = TimelineRow(item: item, time: "", locale: Self.au, timeZone: Self.sydney)
        #expect(row.title == "Thu 10 Dec · 2:24 pm")
        #expect(row.sender?.name == "Someone" && row.sender?.initial == "S")
    }

    // MARK: People

    @Test func peopleLineWording() {
        let karan = Self.person("Karan", seconds: 900, ordinal: 1, slot: 0)
        let liam = Self.person("Liam", seconds: 600, ordinal: 0, slot: 3)
        let priya = Self.person("Priya", seconds: 300, ordinal: 2, slot: 2)
        let mei = Self.person("Mei", seconds: 200, ordinal: 3, slot: 5)
        let v1 = Self.voice(4, seconds: 100)
        let v2 = Self.voice(5, seconds: 50)
        #expect(TimelinePeople.line([]) == "")
        #expect(TimelinePeople.line([liam]) == "Liam")
        // In order of speaking time, not of first speaking.
        #expect(TimelinePeople.line([liam, karan]) == "Karan and Liam")
        #expect(TimelinePeople.line([liam, v1]) == "Liam and 1 other")
        #expect(TimelinePeople.line([liam, karan, priya]) == "Karan, Liam and Priya")
        #expect(TimelinePeople.line([liam, karan, priya, v1]) == "Karan, Liam and 2 others")
        #expect(TimelinePeople.line([liam, karan, priya, mei]) == "Karan, Liam and 2 others")
        #expect(TimelinePeople.line([liam, karan, v1, v2]) == "Karan, Liam and 2 others")
        #expect(TimelinePeople.line([v1]) == "1 voice")
        #expect(TimelinePeople.line([v1, v2]) == "2 voices")
        // Parts colour each name; joined they are the line.
        let parts = TimelinePeople.parts([liam, karan])
        #expect(parts.count == 3)
        if case .person(let name, let slot, _) = parts[0] { #expect(name == "Karan" && slot == 0) }
        else { Issue.record("expected Karan first") }
    }

    @Test func whoCountsInThePeopleLine() {
        let liam = Self.person("Liam", seconds: 600, ordinal: 0)
        // Under 3 s of clean speech a voice is not counted (as the Library's rows).
        let short = Self.voice(1, seconds: 2)
        #expect(TimelinePeople.line([liam, short]) == "Liam")
        // A suggestion is never printed: the voice counts as "other".
        let suggested = Self.voice(1, seconds: 30, label: .suggested)
        #expect(TimelinePeople.line([liam, suggested]) == "Liam and 1 other")
        // An auto-labelled person prints by name.
        let karan = Self.person("Karan", seconds: 30, ordinal: 2, label: .autoLabelled)
        #expect(TimelinePeople.line([liam, karan]) == "Liam and Karan")
    }

    @Test func onePersonOnTwoSpeakersIsOnePerson() {
        let id = UUID()
        let k1 = Self.person("Karan", seconds: 100, ordinal: 0, slot: 0, profile: id)
        let k2 = Self.person("Karan", seconds: 400, ordinal: 2, slot: 0, profile: id)
        let liam = Self.person("Liam", seconds: 300, ordinal: 1, slot: 3)
        // Karan's 500 s together put him first.
        #expect(TimelinePeople.line([k1, liam, k2]) == "Karan and Liam")
        #expect(TimelinePeople.stack([k1, liam, k2]).map(\.initial) == ["K", "L"])
    }

    @Test func theStackShowsNamedPeopleFirstAndAtMostThree() {
        let v = Self.voice(0, seconds: 1_000, slot: 4)
        let a = Self.person("Ann", seconds: 50, ordinal: 1, slot: 0)
        let b = Self.person("bob", seconds: 40, ordinal: 2, slot: 1)
        let c = Self.person("Cy", seconds: 30, ordinal: 3, slot: 2)
        #expect(TimelinePeople.stack([v, a]).map(\.initial) == ["A", "?"])
        #expect(TimelinePeople.stack([v, a, b, c]).map(\.initial) == ["A", "B", "C"])
        #expect(TimelinePeople.stack([]).isEmpty)
        #expect(TimelinePeople.initial("") == "?")
    }

    // MARK: Empty

    @Test func emptyStates() {
        #expect(TimelineModel.emptyState(scope: .all, whose: .all, platform: .iPhone)
                == TimelineEmptyState(title: "No recordings yet",
                                      message: "Tap the record button to start. Transcribe works on this iPhone, even offline."))
        #expect(TimelineModel.emptyState(scope: .all, whose: .mine, platform: .mac).message
                == "Click the record button to start. Transcribe works on this Mac, even offline.")
        #expect(TimelineModel.emptyState(scope: .all, whose: .sharedWithMe)
                == TimelineEmptyState(title: "Nothing shared with you yet", message: nil))
        #expect(TimelineModel.emptyState(scope: .space(UUID()), whose: .all, spaceName: "Work")
                == TimelineEmptyState(title: "Nothing in Work yet",
                                      message: "Recordings with Work people, or made on a device Work files, land here."))
        #expect(TimelineModel.emptyState(scope: .space(UUID()), whose: .all).title == "Nothing in this space yet")
        #expect(TimelineModel.emptyState(scope: .noSpace, whose: .all).title == "No recordings outside a space")
    }

    /// Under the setup card the empty home does not repeat "You can record now": no message, the same title.
    @Test func theEmptyStateUnderTheSetupCardHasNoMessage() {
        #expect(TimelineModel.emptyState(scope: .all, whose: .all, platform: .iPhone, setupShown: true)
                == TimelineEmptyState(title: "No recordings yet", message: nil))
        #expect(TimelineModel.emptyState(scope: .all, whose: .mine, platform: .mac, setupShown: true).message == nil)
        #expect(TimelineModel.emptyState(scope: .all, whose: .sharedWithMe, setupShown: true).title
                == "Nothing shared with you yet")
        #expect(TimelineModel.emptyState(scope: .space(UUID()), whose: .all, spaceName: "Work", setupShown: true).message
                == "Recordings with Work people, or made on a device Work files, land here.")
    }

    // MARK: Size

    @Test func aLargeLibraryGroupsInOnePass() {
        // 5,000 recordings an hour apart: sections are contiguous, counts add up, and every row keeps its order.
        let base = Self.now
        let own = (0..<5_000).map { Self.own(base.addingTimeInterval(Double(-$0) * 3_600), title: "R\($0)") }
        let items = TimelineModel.items(own: own, shared: [], scope: .all, whose: .all)
        for grouping in TimelineGrouping.allCases {
            let sections = Self.sections(items, grouping)
            #expect(sections.reduce(0) { $0 + $1.count } == 5_000)
            #expect(sections.flatMap(\.rows).map(\.title) == items.map(\.title))
            #expect(Set(sections.map(\.start)).count == sections.count)
        }
    }
}
