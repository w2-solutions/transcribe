import Foundation
import SwiftData
import TranscribeCore

// The Library search's filter chips and menus (redesign round 3), the same on both platforms: Person, Tag and When
// filters added from menus or from suggestions while typing, shown as removable chips beside the keyword.

/// Case- and diacritic-insensitive text matching, the one rule the search, its suggestions and its excerpts share.
public enum SearchFold {
    /// Lower-cased with diacritics removed ("José" → "jose").
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Whether `text` contains `term`, case and diacritics ignored. `NSString` search: about five times faster than
    /// Swift's `String.contains` on long transcripts.
    public static func contains(_ text: String, _ term: String) -> Bool {
        guard !term.isEmpty else { return true }
        return (text as NSString).range(of: term, options: [.caseInsensitive, .diacriticInsensitive]).location != NSNotFound
    }

    /// The first range of `term` in `text`, case and diacritics ignored.
    public static func firstRange(of term: String, in text: String) -> Range<String.Index>? {
        guard !term.isEmpty else { return nil }
        let r = (text as NSString).range(of: term, options: [.caseInsensitive, .diacriticInsensitive])
        guard r.location != NSNotFound else { return nil }
        return Range(r, in: text)
    }
}

public extension TranscribeSchemaV12.RecordingSpeaker {
    /// Named by the user or recognised automatically, with a saved person: what the Person filter counts (never a
    /// suggestion).
    var isNamedPerson: Bool { (label == .named || label == .autoLabelled) && profile != nil }
}

/// One removable filter of the search.
public enum SearchFilter: Hashable, Sendable {
    /// A saved voice (`VoiceProfile.id`).
    case person(UUID)
    /// A tag (`Tag.id`), one of `LibraryQuery.selectedTagIDs`.
    case tag(UUID)
    case date(DateRangeFilter)
    case timeOfDay(TimeOfDay)

    public enum Kind: String, Hashable, Sendable {
        case person, tag, when
    }

    public var kind: Kind {
        switch self {
        case .person: .person
        case .tag: .tag
        case .date, .timeOfDay: .when
        }
    }

    /// Stable within a query: "person.<uuid>", "tag.<uuid>", "date", "time" (one date and one time at most).
    public var id: String {
        switch self {
        case .person(let id): "person.\(id.uuidString)"
        case .tag(let id): "tag.\(id.uuidString)"
        case .date: "date"
        case .timeOfDay: "time"
        }
    }
}

/// A person in the Person menu and in suggestions.
public struct SearchPerson: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// The person's colour slot (`SpeakerSlots.wrapped(VoiceProfile.colourSlot)`), for `SpeakerPalette`.
    public var slot: Int
    /// How many recordings they are named or auto-labelled in.
    public var recordingCount: Int
    public var isMe: Bool

    public init(id: UUID, name: String, slot: Int, recordingCount: Int, isMe: Bool = false) {
        self.id = id; self.name = name; self.slot = slot; self.recordingCount = recordingCount; self.isMe = isMe
    }
}

/// A tag in the Tag menu and in suggestions.
public struct SearchTag: Identifiable, Hashable, Sendable {
    public var id: UUID
    /// The emoji it draws (`Tag.displayEmoji`: its own or its default).
    public var emoji: String
    /// The name without the emoji ("Work").
    public var title: String
    /// How many of the given recordings carry it.
    public var recordingCount: Int

    public init(id: UUID, emoji: String, title: String, recordingCount: Int) {
        self.id = id; self.emoji = emoji; self.title = title; self.recordingCount = recordingCount
    }

    /// "💼 Work" (or the emoji alone for a tag whose name is only an emoji).
    public var displayName: String { title.isEmpty ? emoji : "\(emoji) \(title)" }
}

/// The lists the Person, Tag and When menus show.
public enum SearchMenus {
    /// Every saved person, most recordings first, then by name (`localizedStandardCompare`), then by id. People in no
    /// recording are listed last with a count of 0.
    @MainActor
    public static func people(_ profiles: [VoiceProfile]) -> [SearchPerson] {
        ordered(profiles.map {
            SearchPerson(id: $0.id, name: $0.name, slot: SpeakerSlots.wrapped($0.colourSlot),
                         recordingCount: LibraryQuery.recordingIDs(namedFor: $0).count, isMe: $0.isMe)
        })
    }

    /// The order of `people(_:)`, for options built elsewhere.
    public static func ordered(_ people: [SearchPerson]) -> [SearchPerson] {
        people.sorted {
            if $0.recordingCount != $1.recordingCount { return $0.recordingCount > $1.recordingCount }
            switch $0.name.localizedStandardCompare($1.name) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return $0.id.uuidString < $1.id.uuidString
            }
        }
    }

    /// Every tag in display order (`Folder.displayOrder`), with its emoji and how many of `recordings` carry it.
    @MainActor
    public static func tags(_ tags: [Tag], recordings: [Recording]) -> [SearchTag] {
        let counts = LibraryQuery.tagCounts(recordings)
        return tags.filter { !$0.isSpace }.sorted(by: Folder.displayOrder).map {   // V11: never a space
            SearchTag(id: $0.id, emoji: $0.displayEmoji, title: $0.title, recordingCount: counts[$0.id] ?? 0)
        }
    }

    /// The When menu's date presets (Today … This year).
    public static var datePresets: [DateRangeFilter] { DateRangeFilter.presets }

    /// The When menu's named months: those holding a recording, newest first.
    @MainActor
    public static func months(_ recordings: [Recording], environment: SearchEnvironment = .current,
                              limit: Int = 24) -> [DateRangeFilter] {
        DateRangeFilter.months(of: recordings.map(\.createdAt), in: environment, limit: limit)
    }

    /// Morning, Afternoon, Evening, Night.
    public static var timesOfDay: [TimeOfDay] { TimeOfDay.allCases }
}

/// One active filter as a removable chip.
public struct SearchChip: Identifiable, Hashable, Sendable {
    public var filter: SearchFilter
    /// "Karan", "💼 Work", "Yesterday", "18 Nov", "Morning".
    public var label: String
    /// "Person, Karan", "Tag, Work", "Date, Tuesday 24 November 2026", "Time of day, Morning, 5 am to 12 pm".
    public var accessibilityLabel: String
    /// A person's colour slot.
    public var slot: Int?
    /// A tag's emoji.
    public var emoji: String?

    public var id: String { filter.id }
    public var kind: SearchFilter.Kind { filter.kind }

    /// The remove button's VoiceOver label: "Remove Karan".
    public var removeAccessibilityLabel: String { "Remove \(emoji.map { label.replacingOccurrences(of: $0 + " ", with: "") } ?? label)" }
}

public extension LibraryQuery {
    /// The active filters in chip order: people (by name), tags (display order), the date range, the time of day.
    /// `people` and `tags` are the menus' lists; an id missing from them (a person or tag deleted elsewhere) still
    /// gets a chip ("Unknown person", "Unknown tag") so it can be removed.
    func chips(people: [SearchPerson], tags: [SearchTag], environment: SearchEnvironment = .current) -> [SearchChip] {
        let peopleByID = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let tagOrder = Dictionary(tags.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let tagsByID = Dictionary(tags.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var chips: [SearchChip] = []
        let personChips = personIDs.map { id -> SearchChip in
            let p = peopleByID[id]
            let name = p?.name ?? "Unknown person"
            return SearchChip(filter: .person(id), label: name, accessibilityLabel: "Person, \(name)", slot: p?.slot)
        }
        chips += personChips.sorted {
            switch $0.label.localizedStandardCompare($1.label) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.id < $1.id
            }
        }
        chips += selectedTagIDs.sorted {
            let a = tagOrder[$0] ?? Int.max, b = tagOrder[$1] ?? Int.max
            return a != b ? a < b : $0.uuidString < $1.uuidString
        }.map { id in
            guard let t = tagsByID[id] else {
                return SearchChip(filter: .tag(id), label: "Unknown tag", accessibilityLabel: "Tag, Unknown tag")
            }
            return SearchChip(filter: .tag(id), label: t.displayName,
                              accessibilityLabel: "Tag, \(t.title.isEmpty ? t.emoji : t.title)", emoji: t.emoji)
        }
        if let dateRange {
            chips.append(SearchChip(filter: .date(dateRange), label: dateRange.label(in: environment),
                                    accessibilityLabel: "Date, \(dateRange.accessibilityLabel(in: environment))"))
        }
        if let timeOfDay {
            chips.append(SearchChip(filter: .timeOfDay(timeOfDay), label: timeOfDay.title,
                                    accessibilityLabel: "Time of day, \(timeOfDay.accessibilityLabel)"))
        }
        return chips
    }

    /// Whether the filter is active. A tag counts when it is selected or is the Library's tag filter.
    func contains(_ filter: SearchFilter) -> Bool {
        switch filter {
        case .person(let id): personIDs.contains(id)
        case .tag(let id): selectedTagIDs.contains(id) || self.filter == .tag(id)
        case .date(let range): dateRange == range
        case .timeOfDay(let time): timeOfDay == time
        }
    }

    /// Adds the filter; a date range or time of day replaces the current one.
    mutating func add(_ filter: SearchFilter) {
        switch filter {
        case .person(let id): personIDs.insert(id)
        case .tag(let id): selectedTagIDs.insert(id)
        case .date(let range): dateRange = range
        case .timeOfDay(let time): timeOfDay = time
        }
    }

    /// Removes the filter (a no-op when it is not active).
    mutating func remove(_ filter: SearchFilter) {
        switch filter {
        case .person(let id): personIDs.remove(id)
        case .tag(let id): selectedTagIDs.remove(id)
        case .date(let range): if dateRange == range { dateRange = nil }
        case .timeOfDay(let time): if timeOfDay == time { timeOfDay = nil }
        }
    }

    /// Adds the filter when it is off, removes it when it is on (a menu's checkmark item).
    mutating func toggle(_ filter: SearchFilter) {
        if contains(filter) { remove(filter) } else { add(filter) }
    }

    /// Removes the last chip of `chips(...)` order (Delete in an empty field): the time of day, else the date, else
    /// the last tag, else the last person. Returns the removed filter.
    @discardableResult
    mutating func removeLastChip(people: [SearchPerson], tags: [SearchTag]) -> SearchFilter? {
        guard let last = chips(people: people, tags: tags).last else { return nil }
        remove(last.filter)
        return last.filter
    }

    /// "Clear all": removes every chip and the keyword. The Library's own tag filter (`filter`, the iPhone chip bar
    /// and the Mac sidebar) stays.
    mutating func clearAll() {
        searchText = ""
        selectedTagIDs = []
        personIDs = []
        dateRange = nil
        timeOfDay = nil
    }

    /// Takes a suggestion: adds its filters and replaces the field's text with what is left of it.
    mutating func accept(_ suggestion: SearchSuggestion) {
        for f in suggestion.filters { add(f) }
        searchText = suggestion.remainingText
    }

    /// The query without people or tags that no longer exist (call when the people or tags change).
    func pruned(personIDs known: Set<UUID>, tagIDs knownTags: Set<UUID>) -> LibraryQuery {
        var q = self
        q.personIDs = personIDs.intersection(known)
        q.selectedTagIDs = selectedTagIDs.intersection(knownTags)
        return q
    }
}
