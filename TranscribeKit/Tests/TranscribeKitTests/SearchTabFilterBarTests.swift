import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The filter line above the iPhone Search field (2026-12-17, `search-tab.md`): a menu for every kind, always there,
/// with the Mac header's entries; what is chosen shows on the menu. Pure; the fixtures are `SearchTabModelTests`'.
@Suite("Search: the filter line's menus")
struct SearchTabFilterBarTests {
    typealias M = SearchTabModelTests

    func menus(_ q: SearchTabQuery = SearchTabQuery(), spaces: [SpaceItem] = M.spaces,
               people: [SearchTabPerson] = M.people, tags: [SearchTag] = M.tags) -> [SearchFilterMenu] {
        SearchFilterMenus.menus(query: q, spaces: spaces, people: people, tags: tags, months: M.months,
                                environment: M.env)
    }

    func menu(_ kind: SearchTabFilter.Kind, _ all: [SearchFilterMenu]) -> SearchFilterMenu? {
        all.first { $0.kind == kind }
    }

    func items(_ menu: SearchFilterMenu?) -> [SearchMenuItem] {
        if case .items(let items)? = menu?.entries { return items }
        return []
    }

    @Test func everyKindInChipOrderWithTheMacsNames() {
        let all = menus()
        #expect(all.map(\.kind) == [.space, .person, .tag, .when, .whose])
        #expect(all.map(\.title) == ["Space", "Person", "Tag", "When", "Whose"])
        #expect(all.map(\.id) == ["space", "person", "tag", "when", "whose"])
        #expect(all.allSatisfy { !$0.isActive && $0.chosenCount == 0 })
        #expect(all.allSatisfy { $0.accessibilityValue == "None" })
        #expect(all.allSatisfy { $0.valueTitle == nil && $0.valueMore == 0 && $0.valueEmoji == nil })
    }

    @Test func theEntriesAreTheMacMenusAndTheSpacesInSwitcherOrder() {
        let all = menus()
        let mac = SearchTabModel.macMenus(query: SearchTabQuery(), people: M.people, tags: M.tags, months: M.months,
                                          environment: M.env)
        #expect(items(menu(.space, all)).map(\.title) == ["Work", "Personal", "Footy club", "Renovation"])
        #expect(items(menu(.space, all)).map(\.filter) == M.spaces.map { SearchTabFilter.space($0.id) })
        #expect(items(menu(.person, all)) == mac.person)
        #expect(items(menu(.tag, all)) == mac.tag)
        #expect(items(menu(.whose, all)) == mac.whose)
        #expect(items(menu(.whose, all)).map(\.title) == ["Everything", "Mine", "Shared with me"])
        guard case .when(let pills)? = menu(.when, all)?.entries else {
            Issue.record("When holds the When pills")
            return
        }
        #expect(pills == mac.when)
        #expect(menu(.tag, all)?.showsManageTags == true)
        #expect(menu(.person, all)?.showsManageTags == false)
    }

    @Test func noSpacesLeaveSpaceOutButPersonAndTagStayWithTheirEmptyLine() {
        let all = menus(spaces: [], people: [], tags: [])
        #expect(all.map(\.kind) == [.person, .tag, .when, .whose])
        #expect(menu(.person, all)?.emptyText == "No people yet")
        #expect(menu(.tag, all)?.emptyText == "No tags yet")
        #expect(menu(.tag, all)?.showsManageTags == true)
        #expect(menu(.when, all)?.emptyText == nil)
        #expect(menus().allSatisfy { $0.emptyText == nil })
    }

    /// After the first choice every other kind is still offered: choosing never takes a menu away.
    @Test func choosingKeepsEveryKindAndMarksItsOwn() {
        var q = SearchTabQuery()
        q.toggle(.space(M.spaces[0].id))
        var all = menus(q)
        #expect(all.map(\.kind) == [.space, .person, .tag, .when, .whose])
        #expect(menu(.space, all)?.isActive == true)
        #expect(menu(.space, all)?.accessibilityValue == "Work")
        #expect(items(menu(.space, all)).map(\.isSelected) == [true, false, false, false])
        #expect(all.filter(\.isActive).map(\.kind) == [.space])

        let karan = M.people[2].person
        let sam = M.people[4].person
        q.toggle(.library(.person(karan.id)))
        q.toggle(.library(.person(sam.id)))
        q.toggle(.library(.tag(M.tags[0].id)))
        q.toggle(.library(.date(.yesterday)))
        q.toggle(.library(.timeOfDay(.morning)))
        q.toggle(.whose(.mine))
        all = menus(q)
        #expect(all.map(\.kind) == [.space, .person, .tag, .when, .whose])
        #expect(all.allSatisfy { $0.isActive })
        #expect(menu(.person, all)?.chosenCount == 2)
        #expect(menu(.person, all)?.accessibilityValue == "Karan, Sam")
        #expect(items(menu(.person, all)).filter(\.isSelected).map(\.title) == ["Karan", "Sam"])
        #expect(menu(.tag, all)?.chosenCount == 1)
        #expect(menu(.when, all)?.chosenCount == 2)
        #expect(menu(.whose, all)?.chosenCount == 1)
        #expect(menu(.whose, all)?.accessibilityValue == "Mine")
        #expect(items(menu(.whose, all)).map(\.isSelected) == [false, true, false])
    }

    /// The kind buttons read what is chosen: one name, the first and how many more, When's parts joined, a tag's
    /// emoji apart as the icon.
    @Test func theButtonsReadWhatIsChosen() {
        var q = SearchTabQuery()
        q.toggle(.space(M.spaces[0].id))
        q.toggle(.library(.person(M.people[2].person.id)))
        q.toggle(.library(.tag(M.tags[0].id)))
        q.toggle(.library(.date(.yesterday)))
        q.toggle(.whose(.mine))
        var all = menus(q)
        #expect(menu(.space, all)?.valueTitle == "Work")
        #expect(menu(.person, all)?.valueTitle == "Karan")
        #expect(menu(.tag, all)?.valueTitle == "Clients")
        #expect(menu(.tag, all)?.valueEmoji == "🤝")
        #expect(menu(.when, all)?.valueTitle == "Yesterday")
        #expect(menu(.whose, all)?.valueTitle == "Mine")
        #expect(all.filter { $0.kind != .tag }.allSatisfy { $0.valueEmoji == nil })
        #expect(all.allSatisfy { $0.valueMore == 0 })

        q.toggle(.library(.person(M.people[4].person.id)))
        q.toggle(.library(.timeOfDay(.morning)))
        all = menus(q)
        #expect(menu(.person, all)?.valueTitle == "Karan")
        #expect(menu(.person, all)?.valueMore == 1)
        #expect(menu(.when, all)?.valueMore == 0)
        #expect(menu(.when, all)?.valueTitle == "Yesterday · Morning")

        q.toggle(.library(.tag(M.tags[0].id)))
        #expect(menu(.tag, menus(q))?.valueTitle == nil)
        #expect(menu(.tag, menus(q))?.valueEmoji == nil)
    }

    @Test func aTagNamedOnlyByItsEmojiReadsOnlyItsEmoji() {
        let onlyEmoji = SearchTag(id: UUID(), emoji: "🎸", title: "", recordingCount: 1)
        let tags = M.tags + [onlyEmoji]
        var q = SearchTabQuery()
        q.toggle(.library(.tag(onlyEmoji.id)))
        #expect(menu(.tag, menus(q, tags: tags))?.valueTitle == "")
        #expect(menu(.tag, menus(q, tags: tags))?.valueEmoji == "🎸")
    }

    /// A menu entry is the same toggle as the pill or chip: choosing it twice takes it off; Whose → Everything clears.
    @Test func entriesToggleTheQuery() {
        var q = SearchTabQuery()
        let work = items(menu(.space, menus(q)))[0]
        q.toggle(work.filter)
        #expect(q.spaceIDs == [M.spaces[0].id])
        q.toggle(items(menu(.space, menus(q)))[0].filter)
        #expect(q.spaceIDs.isEmpty)

        q.toggle(items(menu(.whose, menus(q)))[2].filter)
        #expect(q.whose == .sharedWithMe)
        q.toggle(items(menu(.whose, menus(q)))[0].filter)
        #expect(q.whose == .all)
    }
}
