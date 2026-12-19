import Foundation
import SwiftData
import TranscribeCore

// Search of the redesign (2026-12-16, `home-timeline.md` "Search"; boards A2-iPhone-Search and A2-Mac): the Library
// search's person, tag and When filters (`LibraryQuery`, `SearchFilter`), plus Spaces and Whose. Everything combines
// with AND, except that several chosen spaces mean any of them. Shared copies (`Sharing.store`, read where they are,
// never copied) are in the results unless Whose → Mine, and never with a Spaces, person or tag filter on: a copy is in
// no space (decision 4), carries no tags, and names its speakers as text only, never as one of the user's voices.
// A sender (2026-12-17, People → Shared with you; `search-tab.md` "Shared by one sender") keeps only that sender's
// copies and none of the user's own recordings. Per device, never saved or synced.

/// One removable filter of Search: a space, Whose, or one of the Library search's filters.
public enum SearchTabFilter: Hashable, Sendable {
    /// A space (`Folder.id` of kind space).
    case space(UUID)
    /// Mine or Shared with me (`.all` is no filter: choosing it clears Whose).
    case whose(WhoseFilter)
    /// A person, a tag, a date range or a time of day.
    case library(SearchFilter)
    /// Someone who shares recordings with this account, by owner key (`SharedSection.ownerKey`): only the copies they
    /// shared, none of the user's own recordings (2026-12-17, Liam: People → Shared with you → a name shows "just
    /// their recordings"). Drawn as a person's chip with the sender's name, so its kind is `.person`; several senders
    /// mean any of them (a copy has one sender).
    case sender(String)

    /// The board's sections, in order: Spaces, People, Tags, When, Whose.
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        case space, person, tag, when, whose
    }

    public var kind: Kind {
        switch self {
        case .space: .space
        case .whose: .whose
        case .sender: .person
        case .library(let f):
            switch f.kind {
            case .person: .person
            case .tag: .tag
            case .when: .when
            }
        }
    }

    /// Stable within a query: "space.<uuid>", "whose", "sender.<owner key>", or the library filter's id
    /// ("person.<uuid>", "tag.<uuid>", "date", "time").
    public var id: String {
        switch self {
        case .space(let id): "space.\(id.uuidString)"
        case .whose: "whose"
        case .sender(let key): "sender.\(key)"
        case .library(let f): f.id
        }
    }
}

/// One active filter as a removable chip in the field.
public struct SearchTabChip: Identifiable, Hashable, Sendable {
    public var filter: SearchTabFilter
    /// "Work", "Karan", "💼 Clients", "Yesterday", "Morning", "Mine".
    public var label: String
    /// "Space, Work", "Person, Karan", "Shared by, Sam", "From, Shared with me".
    public var accessibilityLabel: String
    /// A person's (or a sender's) colour slot.
    public var slot: Int?
    /// A tag's emoji.
    public var emoji: String?

    public init(filter: SearchTabFilter, label: String, accessibilityLabel: String, slot: Int? = nil,
                emoji: String? = nil) {
        self.filter = filter; self.label = label; self.accessibilityLabel = accessibilityLabel
        self.slot = slot; self.emoji = emoji
    }

    /// A Library search chip as it is.
    public init(_ chip: SearchChip) {
        self.init(filter: .library(chip.filter), label: chip.label, accessibilityLabel: chip.accessibilityLabel,
                  slot: chip.slot, emoji: chip.emoji)
    }

    public var id: String { filter.id }
    public var kind: SearchTabFilter.Kind { filter.kind }

    /// The remove button's VoiceOver label: "Remove Work", "Remove Karan" (a tag without its emoji).
    public var removeAccessibilityLabel: String {
        if let emoji, label.hasPrefix(emoji + " ") { return "Remove \(label.dropFirst(emoji.count + 1))" }
        return "Remove \(label)"
    }
}

/// Search's query: the Library query (keyword, people, tags, When) with the chosen spaces, Whose and senders. Pure
/// apart from `ownResults`, which reads the recordings it is given.
public struct SearchTabQuery: Equatable, Sendable {
    /// The keyword and the person, tag and When filters. Its `filter` (the old Library's chip bar) stays `.all` here.
    public var library: LibraryQuery
    /// Spaces a recording must be in one of; empty = no space filter.
    public var spaceIDs: Set<UUID>
    /// Whose recordings: everything (default), mine, or shared with me.
    public var whose: WhoseFilter
    /// Senders (owner keys) a shared copy must come from one of; empty = no sender filter. Any sender chosen leaves the
    /// user's own recordings out.
    public var senderKeys: Set<String>

    public init(library: LibraryQuery = LibraryQuery(), spaceIDs: Set<UUID> = [], whose: WhoseFilter = .all,
                senderKeys: Set<String> = []) {
        self.library = library; self.spaceIDs = spaceIDs; self.whose = whose; self.senderKeys = senderKeys
    }

    /// The query Search opens with: the space chosen in the switcher as its one space chip (nil, All: none).
    public static func opening(selectedSpace: UUID?) -> SearchTabQuery {
        SearchTabQuery(spaceIDs: selectedSpace.map { [$0] } ?? [])
    }

    /// The field's keyword.
    public var searchText: String {
        get { library.searchText }
        set { library.searchText = newValue }
    }

    /// At least one chip is on.
    public var hasFilterChips: Bool {
        library.hasFilterChips || !spaceIDs.isEmpty || whose != .all || !senderKeys.isEmpty
    }

    /// A chip or a keyword narrows the results. Without either Search shows what it offers before typing.
    public var isNarrowing: Bool { hasFilterChips || !library.normalisedSearch.isEmpty }

    /// The user's own recordings can be in the results: Whose is not Shared with me, and no sender is chosen.
    public var admitsOwn: Bool { whose.includes(isShared: false) && senderKeys.isEmpty }

    /// Shared copies can be in the results: Whose is not Mine, and no space, person or tag is chosen (a copy is in no
    /// space, has no tags and names no voice of the user's; decision 4).
    public var admitsShared: Bool {
        whose.includes(isShared: true) && spaceIDs.isEmpty && library.personIDs.isEmpty
            && library.selectedTagIDs.isEmpty && library.filter == .all
    }

    /// A copy from this sender (owner key) passes the sender filter: no sender is chosen, or this one is.
    public func admits(sender ownerKey: String) -> Bool {
        senderKeys.isEmpty || senderKeys.contains(ownerKey)
    }

    // MARK: Chips

    /// Whether the filter is on. `.whose(.all)` is on when no Whose is chosen.
    public func contains(_ filter: SearchTabFilter) -> Bool {
        switch filter {
        case .space(let id): spaceIDs.contains(id)
        case .whose(let w): whose == w
        case .sender(let key): senderKeys.contains(key)
        case .library(let f): library.contains(f)
        }
    }

    /// Adds the filter; a Whose, a date range or a time of day replaces the current one (`.whose(.all)` clears Whose).
    public mutating func add(_ filter: SearchTabFilter) {
        switch filter {
        case .space(let id): spaceIDs.insert(id)
        case .whose(let w): whose = w
        case .sender(let key): senderKeys.insert(key)
        case .library(let f): library.add(f)
        }
    }

    /// Removes the filter (a no-op when it is not on).
    public mutating func remove(_ filter: SearchTabFilter) {
        switch filter {
        case .space(let id): spaceIDs.remove(id)
        case .whose(let w): if whose == w { whose = .all }
        case .sender(let key): senderKeys.remove(key)
        case .library(let f): library.remove(f)
        }
    }

    /// A pill or a menu item: adds the filter when it is off, removes it when it is on. Whose is a choice of one, so
    /// tapping Mine while Shared with me is on chooses Mine, and `.whose(.all)` (the Mac's "Everything") always clears.
    public mutating func toggle(_ filter: SearchTabFilter) {
        if case .whose(.all) = filter { whose = .all; return }
        if contains(filter) { remove(filter) } else { add(filter) }
    }

    /// The chips in board order: spaces (switcher order), then people, the senders (`senders` order, by name), tags,
    /// date and time of day (the Library search's order), then Whose. A space no longer in `spaces` still gets a chip
    /// ("Unknown space") so it can be removed, and so does a sender not in `senders` ("Someone").
    public func chips(spaces: [SpaceItem], people: [SearchPerson], tags: [SearchTag], senders: [SearchSender] = [],
                      environment: SearchEnvironment = .current) -> [SearchTabChip] {
        let order = Dictionary(spaces.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let names = Dictionary(spaces.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var out: [SearchTabChip] = spaceIDs.sorted {
            let a = order[$0] ?? Int.max, b = order[$1] ?? Int.max
            return a != b ? a < b : $0.uuidString < $1.uuidString
        }.map { (id: UUID) -> SearchTabChip in
            let name = names[id] ?? SearchTabCopy.unknownSpace
            return SearchTabChip(filter: .space(id), label: name, accessibilityLabel: "Space, \(name)")
        }
        let libraryChips = library.chips(people: people, tags: tags, environment: environment).map { SearchTabChip($0) }
        // The senders are drawn as people, so they follow the people and come before the tags.
        let afterPeople = libraryChips.firstIndex { $0.kind != .person } ?? libraryChips.count
        out += libraryChips[..<afterPeople]
        out += senderChips(senders)
        out += libraryChips[afterPeople...]
        if whose != .all {
            out.append(SearchTabChip(filter: .whose(whose), label: whose.title,
                                     accessibilityLabel: "\(SearchTabCopy.whose), \(whose.title)"))
        }
        return out
    }

    /// The chosen senders' chips, in `senders` order (then by key): the sender's name ("Someone" when unknown) with
    /// their colour, read "Shared by, Sam".
    func senderChips(_ senders: [SearchSender]) -> [SearchTabChip] {
        guard !senderKeys.isEmpty else { return [] }
        let order = Dictionary(senders.enumerated().map { ($0.element.ownerKey, $0.offset) },
                               uniquingKeysWith: { a, _ in a })
        let byKey = Dictionary(senders.map { ($0.ownerKey, $0) }, uniquingKeysWith: { a, _ in a })
        return senderKeys.sorted {
            let a = order[$0] ?? Int.max, b = order[$1] ?? Int.max
            return a != b ? a < b : $0 < $1
        }.map { (key: String) -> SearchTabChip in
            let sender = byKey[key]
            let name = sender?.shownName ?? SharingCopy.someone
            return SearchTabChip(filter: .sender(key), label: name,
                                 accessibilityLabel: SearchTabCopy.sharedByAccessibility(name), slot: sender?.slot)
        }
    }

    /// Removes the last chip of `chips(...)` order (Delete in an empty field). Returns the removed filter.
    @discardableResult
    public mutating func removeLastChip(spaces: [SpaceItem], people: [SearchPerson], tags: [SearchTag],
                                        senders: [SearchSender] = []) -> SearchTabFilter? {
        guard let last = chips(spaces: spaces, people: people, tags: tags, senders: senders).last else { return nil }
        remove(last.filter)
        return last.filter
    }

    /// "Clear all": every chip, the spaces, Whose and the senders included, and the keyword.
    public mutating func clearAll() {
        library.clearAll()
        spaceIDs = []
        whose = .all
        senderKeys = []
    }

    /// The query with only `filter` on: no other chip, no space, no words (People's "Shared with you" row and a
    /// person page's "Show all" open Search this way, so it lists exactly that sender's or person's recordings).
    public static func only(_ filter: SearchTabFilter) -> SearchTabQuery {
        var q = SearchTabQuery()
        q.add(filter)
        return q
    }

    /// The query without spaces, people or tags that no longer exist (call when they change), and, when
    /// `senderKeys` is given, without senders that no longer share with this account.
    public func pruned(spaceIDs knownSpaces: Set<UUID>, personIDs known: Set<UUID>, tagIDs knownTags: Set<UUID>,
                       senderKeys knownSenders: Set<String>? = nil) -> SearchTabQuery {
        var q = self
        q.library = library.pruned(personIDs: known, tagIDs: knownTags)
        q.spaceIDs = spaceIDs.intersection(knownSpaces)
        if let knownSenders { q.senderKeys = senderKeys.intersection(knownSenders) }
        return q
    }

    // MARK: Results

    /// The user's own recordings that pass, newest first (then by id): the Library query (keyword, people, tags,
    /// When), then the chosen spaces. None under Whose → Shared with me.
    ///
    /// The keyword also finds a recording by its space's name, as it does by a tag's ("work" finds the recordings in
    /// Work): pass `spaceNames` (space id → name) for that. `tags` and `profiles` are as `LibraryQuery.apply` takes
    /// them (pass only tags of kind tag, so a space is never matched as a tag).
    @MainActor
    public func ownResults(_ recordings: [Recording], tags: [Tag]? = nil, profiles: [VoiceProfile]? = nil,
                           spaceNames: [UUID: String] = [:],
                           environment: SearchEnvironment = .current) -> [Recording] {
        guard admitsOwn else { return [] }
        let spaces = spaceIDs
        var matched = library.apply(to: recordings, tags: tags, profiles: profiles, environment: environment)
            .filter { SearchSpaces.matches(spaceID: $0.spaceID, isShared: false, selected: spaces) }
        let term = library.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty, !spaceNames.isEmpty {
            let inNamedSpace: Set<UUID> = Set(spaceNames.filter { SearchFold.contains($0.value, term) }.keys)
            if !inNamedSpace.isEmpty {
                var withoutKeyword = library
                withoutKeyword.searchText = ""
                let found = Set(matched.map(\.id))
                let extra = withoutKeyword.apply(to: recordings, tags: tags, profiles: profiles, environment: environment)
                    .filter { r in
                        guard let space = r.spaceID, inNamedSpace.contains(space), !found.contains(r.id) else { return false }
                        return SearchSpaces.matches(spaceID: space, isShared: false, selected: spaces)
                    }
                if !extra.isEmpty {
                    matched = (matched + extra).sorted {
                        $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id.uuidString < $1.id.uuidString
                    }
                }
            }
        }
        return matched
    }

    /// The shared copies that pass, newest first (then by key): none unless `admitsShared`; then the chosen senders,
    /// the When filter on the time the copy was recorded, and the keyword in its title, transcript, speaker names and
    /// sender's name.
    public func sharedResults(_ copies: [SearchSharedCopy], environment: SearchEnvironment = .current) -> [SearchSharedCopy] {
        guard admitsShared else { return [] }
        let prepared = LibraryQuery.Prepared(query: library, environment: environment)
        return copies.filter { copy in
            admits(sender: copy.item.ownerKey)
                && Self.passesWhen(copy.item.createdAt, prepared: prepared, environment: environment)
                && (prepared.term.map { SearchFold.contains(copy.searchText, $0) } ?? true)
        }.sorted {
            $0.item.createdAt != $1.item.createdAt ? $0.item.createdAt > $1.item.createdAt : $0.item.key < $1.item.key
        }
    }

    /// The results as timeline items, newest first, for `TimelineModel.sections(_:scope: .all, …)`:
    /// `own` are `ownResults` as the timeline reads them, `shared` are `sharedResults`. Applies Whose and the senders
    /// once more, so a caller that passes unfiltered lists still gets none of what they leave out.
    public func items(own: [TimelineRecording], shared: [SearchSharedCopy]) -> [TimelineItem] {
        let mine: [TimelineItem] = admitsOwn ? own.map { TimelineItem.own($0) } : []
        let theirs: [TimelineItem] = admitsShared
            ? shared.filter { admits(sender: $0.item.ownerKey) }.map(\.timelineItem) : []
        return (mine + theirs).sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id < $1.id
        }
    }

    /// The date range and time of day of `LibraryQuery`, for a plain date (as `LibraryQuery.Prepared.matches`: with
    /// Night, a date means that day's night).
    static func passesWhen(_ date: Date, prepared: LibraryQuery.Prepared, environment: SearchEnvironment) -> Bool {
        if let interval = prepared.interval {
            let probe = prepared.query.timeOfDay == .night ? environment.nightDay(of: date) : date
            guard probe >= interval.start, probe < interval.end else { return false }
        }
        if let time = prepared.query.timeOfDay, !time.contains(date, in: environment) { return false }
        return true
    }
}

/// Search's words (the redesign's tab and the Mac header), beside the old Library search's `SearchCopy` in the apps.
public enum SearchTabCopy {
    public static let title = "Search"
    public static let fieldPrompt = "Search words, people, tags, dates"
    public static let fieldLabel = "Search recordings"
    public static let spaces = "Spaces"
    public static let people = "People"
    public static let tags = "Tags"
    public static let when = "When"
    /// The Mine / Shared with me filter's name: "From" (it was "Whose" until the glass build of 2026-12-19; the ids
    /// and the enum keep `whose`).
    public static let whose = "From"
    public static let person = "Person"
    public static let tag = "Tag"
    public static let manageTags = "Manage tags…"
    /// The Mac's Tag ▾ menu item (menu items are title case).
    public static let manageTagsMenu = "Manage Tags…"
    public static let morePeople = "More"
    public static let month = "Month"
    public static let timeOfDay = "Time of day"
    public static let customRange = "Custom range…"
    public static let noPeople = "No people yet"
    public static let noTags = "No tags yet"
    public static let unknownSpace = "Unknown space"
    public static let nothingShared = "Nothing shared with you yet"
    /// A sender's chip, read by VoiceOver: "Shared by, Sam" (as "Person, Karan").
    public static func sharedByAccessibility(_ name: String) -> String { "Shared by, \(name)" }
    /// A sender's entry in the Person menu, after the voices: "Shared by Sam".
    public static func sharedBy(_ name: String) -> String { "Shared by \(name)" }

    /// The empty result's line, naming what was searched: "Nothing found for “budget” · Work · Yesterday."; under
    /// Whose → Shared with me alone, "Nothing shared with you yet"; a sender alone, "Nothing shared by Sam yet.".
    public static func noResults(keyword: String, chips: [SearchTabChip]) -> String {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, chips.count == 1, chips[0].filter == .whose(.sharedWithMe) { return nothingShared }
        if trimmed.isEmpty, chips.count == 1, case .sender = chips[0].filter {
            return SharingCopy.nothingYet(chips[0].label)
        }
        var parts: [String] = []
        if !trimmed.isEmpty { parts.append("“\(trimmed)”") }
        parts += chips.map(\.label)
        return parts.isEmpty ? "Nothing found." : "Nothing found for \(parts.joined(separator: " · "))."
    }

    /// "1 recording", "3 recordings".
    public static func recordings(_ n: Int) -> String { n == 1 ? "1 recording" : "\(n) recordings" }
}
