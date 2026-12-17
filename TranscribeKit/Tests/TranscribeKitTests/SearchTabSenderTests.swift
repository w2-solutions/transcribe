import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Search by sender (2026-12-17, Liam: People → Shared with you → a name shows "just their recordings" in Search with
/// the filter applied; `search-tab.md` "Shared by one sender"): `SearchTabFilter.sender` keeps only that sender's
/// shared copies, drawn as a person's chip with their name, listed in Person ▾ after the voices, cleared like any chip.
/// Pure: the fixtures are `SearchTabQueryTests`' and `SearchTabModelTests`'.
@Suite("Search: shared by one sender")
struct SearchTabSenderTests {
    typealias Q = SearchTabQueryTests
    typealias M = SearchTabModelTests

    static let sam = SearchSender(ownerKey: "owner-sam", name: "Sam", slot: 1)
    static let priya = SearchSender(ownerKey: "owner-priya", name: "Priya")

    /// Sam's two copies and Priya's one, each with its own owner key.
    static func copy(_ key: String, owner: String, sender: String, at date: Date) -> SearchSharedCopy {
        let item = SharedItem(key: key, ownerKey: owner, zoneName: "Share-1", recordingID: UUID(), level: .transcript,
                              title: key, createdAt: date, duration: 60, preview: "", newerFormat: false,
                              isUnseen: false)
        return SearchSharedCopy(item: item, senderName: sender, transcriptText: "hardwood for the deck")
    }

    static var copies: [SearchSharedCopy] {
        [
            copy("sam-a", owner: sam.ownerKey, sender: "Sam", at: Q.date(2026, 12, 1, 9, 5)),
            copy("priya-a", owner: priya.ownerKey, sender: "Priya", at: Q.date(2026, 11, 30, 15, 0)),
            copy("sam-b", owner: sam.ownerKey, sender: "Sam", at: Q.date(2026, 11, 20, 14, 0)),
        ]
    }

    static let own = [
        TimelineRecording(id: UUID(), createdAt: Q.date(2026, 12, 1, 9, 30), title: "Standup", duration: 600,
                          preview: ""),
    ]

    func keys(_ q: SearchTabQuery) -> [String] {
        q.sharedResults(Self.copies, environment: Q.env).map(\.item.key)
    }

    // MARK: Matching

    @Test func aSenderKeepsOnlyTheirCopiesAndNoneOfMine() {
        let q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        #expect(q.senderKeys == [Self.sam.ownerKey])
        #expect(q.hasFilterChips)
        #expect(q.isNarrowing)
        #expect(!q.admitsOwn, "a sender leaves the user's own recordings out")
        #expect(q.admitsShared)
        #expect(keys(q) == ["sam-a", "sam-b"])
        let items = q.items(own: Self.own, shared: Self.copies)
        #expect(items.map(\.title) == ["sam-a", "sam-b"])
        #expect(items.allSatisfy { $0.isShared })
        // `items` applies the sender too, for a caller that passes unfiltered copies.
        #expect(q.items(own: Self.own, shared: Self.copies).count == 2)
    }

    @Test func twoSendersMeanEitherOfThem() {
        var q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        q.toggle(.sender(Self.priya.ownerKey))
        #expect(keys(q) == ["sam-a", "priya-a", "sam-b"])
        q.toggle(.sender(Self.sam.ownerKey))
        #expect(keys(q) == ["priya-a"])
    }

    @Test func aSenderCombinesWithTheKeywordWhenAndWhose() {
        var q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        q.searchText = "hardwood"
        #expect(keys(q) == ["sam-a", "sam-b"])
        q.searchText = "nothing like this"
        #expect(keys(q).isEmpty)
        q.searchText = ""
        q.add(.library(.date(.today)))
        #expect(keys(q) == ["sam-a"])
        q.remove(.library(.date(.today)))
        q.add(.whose(.mine))
        #expect(keys(q).isEmpty, "Mine and a sender together find nothing")
        #expect(q.items(own: Self.own, shared: Self.copies).isEmpty)
    }

    @Test func aVoiceAndASenderTogetherFindNothing() {
        var q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        q.add(.library(.person(UUID())))
        #expect(!q.admitsOwn)
        #expect(!q.admitsShared, "a copy names no voice of the user's")
        #expect(keys(q).isEmpty)
    }

    @Test func noSenderChosenKeepsEveryCopy() {
        let q = SearchTabQuery()
        #expect(q.senderKeys.isEmpty)
        #expect(q.admits(sender: "anyone"))
        #expect(keys(q) == ["sam-a", "priya-a", "sam-b"])
        #expect(q.admitsOwn)
    }

    // MARK: The filter and its chip

    @Test func theFilterIsAPersonKindWithItsOwnID() {
        let f = SearchTabFilter.sender("owner-sam")
        #expect(f.kind == .person)
        #expect(f.id == "sender.owner-sam")
        var q = SearchTabQuery()
        #expect(!q.contains(f))
        q.toggle(f)
        #expect(q.contains(f))
        q.toggle(f)
        #expect(!q.contains(f))
        #expect(q == SearchTabQuery())
    }

    @Test func theChipIsDrawnAsAPersonWithTheSendersName() {
        let q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        let chips = q.chips(spaces: [], people: [], tags: [], senders: [Self.priya, Self.sam], environment: Q.env)
        #expect(chips.count == 1)
        #expect(chips[0].label == "Sam")
        #expect(chips[0].accessibilityLabel == "Shared by, Sam")
        #expect(chips[0].removeAccessibilityLabel == "Remove Sam")
        #expect(chips[0].slot == 1)
        #expect(chips[0].kind == .person)
        #expect(chips[0].filter == .sender(Self.sam.ownerKey))
        #expect(chips[0].id == "sender.owner-sam")
    }

    @Test func senderChipsFollowThePeopleAndComeBeforeTags() {
        var q = SearchTabQuery(spaceIDs: [Q.work.id], whose: .sharedWithMe)
        q.add(.library(.tag(Q.clients.id)))
        q.add(.library(.person(Q.karan.id)))
        q.add(.sender(Self.sam.ownerKey))
        q.add(.sender(Self.priya.ownerKey))
        let chips = q.chips(spaces: [Q.work], people: [Q.karan], tags: [Q.clients],
                            senders: [Self.priya, Self.sam], environment: Q.env)
        #expect(chips.map(\.label) == ["Work", "Karan", "Priya", "Sam", "💼 Clients", "Shared with me"])
    }

    @Test func anUnknownSenderStillHasARemovableChip() {
        var q = SearchTabQuery.only(.sender("gone"))
        let chips = q.chips(spaces: [], people: [], tags: [], environment: Q.env)
        #expect(chips.map(\.label) == ["Someone"])
        #expect(q.removeLastChip(spaces: [], people: [], tags: []) == .sender("gone"))
        #expect(q.senderKeys.isEmpty)
    }

    @Test func theMenuValueAndTitleReadTheSender() {
        var q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        var chips = q.chips(spaces: [], people: [], tags: [], senders: [Self.sam], environment: Q.env)
        #expect(MacHomeModel.menuTitle(.person, chips: chips) == "Sam")
        #expect(MacHomeModel.menuValue(.person, chips: chips) == "Sam")
        q.add(.library(.person(Q.karan.id)))
        chips = q.chips(spaces: [], people: [Q.karan], tags: [], senders: [Self.sam], environment: Q.env)
        #expect(MacHomeModel.menuTitle(.person, chips: chips) == "Karan +1")
    }

    // MARK: Clearing

    @Test func clearAllAndOnlyTakeTheSendersOff() {
        var q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        q.add(.whose(.sharedWithMe))
        q.searchText = "deck"
        q.clearAll()
        #expect(q.senderKeys.isEmpty)
        #expect(!q.hasFilterChips)
        #expect(q.searchText.isEmpty)

        var busy = SearchTabQuery(spaceIDs: [Q.work.id], whose: .mine)
        busy.add(.library(.tag(Q.clients.id)))
        busy.searchText = "budget"
        busy = .only(.sender(Self.priya.ownerKey))
        #expect(busy == SearchTabQuery(senderKeys: [Self.priya.ownerKey]))
        #expect(SearchTabQuery.only(.library(.person(Q.karan.id))) == SearchTabQuery(library: LibraryQuery(personIDs: [Q.karan.id])))
    }

    @Test func prunedDropsSendersNoLongerSharingOnlyWhenAsked() {
        var q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        q.add(.sender(Self.priya.ownerKey))
        #expect(q.pruned(spaceIDs: [], personIDs: [], tagIDs: []).senderKeys.count == 2)
        #expect(q.pruned(spaceIDs: [], personIDs: [], tagIDs: [], senderKeys: [Self.priya.ownerKey]).senderKeys
                    == [Self.priya.ownerKey])
    }

    @Test func noResultsForASenderAloneSaysNothingSharedYet() {
        let sam = SearchTabChip(filter: .sender(Self.sam.ownerKey), label: "Sam", accessibilityLabel: "Shared by, Sam")
        #expect(SearchTabCopy.noResults(keyword: "", chips: [sam]) == "Nothing shared by Sam yet.")
        #expect(SearchTabCopy.noResults(keyword: "deck", chips: [sam]) == "Nothing found for “deck” · Sam.")
    }

    @Test func theMacHomeSearchesWithASenderAndSaysWhoseCopiesAreMissing() {
        let q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        #expect(MacHomeModel.isSearching(q))
        let chips = q.chips(spaces: [], people: [], tags: [], senders: [Self.sam], environment: Q.env)
        let empty = MacHomeModel.empty(rowCount: 0, query: q, selectedSpace: nil, spaceName: nil, chips: chips)
        #expect(empty == .noResults("Nothing shared by Sam yet."))
        var shared = q
        shared.add(.whose(.sharedWithMe))
        let both = shared.chips(spaces: [], people: [], tags: [], senders: [Self.sam], environment: Q.env)
        #expect(MacHomeModel.empty(rowCount: 0, query: shared, selectedSpace: nil, spaceName: nil, chips: both)
                    == .noResults("Nothing found for Sam · Shared with me."))
    }

    // MARK: Person ▾

    @Test func personMenuListsTheSendersAfterTheVoices() {
        let q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        let mac = SearchTabModel.macMenus(query: q, people: M.people, tags: M.tags, months: M.months,
                                          senders: [Self.priya, Self.sam], environment: M.env)
        let voices = mac.person.prefix(M.people.count)
        #expect(voices.allSatisfy { if case .library(.person) = $0.filter { true } else { false } })
        #expect(voices.allSatisfy { !$0.startsGroup })
        let senders = Array(mac.person.dropFirst(M.people.count))
        #expect(senders.map(\.title) == ["Shared by Priya", "Shared by Sam"])
        #expect(senders.map(\.filter) == [.sender(Self.priya.ownerKey), .sender(Self.sam.ownerKey)])
        #expect(senders.map(\.isSelected) == [false, true])
        #expect(senders.map(\.startsGroup) == [true, false])
        #expect(senders.map(\.slot) == [nil, 1])

        let alone = SearchTabModel.macMenus(query: q, people: [], tags: [], months: [], senders: [Self.sam],
                                            environment: M.env)
        #expect(alone.person.map(\.startsGroup) == [false], "no divider with no voices before")
    }

    @Test func theFilterLinesPersonMenuCountsAndReadsTheSender() {
        let q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        let all = SearchFilterMenus.menus(query: q, spaces: M.spaces, people: M.people, tags: M.tags,
                                          months: M.months, senders: [Self.priya, Self.sam], environment: M.env)
        let person = all.first { $0.kind == .person }
        #expect(person?.chosenCount == 1)
        #expect(person?.isActive == true)
        #expect(person?.valueTitle == "Sam")
        #expect(person?.accessibilityValue == "Sam")
        #expect(all.filter(\.isActive).map(\.kind) == [.person])
        let noSenders = SearchFilterMenus.menus(query: SearchTabQuery(), spaces: [], people: [], tags: [],
                                                months: [], environment: M.env)
        #expect(noSenders.first { $0.kind == .person }?.emptyText == "No people yet")
    }

    // MARK: Senders from Shared with me

    @Test func sendersAreMadeFromTheSectionsInTheirOrder() {
        let sections = [
            SharedSection(ownerKey: "owner-priya", name: "Priya", zoneNames: ["Share-1"], items: []),
            SharedSection(ownerKey: "owner-sam", name: "Sam", zoneNames: ["Share-2"], items: []),
            SharedSection(ownerKey: "owner-x", name: "  ", zoneNames: ["Share-3"], items: []),
        ]
        let senders = SearchSender.make(sections, slots: ["owner-sam": 1])
        #expect(senders.map(\.ownerKey) == ["owner-priya", "owner-sam", "owner-x"])
        #expect(senders.map(\.slot) == [nil, 1, nil])
        #expect(senders.map(\.shownName) == ["Priya", "Sam", "Someone"])
        #expect(senders.map(\.id) == ["owner-priya", "owner-sam", "owner-x"])
    }

    @Test func searchShowsResultsForASenderEvenWhenItOpenedInASpace() {
        let q = SearchTabQuery.only(.sender(Self.sam.ownerKey))
        #expect(SearchTabScreen.showsResults(q, keyword: "", opening: SearchTabOpening(spaceID: Q.work.id)))
        #expect(SearchTabScreen.showsResults(q, keyword: "", opening: SearchTabOpening(spaceID: nil)))
    }
}
