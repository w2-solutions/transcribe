import Foundation
import TranscribeCore

// The line of filter kinds above the iPhone Search field (2026-12-17, Liam: "difficult to know other filter options
// after you select the first one … like it is for the mac app"; `search-tab.md`). Before this, the iPhone offered its
// pills only until the first chip was on; after that only the field's suggestions added one. Now the chosen filters
// stay as chips and every kind the search knows stays beside them as a menu, the Mac header's Person ▾, Tag ▾, When ▾
// and Whose ▾ with the iPhone's Space ▾ first. The entries are the Mac's (`SearchTabModel.macMenus`) and the spaces in
// switcher order; choosing one is `SearchTabQuery.toggle`. Pure.

/// One kind's menu in the filter line: "Space ▾", "Person ▾", "Tag ▾", "When ▾", "Whose ▾".
public struct SearchFilterMenu: Identifiable, Equatable, Sendable {
    public enum Entries: Equatable, Sendable {
        /// Toggles, one per space, person, tag or Whose choice (Whose is a choice of one).
        case items([SearchMenuItem])
        /// The When pills as menu entries: Today, Yesterday, Last 7 days, Last 30 days, Month ▸, Time of day ▸,
        /// Custom range… (`SearchTabModel.whenPills`, as the Mac's When ▾).
        case when([SearchPill])
    }

    public var kind: SearchTabFilter.Kind
    /// "Space", "Person", "Tag", "When", "Whose" (the Mac's menu names; Space is the iPhone's own).
    public var title: String
    public var entries: Entries
    /// How many of this kind's filters are on (Whose: 0 or 1; When: a date and a time of day make 2).
    public var chosenCount: Int
    /// VoiceOver's value: what is chosen ("Karan, Liam"), or "None" (`MacHomeModel.menuValue`).
    public var accessibilityValue: String
    /// The line shown in an empty menu: "No people yet", "No tags yet".
    public var emptyText: String?
    /// "Manage tags…" at the end of the menu (Tag only).
    public var showsManageTags: Bool

    public var id: String { kind.rawValue }
    /// Something of this kind is chosen: the menu is drawn selected (VoiceOver: label `title`, value
    /// `accessibilityValue`, as the Mac's menus).
    public var isActive: Bool { chosenCount > 0 }

    public init(kind: SearchTabFilter.Kind, title: String, entries: Entries, chosenCount: Int,
                accessibilityValue: String, emptyText: String? = nil, showsManageTags: Bool = false) {
        self.kind = kind; self.title = title; self.entries = entries; self.chosenCount = chosenCount
        self.accessibilityValue = accessibilityValue; self.emptyText = emptyText; self.showsManageTags = showsManageTags
    }
}

public enum SearchFilterMenus {
    /// "Space ▾"'s name (the iPhone's; the Mac has no Spaces menu: its switcher chooses the space).
    public static let spaceTitle = "Space"

    /// Every kind's menu, in chip order: Space (only when there are spaces), Person, Tag, When and Whose. Person and
    /// Tag always show, with "No people yet" or "No tags yet" when empty, so the line keeps its shape.
    /// - Parameters:
    ///   - spaces: the spaces in switcher order (`Spaces.items`).
    ///   - people: every saved voice (`SearchTabModel.people`), in any order (People's order is applied).
    ///   - tags: tags of kind tag only.
    ///   - months: the named months holding a recording, newest first.
    public static func menus(query: SearchTabQuery, spaces: [SpaceItem], people: [SearchTabPerson], tags: [SearchTag],
                             months: [DateRangeFilter],
                             environment: SearchEnvironment = .current) -> [SearchFilterMenu] {
        let mac = SearchTabModel.macMenus(query: query, people: people, tags: tags, months: months,
                                          environment: environment)
        let chips = query.chips(spaces: spaces, people: people.map(\.person), tags: tags, environment: environment)
        func value(_ kind: SearchTabFilter.Kind) -> String { MacHomeModel.menuValue(kind, chips: chips) }

        var out: [SearchFilterMenu] = []
        if !spaces.isEmpty {
            let items = spaces.map { space -> SearchMenuItem in
                let f = SearchTabFilter.space(space.id)
                return SearchMenuItem(id: f.id, title: space.name, filter: f, isSelected: query.contains(f),
                                      accessibilityLabel: space.name)
            }
            out.append(SearchFilterMenu(kind: .space, title: spaceTitle, entries: .items(items),
                                        chosenCount: query.spaceIDs.count, accessibilityValue: value(.space)))
        }
        out.append(SearchFilterMenu(kind: .person, title: SearchTabCopy.person, entries: .items(mac.person),
                                    chosenCount: query.library.personIDs.count, accessibilityValue: value(.person),
                                    emptyText: mac.person.isEmpty ? SearchTabCopy.noPeople : nil))
        out.append(SearchFilterMenu(kind: .tag, title: SearchTabCopy.tag, entries: .items(mac.tag),
                                    chosenCount: query.library.selectedTagIDs.count, accessibilityValue: value(.tag),
                                    emptyText: mac.tag.isEmpty ? SearchTabCopy.noTags : nil, showsManageTags: true))
        let whenCount = (query.library.dateRange == nil ? 0 : 1) + (query.library.timeOfDay == nil ? 0 : 1)
        out.append(SearchFilterMenu(kind: .when, title: SearchTabCopy.when, entries: .when(mac.when),
                                    chosenCount: whenCount, accessibilityValue: value(.when)))
        out.append(SearchFilterMenu(kind: .whose, title: SearchTabCopy.whose, entries: .items(mac.whose),
                                    chosenCount: query.whose == .all ? 0 : 1, accessibilityValue: value(.whose)))
        return out
    }
}
