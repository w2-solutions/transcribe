import Foundation
import TranscribeCore

// Suggestions while typing in the redesign's Search (2026-12-16, `home-timeline.md` "Search"): the Library search's
// person, tag and When suggestions (`SearchSuggestions.make`), with spaces offered too ("wor" → the Work space), ranked
// as tags are. Choosing one turns the typed words into a chip (`SearchTabQuery.accept(_:)`).

/// A filter suggested while typing in Search.
public struct SearchTabSuggestion: Identifiable, Hashable, Sendable {
    public var filters: [SearchTabFilter]
    public var kind: SearchTabFilter.Kind
    /// "Work", "Karan", "💼 Clients", "Yesterday · Morning".
    public var title: String
    /// "Space, Work, 3 recordings", "Person, Karan, 3 recordings".
    public var accessibilityLabel: String
    public var slot: Int?
    public var emoji: String?
    public var count: Int?
    /// The part of the field's text the chip replaces (valid only for the text the suggestions were made from).
    public var replacedRange: Range<String.Index>
    /// The field's text once the chip has taken its words.
    public var remainingText: String

    public var id: String { filters.map(\.id).joined(separator: "+") + "|" + title }

    /// The row's secondary word: "Space", "Person", "Tag", "Date", "Time of day", "Date and time".
    public var kindName: String {
        switch kind {
        case .space: return "Space"
        case .person: return SearchTabCopy.person
        case .tag: return SearchTabCopy.tag
        case .whose: return SearchTabCopy.whose
        case .when:
            let hasDate = filters.contains { if case .library(.date) = $0 { true } else { false } }
            let hasTime = filters.contains { if case .library(.timeOfDay) = $0 { true } else { false } }
            return hasDate && hasTime ? "Date and time" : hasTime ? "Time of day" : "Date"
        }
    }
}

public enum SearchTabSuggestions {
    /// The suggestions for `text`, best first, at most `limit`: as `SearchSuggestions.make` (people, tags of kind tag
    /// and When), with each space not already chosen offered like a tag. `spaceCounts` gives a space's recording count
    /// (for ranking and the trailing number; missing reads 0). `tags` must hold tags of kind tag only.
    public static func make(for text: String, query: SearchTabQuery, spaces: [SpaceItem], spaceCounts: [UUID: Int] = [:],
                            people: [SearchPerson], tags: [SearchTag], environment: SearchEnvironment = .current,
                            limit: Int = SearchSuggestions.defaultLimit) -> [SearchTabSuggestion] {
        let offered = spaces.filter { !query.spaceIDs.contains($0.id) && !$0.name.isEmpty }
        let byID = Dictionary(offered.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // A space goes through the tag ranking under its own id, with no emoji.
        let spaceTags = offered.map {
            SearchTag(id: $0.id, emoji: "", title: $0.name, recordingCount: spaceCounts[$0.id] ?? 0)
        }
        let made = SearchSuggestions.make(for: text, query: query.library, people: people, tags: tags + spaceTags,
                                          environment: environment, limit: limit)
        return made.map { (s: SearchSuggestion) -> SearchTabSuggestion in
            if s.filters.count == 1, case .tag(let id) = s.filters[0], let space = byID[id] {
                let count = s.count ?? 0
                return SearchTabSuggestion(filters: [.space(id)], kind: .space, title: space.name,
                                           accessibilityLabel: "Space, \(space.name), \(SearchTabCopy.recordings(count))",
                                           slot: nil, emoji: nil, count: count, replacedRange: s.replacedRange,
                                           remainingText: s.remainingText)
            }
            let kind: SearchTabFilter.Kind
            switch s.kind {
            case .person: kind = .person
            case .tag: kind = .tag
            case .when: kind = .when
            }
            return SearchTabSuggestion(filters: s.filters.map { SearchTabFilter.library($0) }, kind: kind,
                                       title: s.title, accessibilityLabel: s.accessibilityLabel, slot: s.slot,
                                       emoji: s.emoji, count: s.count, replacedRange: s.replacedRange,
                                       remainingText: s.remainingText)
        }
    }
}

public extension SearchTabQuery {
    /// Takes a suggestion: adds its filters; the keyword becomes what is left of the field's text.
    mutating func accept(_ suggestion: SearchTabSuggestion) {
        for f in suggestion.filters { add(f) }
        library.searchText = suggestion.remainingText
    }
}
