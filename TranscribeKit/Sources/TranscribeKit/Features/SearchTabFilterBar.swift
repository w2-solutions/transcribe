import Foundation
import TranscribeCore

// The line of filter kinds above the iPhone Search field (2026-12-17, Liam: "difficult to know other filter options
// after you select the first one … like it is for the mac app"; `search-tab.md`). Before this, the iPhone offered its
// pills only until the first chip was on; after that only the field's suggestions added one. Now the chosen filters
// stay as chips and every kind the search knows stays beside them as a menu, the Mac header's Person ▾, Tag ▾, When ▾
// and Whose ▾ with the iPhone's Space ▾ first. The entries are the Mac's (`SearchTabModel.macMenus`) and the spaces in
// switcher order; choosing one is `SearchTabQuery.toggle`. Since the second pass the same day (Liam: "like it is for
// the mac app") the kinds sit on a row of their own that fits an iPhone 15 without scrolling, each reading what is
// chosen (`valueTitle`), with the chips on a row under them. Pure.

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
    /// What the kind's button reads once something is chosen (2026-12-17, the two-row line): the first chosen
    /// ("Karan", "Work", "Mine"; a tag without its emoji, which `valueEmoji` carries: "Clients"; When's parts joined:
    /// "Yesterday · Morning"); nil while nothing is chosen (the button reads `title`). The button truncates it and
    /// keeps `valueMore` whole.
    public var valueTitle: String?
    /// How many more of the kind are chosen beyond the first ("+1" on the button); 0 for When and Whose.
    public var valueMore: Int
    /// The first chosen tag's emoji, drawn as the Tag button's icon (Tag only; nil otherwise).
    public var valueEmoji: String?

    public var id: String { kind.rawValue }
    /// Something of this kind is chosen: the menu is drawn selected (VoiceOver: label `title`, value
    /// `accessibilityValue`, as the Mac's menus).
    public var isActive: Bool { chosenCount > 0 }

    public init(kind: SearchTabFilter.Kind, title: String, entries: Entries, chosenCount: Int,
                accessibilityValue: String, emptyText: String? = nil, showsManageTags: Bool = false,
                valueTitle: String? = nil, valueMore: Int = 0, valueEmoji: String? = nil) {
        self.kind = kind; self.title = title; self.entries = entries; self.chosenCount = chosenCount
        self.accessibilityValue = accessibilityValue; self.emptyText = emptyText; self.showsManageTags = showsManageTags
        self.valueTitle = valueTitle; self.valueMore = valueMore; self.valueEmoji = valueEmoji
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
    ///   - senders: the people who share recordings with this account (`SearchSender.make`), listed in Person after
    ///     the voices.
    public static func menus(query: SearchTabQuery, spaces: [SpaceItem], people: [SearchTabPerson], tags: [SearchTag],
                             months: [DateRangeFilter], senders: [SearchSender] = [],
                             environment: SearchEnvironment = .current) -> [SearchFilterMenu] {
        let mac = SearchTabModel.macMenus(query: query, people: people, tags: tags, months: months, senders: senders,
                                          environment: environment)
        let chips = query.chips(spaces: spaces, people: people.map(\.person), tags: tags, senders: senders,
                                environment: environment)
        func value(_ kind: SearchTabFilter.Kind) -> String { MacHomeModel.menuValue(kind, chips: chips) }
        func shown(_ kind: SearchTabFilter.Kind) -> (title: String?, more: Int, emoji: String?) {
            SearchFilterMenus.valueTitle(kind, chips: chips)
        }

        var out: [SearchFilterMenu] = []
        if !spaces.isEmpty {
            let items = spaces.map { space -> SearchMenuItem in
                let f = SearchTabFilter.space(space.id)
                return SearchMenuItem(id: f.id, title: space.name, filter: f, isSelected: query.contains(f),
                                      accessibilityLabel: space.name)
            }
            out.append(SearchFilterMenu(kind: .space, title: spaceTitle, entries: .items(items),
                                        chosenCount: query.spaceIDs.count, accessibilityValue: value(.space),
                                        valueTitle: shown(.space).title, valueMore: shown(.space).more))
        }
        out.append(SearchFilterMenu(kind: .person, title: SearchTabCopy.person, entries: .items(mac.person),
                                    chosenCount: query.library.personIDs.count + query.senderKeys.count,
                                    accessibilityValue: value(.person),
                                    emptyText: mac.person.isEmpty ? SearchTabCopy.noPeople : nil,
                                    valueTitle: shown(.person).title, valueMore: shown(.person).more))
        out.append(SearchFilterMenu(kind: .tag, title: SearchTabCopy.tag, entries: .items(mac.tag),
                                    chosenCount: query.library.selectedTagIDs.count, accessibilityValue: value(.tag),
                                    emptyText: mac.tag.isEmpty ? SearchTabCopy.noTags : nil, showsManageTags: true,
                                    valueTitle: shown(.tag).title, valueMore: shown(.tag).more,
                                    valueEmoji: shown(.tag).emoji))
        let whenCount = (query.library.dateRange == nil ? 0 : 1) + (query.library.timeOfDay == nil ? 0 : 1)
        out.append(SearchFilterMenu(kind: .when, title: SearchTabCopy.when, entries: .when(mac.when),
                                    chosenCount: whenCount, accessibilityValue: value(.when),
                                    valueTitle: shown(.when).title, valueMore: shown(.when).more))
        out.append(SearchFilterMenu(kind: .whose, title: SearchTabCopy.whose, entries: .items(mac.whose),
                                    chosenCount: query.whose == .all ? 0 : 1, accessibilityValue: value(.whose),
                                    valueTitle: shown(.whose).title, valueMore: shown(.whose).more))
        return out
    }

    /// A kind button's words once something of the kind is chosen: the first chosen ("Karan") and how many more (1),
    /// When's date and time joined ("Yesterday · Morning", 0 more); a tag's emoji apart, as the button's icon
    /// ("Clients" and "🤝"; a tag named only by its emoji reads ""). Nil, 0, nil while nothing of the kind is chosen.
    static func valueTitle(_ kind: SearchTabFilter.Kind,
                           chips: [SearchTabChip]) -> (title: String?, more: Int, emoji: String?) {
        let mine = chips.filter { $0.kind == kind }
        guard let first = mine.first else { return (nil, 0, nil) }
        if kind == .when { return (mine.map(\.label).joined(separator: " · "), 0, nil) }
        var lead = first.label
        var emoji: String?
        if kind == .tag, let e = first.emoji, !e.isEmpty {
            emoji = e
            if lead == e { lead = "" } else if lead.hasPrefix(e + " ") { lead = String(lead.dropFirst(e.count + 1)) }
        }
        return (lead, mine.count - 1, emoji)
    }
}
