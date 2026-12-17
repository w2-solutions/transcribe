import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// The Mac home's decisions (`home-timeline.md` "Mac home", "Mac home as built"; tranche 2.12): the switcher in step with
// the header's query, the timeline it gives (shared copies under All only), the empty and no-result lines, the header
// menus' titles, and the arrow keys.
@Suite("MacHomeModel")
struct MacHomeModelTests {
    static let sydney = TimeZone(identifier: "Australia/Sydney")!
    static let au = Locale(identifier: "en_AU")
    static func cal() -> Calendar { TimelineModel.calendar(timeZone: sydney, locale: au) }
    static func date(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        cal().date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: mi))!
    }
    static let now = date(16, 15, 30)
    static let work = UUID()
    static let personal = UUID()
    static let names = [work: "Work", personal: "Personal"]

    static func own(_ at: Date, _ title: String, space: UUID? = nil) -> TimelineRecording {
        TimelineRecording(id: UUID(), createdAt: at, title: title, duration: 60, preview: "", spaceID: space)
    }

    static func shared(_ at: Date, _ title: String) -> SearchSharedCopy {
        let item = SharedItem(key: UUID().uuidString, ownerKey: "owner-sam", zoneName: "zone", recordingID: UUID(),
                              level: .transcript, title: title, createdAt: at, duration: 1092,
                              preview: "Sam prices the hardwood option.", newerFormat: false, isUnseen: true)
        return SearchSharedCopy(item: item, senderName: "Sam")
    }

    static let physio = own(date(16, 14, 24), "Physio appointment", space: personal)
    static let handover = own(date(15, 16, 10), "Site handover with Karan", space: work)
    static let quote = shared(date(16, 11, 5), "Quote for the deck")

    static func sections(own: [TimelineRecording], shared: [SearchSharedCopy], query: SearchTabQuery = SearchTabQuery(),
                         space: UUID? = nil) -> [TimelineSection] {
        let q = MacHomeModel.query(query, selectedSpace: space)
        // As the view does: the query's own filter on the stored recordings, here by space only.
        let mine = q.admitsOwn ? own.filter { SearchSpaces.matches(spaceID: $0.spaceID, isShared: false, selected: q.spaceIDs) } : []
        return MacHomeModel.sections(own: mine, shared: q.sharedResults(shared), query: q, selectedSpace: space,
                                     spaceNames: names, now: now, calendar: cal(), locale: au)
    }

    @Test func theSwitchersSpaceIsTheQuerysOneSpace() {
        var q = SearchTabQuery(spaceIDs: [Self.personal], whose: .mine)
        q.searchText = "knee"
        let inWork = MacHomeModel.query(q, selectedSpace: Self.work)
        #expect(inWork.spaceIDs == [Self.work])
        #expect(inWork.whose == .mine)
        #expect(inWork.searchText == "knee")
        #expect(MacHomeModel.query(q, selectedSpace: nil).spaceIDs.isEmpty)
        #expect(MacHomeModel.scope(selectedSpace: nil) == .all)
        #expect(MacHomeModel.scope(selectedSpace: Self.work) == .space(Self.work))
    }

    @Test func allShowsSharedCopiesWithSpaceNamesInTheGutter() {
        let s = Self.sections(own: [Self.physio, Self.handover], shared: [Self.quote])
        #expect(s.map(\.heading) == ["Today", "Yesterday"])
        #expect(s[0].rows.map(\.title) == ["Physio appointment", "Quote for the deck"])
        #expect(s[0].rows[0].spaceName == "Personal")
        #expect(s[0].rows[1].spaceName == nil)
        #expect(s[0].rows[1].sender?.name == "Sam")
        #expect(s[1].rows.map(\.title) == ["Site handover with Karan"])
    }

    @Test func aSpaceShowsItsOwnRecordingsAndNoSharedCopy() {
        let s = Self.sections(own: [Self.physio, Self.handover], shared: [Self.quote], space: Self.work)
        #expect(s.flatMap(\.rows).map(\.title) == ["Site handover with Karan"])
        #expect(s[0].rows[0].spaceName == nil)
    }

    @Test func whoseChoosesMineOrSharedUnderAll() {
        let mine = Self.sections(own: [Self.physio], shared: [Self.quote], query: SearchTabQuery(whose: .mine))
        #expect(mine.flatMap(\.rows).map(\.title) == ["Physio appointment"])
        let theirs = Self.sections(own: [Self.physio], shared: [Self.quote], query: SearchTabQuery(whose: .sharedWithMe))
        #expect(theirs.flatMap(\.rows).map(\.title) == ["Quote for the deck"])
    }

    /// The headings are always relative (Group by went on 2026-12-17): a recording of Thursday last week is under
    /// "Last week" with its weekday in the gutter.
    @Test func olderRecordingsFallUnderRelativeHeadings() {
        let committee = Self.own(Self.date(10, 19, 30), "Footy club committee")
        let s = Self.sections(own: [Self.physio, Self.handover, committee], shared: [Self.quote])
        #expect(s.map(\.heading) == ["Today", "Yesterday", "Last week"])
        #expect(s.map(\.count) == [2, 1, 1])
        #expect(s[0].rows[0].time == "2:24 pm")
        #expect(s[2].rows[0].time == "Thu 7:30 pm")
    }

    @Test func emptyStatesNameTheScope() {
        let all = MacHomeModel.empty(rowCount: 0, query: SearchTabQuery(), selectedSpace: nil, spaceName: nil, chips: [])
        #expect(all == .timeline(TimelineEmptyState(title: "No recordings yet",
                                                     message: "Click the record button to start. Transcribe works on this Mac, even offline.")))
        let space = MacHomeModel.empty(rowCount: 0, query: SearchTabQuery(spaceIDs: [Self.work]),
                                       selectedSpace: Self.work, spaceName: "Work", chips: [])
        #expect(space == .timeline(TimelineEmptyState(title: "Nothing in Work yet",
                                                       message: "Recordings with Work people, or made on a device Work files, land here.")))
        let whoseChip = SearchTabChip(filter: .whose(.sharedWithMe), label: "Shared with me",
                                      accessibilityLabel: "Whose, Shared with me")
        let shared = MacHomeModel.empty(rowCount: 0, query: SearchTabQuery(whose: .sharedWithMe), selectedSpace: nil,
                                        spaceName: nil, chips: [whoseChip])
        #expect(shared == .timeline(TimelineEmptyState(title: "Nothing shared with you yet", message: nil)))
        #expect(MacHomeModel.empty(rowCount: 2, query: SearchTabQuery(), selectedSpace: nil, spaceName: nil,
                                   chips: []) == nil)
    }

    @Test func aSearchWithNothingFoundNamesWhatWasSearched() {
        var q = SearchTabQuery(spaceIDs: [Self.work])
        q.searchText = "budget"
        let chips = [SearchTabChip(filter: .space(Self.work), label: "Work", accessibilityLabel: "Space, Work")]
        #expect(MacHomeModel.isSearching(q))
        #expect(!MacHomeModel.isSearching(SearchTabQuery(spaceIDs: [Self.work])))
        #expect(MacHomeModel.empty(rowCount: 0, query: q, selectedSpace: Self.work, spaceName: "Work", chips: chips)
                == .noResults("Nothing found for “budget” · Work."))
    }

    @Test func menuTitlesSayWhatIsChosen() {
        let karan = SearchTabChip(filter: .library(.person(UUID())), label: "Karan", accessibilityLabel: "Person, Karan")
        let liam = SearchTabChip(filter: .library(.person(UUID())), label: "Liam", accessibilityLabel: "Person, Liam")
        let yesterday = SearchTabChip(filter: .library(.date(.yesterday)), label: "Yesterday",
                                      accessibilityLabel: "Date, Yesterday")
        let morning = SearchTabChip(filter: .library(.timeOfDay(.morning)), label: "Morning",
                                    accessibilityLabel: "Time of day, Morning")
        let mine = SearchTabChip(filter: .whose(.mine), label: "Mine", accessibilityLabel: "Whose, Mine")
        let chips = [karan, liam, yesterday, morning, mine]
        #expect(MacHomeModel.menuTitle(.person, chips: chips) == "Karan +1")
        #expect(MacHomeModel.menuTitle(.person, chips: [karan]) == "Karan")
        #expect(MacHomeModel.menuTitle(.tag, chips: chips) == "Tag")
        #expect(MacHomeModel.menuTitle(.when, chips: chips) == "Yesterday · Morning")
        #expect(MacHomeModel.menuTitle(.whose, chips: chips) == "Mine")
        #expect(MacHomeModel.menuTitle(.whose, chips: []) == "Whose")
        #expect(MacHomeModel.menuValue(.person, chips: chips) == "Karan, Liam")
        #expect(MacHomeModel.menuValue(.tag, chips: chips) == "None")
    }

    @Test func arrowKeysMoveThroughRowsAndSkipCaptures() {
        let a = MacHomeSelectable.recording(UUID())
        let b = MacHomeSelectable.shared(key: "k", ownerKey: "o")
        let c = MacHomeSelectable.recording(UUID())
        let order = [a, b, c]
        #expect(MacHomeModel.step(from: nil, in: order, by: 1) == a)
        #expect(MacHomeModel.step(from: a, in: order, by: 1) == b)
        #expect(MacHomeModel.step(from: a, in: order, by: -1) == a)
        #expect(MacHomeModel.step(from: c, in: order, by: 1) == c)
        #expect(MacHomeModel.step(from: a, in: order, by: 1, skipping: [b]) == c)
        #expect(MacHomeModel.step(from: nil, in: [], by: 1) == nil)
    }

    @Test func orderFollowsTheSections() {
        let s = Self.sections(own: [Self.physio, Self.handover], shared: [Self.quote])
        let order = MacHomeModel.order(s)
        #expect(order.count == 3)
        #expect(order[0] == .recording(Self.physio.id))
        #expect(order[1] == .shared(key: Self.quote.item.key, ownerKey: "owner-sam"))
        #expect(order[2] == .recording(Self.handover.id))
    }

    @Test func panesHaveTheirTitles() {
        #expect(MacHomePane.allCases.map(\.title) == ["Recordings", "People"])
    }

    // MARK: Dropping rows on a space

    @Test func aDropFilesEachKnownRecordingOnceInOrder() {
        let a = UUID(), b = UUID(), gone = UUID()
        #expect(MacHomeModel.dropped([b, gone, a, b], known: [a, b]) == [b, a])
        #expect(MacHomeModel.dropped([gone], known: [a]).isEmpty)
        #expect(MacHomeModel.dropped([], known: [a]).isEmpty)
    }
}
