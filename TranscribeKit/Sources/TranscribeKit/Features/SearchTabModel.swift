import Foundation
import SwiftData
import TranscribeCore

// What Search offers before typing (redesign of 2026-12-16, `home-timeline.md` "Search"; board A2-iPhone-Search), and
// the Mac header's Person ▾, Tag ▾, When ▾ and Whose ▾ menus (board A2-Mac), from one model: sections of pills in board
// order (Spaces, People, Tags, When, Whose), each pill on or off by the query, each adding or removing one chip
// (`SearchTabQuery.toggle`). Pure, apart from the `@MainActor` helpers that read the store's models into plain values.

/// A saved voice as Search's People section orders it.
public struct SearchTabPerson: Equatable, Sendable {
    public var person: SearchPerson
    /// Recordings the person is named or auto-labelled in during the last 30 days (`DateRangeFilter.last30Days`).
    public var recentCount: Int
    /// The newest recording they are named or auto-labelled in.
    public var lastRecordedAt: Date?

    public init(person: SearchPerson, recentCount: Int = 0, lastRecordedAt: Date? = nil) {
        self.person = person; self.recentCount = recentCount; self.lastRecordedAt = lastRecordedAt
    }
}

/// One item of a menu (a pill's ▾ menu on the iPhone, or one of the Mac header's menus).
public struct SearchMenuItem: Identifiable, Equatable, Sendable {
    /// The filter's id ("person.<uuid>", "date.thisMonth", "time.morning", "whose.mine").
    public var id: String
    /// "Karan", "This month", "November 2026", "Morning", "Shared with me".
    public var title: String
    /// A second line or trailing detail: a time of day's hours ("5:00–12:00").
    public var detail: String?
    /// What choosing it does: `SearchTabQuery.toggle(filter)`.
    public var filter: SearchTabFilter
    /// Shown with a checkmark.
    public var isSelected: Bool
    public var accessibilityLabel: String
    /// A person's colour slot.
    public var slot: Int?
    /// A tag's emoji.
    public var emoji: String?
    /// A divider goes before it (the named months after This year).
    public var startsGroup: Bool

    public init(id: String, title: String, detail: String? = nil, filter: SearchTabFilter, isSelected: Bool,
                accessibilityLabel: String, slot: Int? = nil, emoji: String? = nil, startsGroup: Bool = false) {
        self.id = id; self.title = title; self.detail = detail; self.filter = filter; self.isSelected = isSelected
        self.accessibilityLabel = accessibilityLabel; self.slot = slot; self.emoji = emoji; self.startsGroup = startsGroup
    }
}

/// A tappable pill of a section.
public struct SearchPill: Identifiable, Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Adds or removes this filter (`SearchTabQuery.toggle`).
        case toggle(SearchTabFilter)
        /// Opens a menu ("Month ▾", "Time of day ▾"): its items toggle.
        case menu([SearchMenuItem])
        /// Opens the custom range picker ("Custom range…").
        case customRange
    }

    /// "space.<uuid>", "person.<uuid>", "tag.<uuid>", "date.today", "month", "time", "custom", "whose.mine".
    public var id: String
    /// "Work", "Karan", "Clients", "Today", "Month", "Nov 2026", "Time of day", "Morning", "Custom range…", "Mine".
    public var title: String
    public var action: Action
    /// On: drawn selected (accent).
    public var isSelected: Bool
    public var accessibilityLabel: String
    /// A person's colour slot (the pill's disc).
    public var slot: Int?
    /// A tag's emoji.
    public var emoji: String?

    /// Draws a trailing ▾.
    public var isMenu: Bool {
        if case .menu = action { return true }
        return false
    }

    public init(id: String, title: String, action: Action, isSelected: Bool, accessibilityLabel: String,
                slot: Int? = nil, emoji: String? = nil) {
        self.id = id; self.title = title; self.action = action; self.isSelected = isSelected
        self.accessibilityLabel = accessibilityLabel; self.slot = slot; self.emoji = emoji
    }
}

/// One section of Search before typing.
public struct SearchTabSection: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case spaces, people, tags, when, whose
    }

    public var kind: Kind
    /// "Spaces", "People", "Tags", "When", "From".
    public var title: String
    public var pills: [SearchPill]
    /// People beyond the first few, behind a "More" pill (empty: no More).
    public var more: [SearchPill]
    /// "Manage tags…" at the right of the heading (Tags only).
    public var showsManageTags: Bool
    /// The line shown when there are no pills ("No tags yet").
    public var emptyText: String?

    public var id: String { kind.rawValue }

    public init(kind: Kind, title: String, pills: [SearchPill], more: [SearchPill] = [], showsManageTags: Bool = false,
                emptyText: String? = nil) {
        self.kind = kind; self.title = title; self.pills = pills; self.more = more
        self.showsManageTags = showsManageTags; self.emptyText = emptyText
    }
}

/// The Mac header's four menus (A2-Mac; ids `mac.home.menu.person|tag|when|whose`).
public struct SearchTabMacMenus: Equatable, Sendable {
    /// Every saved person, in People's order (the user last), then the people who share recordings with this account
    /// ("Shared by Sam", by name; the first after a divider when voices come before). Empty: show "No people yet".
    public var person: [SearchMenuItem]
    /// Every tag of kind tag, in display order; the view adds a divider and "Manage Tags…" after them. Empty: show
    /// "No tags yet".
    public var tag: [SearchMenuItem]
    /// The When section's pills as menu entries: Today, Yesterday, Last 7 days, Last 30 days, Month ▸, Time of day ▸,
    /// then a divider and Custom range….
    public var when: [SearchPill]
    /// Everything, Mine, Shared with me: a choice of one.
    public var whose: [SearchMenuItem]
}

public enum SearchTabModel {
    /// People shown before "More".
    public static let peopleLimit = 5
    /// The When section's first four pills.
    public static let mainPresets: [DateRangeFilter] = [.today, .yesterday, .last7Days, .last30Days]
    /// The Month ▾ menu's first items, before the named months.
    public static let monthPresets: [DateRangeFilter] = [.thisMonth, .lastMonth, .thisYear]

    /// The sections in board order. Spaces and People are left out when there are none; Tags, When and Whose always
    /// show (Tags with "Manage tags…" and, with no tags, "No tags yet").
    /// - Parameters:
    ///   - spaces: the spaces in switcher order (`Spaces.items`).
    ///   - people: every saved voice (`people(_:environment:)`), in any order.
    ///   - tags: tags of kind tag only (`tags(_:recordings:)`).
    ///   - months: the named months holding a recording (`SearchMenus.months`), newest first.
    public static func sections(query: SearchTabQuery, spaces: [SpaceItem], people: [SearchTabPerson],
                                tags: [SearchTag], months: [DateRangeFilter],
                                environment: SearchEnvironment = .current,
                                peopleLimit: Int = SearchTabModel.peopleLimit) -> [SearchTabSection] {
        var out: [SearchTabSection] = []
        if !spaces.isEmpty {
            out.append(SearchTabSection(kind: .spaces, title: SearchTabCopy.spaces,
                                        pills: spaces.map { spacePill($0, query: query) }))
        }
        let personPills = orderedPeople(people).map { personPill($0.person, query: query) }
        if !personPills.isEmpty {
            let limit = max(0, peopleLimit)
            out.append(SearchTabSection(kind: .people, title: SearchTabCopy.people,
                                        pills: Array(personPills.prefix(limit)),
                                        more: Array(personPills.dropFirst(limit))))
        }
        out.append(SearchTabSection(kind: .tags, title: SearchTabCopy.tags, pills: tags.map { tagPill($0, query: query) },
                                    showsManageTags: true, emptyText: tags.isEmpty ? SearchTabCopy.noTags : nil))
        out.append(SearchTabSection(kind: .when, title: SearchTabCopy.when,
                                    pills: whenPills(query: query, months: months, environment: environment)))
        out.append(SearchTabSection(kind: .whose, title: SearchTabCopy.whose,
                                    pills: WhoseFilter.searchPills.map { whosePill($0, query: query) }))
        return out
    }

    /// The Mac header's menus from the same lists. `senders` (Shared with me's, by name) follow the voices in Person.
    public static func macMenus(query: SearchTabQuery, people: [SearchTabPerson], tags: [SearchTag],
                                months: [DateRangeFilter], senders: [SearchSender] = [],
                                environment: SearchEnvironment = .current) -> SearchTabMacMenus {
        var person = orderedPeople(people).map { p -> SearchMenuItem in
            let f = SearchTabFilter.library(.person(p.person.id))
            return SearchMenuItem(id: f.id, title: p.person.name, filter: f, isSelected: query.contains(f),
                                  accessibilityLabel: p.person.name, slot: p.person.slot)
        }
        person += senderItems(senders, query: query, afterVoices: !person.isEmpty)
        let tag = tags.map { t -> SearchMenuItem in
            let f = SearchTabFilter.library(.tag(t.id))
            return SearchMenuItem(id: f.id, title: t.title.isEmpty ? t.emoji : t.title, filter: f,
                                  isSelected: query.contains(f), accessibilityLabel: t.title.isEmpty ? t.emoji : t.title,
                                  emoji: t.emoji)
        }
        let whose = WhoseFilter.menuChoices.map { w -> SearchMenuItem in
            SearchMenuItem(id: "whose.\(w.slug)", title: w.title, filter: .whose(w), isSelected: query.whose == w,
                           accessibilityLabel: w.title)
        }
        return SearchTabMacMenus(person: person, tag: tag,
                                 when: whenPills(query: query, months: months, environment: environment), whose: whose)
    }

    /// People's order: most recordings in the last 30 days first, then the most recent recording, then by name and
    /// id; the user ("You", `isMe`) last.
    public static func orderedPeople(_ people: [SearchTabPerson]) -> [SearchTabPerson] {
        people.sorted { a, b in
            if a.person.isMe != b.person.isMe { return !a.person.isMe }
            if a.recentCount != b.recentCount { return a.recentCount > b.recentCount }
            switch (a.lastRecordedAt, b.lastRecordedAt) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            switch a.person.name.localizedStandardCompare(b.person.name) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return a.person.id.uuidString < b.person.id.uuidString
            }
        }
    }

    /// The senders as Person menu entries: "Shared by Sam", each a toggle of `.sender(ownerKey)`, the first after a
    /// divider when voices come before.
    static func senderItems(_ senders: [SearchSender], query: SearchTabQuery, afterVoices: Bool) -> [SearchMenuItem] {
        senders.enumerated().map { entry -> SearchMenuItem in
            let i = entry.offset, s = entry.element
            let f = SearchTabFilter.sender(s.ownerKey)
            let title = SearchTabCopy.sharedBy(s.shownName)
            return SearchMenuItem(id: f.id, title: title, filter: f, isSelected: query.contains(f),
                                  accessibilityLabel: title, slot: s.slot, startsGroup: i == 0 && afterVoices)
        }
    }

    // MARK: Reading the store

    /// Every saved voice with its recording counts (all time, and in the last 30 days) and newest recording, from
    /// its named or auto-labelled speakers (a suggestion never counts).
    @MainActor
    public static func people(_ profiles: [VoiceProfile], environment: SearchEnvironment = .current) -> [SearchTabPerson] {
        let window = DateRangeFilter.last30Days.interval(in: environment)
        return profiles.map { p -> SearchTabPerson in
            var all = Set<UUID>()
            var recent = Set<UUID>()
            var last: Date?
            for speaker in p.speakers where speaker.isNamedPerson {
                guard let r = speaker.recording else { continue }
                all.insert(r.id)
                if let window, r.createdAt >= window.start, r.createdAt < window.end { recent.insert(r.id) }
                if last.map({ r.createdAt > $0 }) ?? true { last = r.createdAt }
            }
            let person = SearchPerson(id: p.id, name: p.name, slot: SpeakerSlots.wrapped(p.colourSlot),
                                      recordingCount: all.count, isMe: p.isMe)
            return SearchTabPerson(person: person, recentCount: recent.count, lastRecordedAt: last)
        }
    }

    /// The tags of kind tag (never a space) in display order, with how many of `recordings` carry each.
    @MainActor
    public static func tags(_ folders: [Folder], recordings: [Recording]) -> [SearchTag] {
        SearchMenus.tags(folders.filter { !$0.isSpace }, recordings: recordings)
    }

    // MARK: Pills

    static func spacePill(_ space: SpaceItem, query: SearchTabQuery) -> SearchPill {
        let f = SearchTabFilter.space(space.id)
        return SearchPill(id: f.id, title: space.name, action: .toggle(f), isSelected: query.contains(f),
                          accessibilityLabel: "Space, \(space.name)")
    }

    static func personPill(_ person: SearchPerson, query: SearchTabQuery) -> SearchPill {
        let f = SearchTabFilter.library(.person(person.id))
        return SearchPill(id: f.id, title: person.name, action: .toggle(f), isSelected: query.contains(f),
                          accessibilityLabel: "Person, \(person.name)", slot: person.slot)
    }

    static func tagPill(_ tag: SearchTag, query: SearchTabQuery) -> SearchPill {
        let f = SearchTabFilter.library(.tag(tag.id))
        let name = tag.title.isEmpty ? tag.emoji : tag.title
        return SearchPill(id: f.id, title: name, action: .toggle(f), isSelected: query.contains(f),
                          accessibilityLabel: "Tag, \(name)", emoji: tag.emoji)
    }

    static func whosePill(_ whose: WhoseFilter, query: SearchTabQuery) -> SearchPill {
        let f = SearchTabFilter.whose(whose)
        return SearchPill(id: "whose.\(whose.slug)", title: whose.title, action: .toggle(f),
                          isSelected: query.whose == whose, accessibilityLabel: "\(SearchTabCopy.whose), \(whose.title)")
    }

    /// Today, Yesterday, Last 7 days, Last 30 days, Month ▾, Time of day ▾, Custom range….
    static func whenPills(query: SearchTabQuery, months: [DateRangeFilter],
                          environment: SearchEnvironment) -> [SearchPill] {
        let chosen = query.library.dateRange
        var pills = mainPresets.map { range -> SearchPill in
            let f = SearchTabFilter.library(.date(range))
            let title = range.title(in: environment)
            return SearchPill(id: "date.\(dateSlug(range))", title: title, action: .toggle(f),
                              isSelected: chosen == range, accessibilityLabel: "Date, \(title)")
        }

        var monthItems = monthPresets.map { monthItem($0, chosen: chosen, environment: environment, startsGroup: false) }
        for (i, month) in months.enumerated() {
            monthItems.append(monthItem(month, chosen: chosen, environment: environment, startsGroup: i == 0))
        }
        let monthChosen: DateRangeFilter? = {
            switch chosen {
            case .thisMonth?, .lastMonth?, .thisYear?, .month?: return chosen
            default: return nil
            }
        }()
        pills.append(SearchPill(id: "month",
                                title: monthChosen?.label(in: environment) ?? SearchTabCopy.month,
                                action: .menu(monthItems), isSelected: monthChosen != nil,
                                accessibilityLabel: monthChosen.map { "Month, \($0.accessibilityLabel(in: environment))" }
                                    ?? SearchTabCopy.month))

        let time = query.library.timeOfDay
        let timeItems = TimeOfDay.allCases.map { t -> SearchMenuItem in
            let f = SearchTabFilter.library(.timeOfDay(t))
            return SearchMenuItem(id: "time.\(t.rawValue)", title: t.title, detail: t.hoursText, filter: f,
                                  isSelected: time == t, accessibilityLabel: t.accessibilityLabel)
        }
        pills.append(SearchPill(id: "time", title: time?.title ?? SearchTabCopy.timeOfDay, action: .menu(timeItems),
                                isSelected: time != nil,
                                accessibilityLabel: time.map { "Time of day, \($0.accessibilityLabel)" }
                                    ?? SearchTabCopy.timeOfDay))

        let customChosen: DateRangeFilter? = {
            switch chosen {
            case .custom?, .day?: return chosen
            default: return nil
            }
        }()
        pills.append(SearchPill(id: "custom", title: customChosen?.label(in: environment) ?? SearchTabCopy.customRange,
                                action: .customRange, isSelected: customChosen != nil,
                                accessibilityLabel: customChosen.map { "Date, \($0.accessibilityLabel(in: environment))" }
                                    ?? SearchTabCopy.customRange))
        return pills
    }

    static func monthItem(_ range: DateRangeFilter, chosen: DateRangeFilter?, environment: SearchEnvironment,
                          startsGroup: Bool) -> SearchMenuItem {
        SearchMenuItem(id: "date.\(dateSlug(range))", title: range.title(in: environment),
                       filter: .library(.date(range)), isSelected: chosen == range,
                       accessibilityLabel: range.accessibilityLabel(in: environment), startsGroup: startsGroup)
    }

    /// A date filter's slug: `today`, `last7Days`, `thisMonth`, `month.2026.11`, `day`, `custom` (the old search's
    /// `SearchCopy.slug`, which lives in the apps).
    public static func dateSlug(_ range: DateRangeFilter) -> String {
        switch range {
        case .today: "today"
        case .yesterday: "yesterday"
        case .last7Days: "last7Days"
        case .last30Days: "last30Days"
        case .thisMonth: "thisMonth"
        case .lastMonth: "lastMonth"
        case .thisYear: "thisYear"
        case .month(let y, let m): "month.\(y).\(m)"
        case .day: "day"
        case .custom: "custom"
        }
    }
}
