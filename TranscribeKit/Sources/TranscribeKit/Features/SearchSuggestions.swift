import Foundation

/// A filter suggested while typing: choosing it turns the typed words into a chip.
public struct SearchSuggestion: Identifiable, Hashable, Sendable {
    /// One filter, or a date and a time of day together ("yesterday morning").
    public var filters: [SearchFilter]
    public var kind: SearchFilter.Kind
    /// "Karan", "💼 Work", "Yesterday", "Tue 24 Nov", "Yesterday · Morning".
    public var title: String
    /// "Person, Karan, 3 recordings", "Tag, Work", "Date, Yesterday".
    public var accessibilityLabel: String
    /// A person's colour slot.
    public var slot: Int?
    /// A tag's emoji.
    public var emoji: String?
    /// The person's or tag's recording count, for a trailing number.
    public var count: Int?
    /// The part of the field's text the chip replaces (the typed words, with a joining word such as "with" or "on"
    /// right before them). Valid only for the text the suggestions were made from.
    public var replacedRange: Range<String.Index>
    /// The field's text once the chip has taken its words: trimmed, single spaces where they were cut.
    public var remainingText: String

    /// Unique within a list: the filters and their values.
    public var id: String { filters.map { "\($0)" }.joined(separator: "+") }
}

/// Suggestions for the search field (redesign round 3).
public enum SearchSuggestions {
    /// The default cap of the list.
    public static let defaultLimit = 6
    /// At most this many When suggestions.
    static let whenLimit = 3
    /// A person or tag is suggested from this many typed characters.
    static let minNameCharacters = 2
    /// A date word is completed ("yest" → Yesterday) from this many typed characters when it stands alone.
    static let minCompletionCharacters = 3
    /// Words right before a chip's words that the chip takes too ("meeting with kar" → Karan + "meeting").
    static let joiningWords: Set<String> = ["with", "by", "from", "on", "in", "at", "during", "tagged"]

    /// The suggestions for `text`, best first, at most `limit`:
    /// - people and tags whose name (a tag's title, emoji ignored) starts with the last typed words, or has a word
    ///   that does ("kar" → Karan, "wor" → 💼 Work); case and diacritics ignored, from two characters;
    /// - When filters for the last typed words (`WhenPhrase.parse`), and for a date word being typed ("yest",
    ///   "18 nov", "last w", "yesterday mor"); at most three.
    /// Up to the last four words are tried; each filter is offered once, for the longest words it matches, and When
    /// filters only for the most words that make one ("18 nov" offers 18 Nov, not November as well). Nothing is
    /// suggested for a filter already in `query` (a tag counts when it is the Library's tag filter too). Order: an
    /// exact name, then a name that starts with the words, then a word inside a name or a completed date word; within
    /// each, more words replaced first, then people, tags, When; people and tags by recording count, then name.
    public static func make(for text: String, query: LibraryQuery, people: [SearchPerson], tags: [SearchTag],
                            environment: SearchEnvironment = .current, limit: Int = defaultLimit) -> [SearchSuggestion] {
        let words = wordRanges(in: text)
        guard !words.isEmpty, limit > 0 else { return [] }
        var found: [String: Candidate] = [:]
        func offer(_ c: Candidate) {
            if let old = found[c.suggestion.id], !c.ranksBefore(old) { return }
            found[c.suggestion.id] = c
        }
        let maxWords = min(4, words.count)
        for k in 1...maxWords {
            let range = words[words.count - k]..<text.endIndex
            let typed = SearchFold.fold(text[range].split(whereSeparator: \.isWhitespace).joined(separator: " "))
            // People and tags.
            if typed.count >= minNameCharacters {
                for p in people where !query.personIDs.contains(p.id) {
                    guard let quality = nameMatch(SearchFold.fold(p.name), typed) else { continue }
                    offer(Candidate(quality: quality, words: k, kindOrder: 0, count: p.recordingCount, name: p.name,
                                    suggestion: suggestion(text, words, k, filters: [.person(p.id)], kind: .person,
                                                           title: p.name,
                                                           accessibilityLabel: "Person, \(p.name), \(countText(p.recordingCount))",
                                                           slot: p.slot, emoji: nil, count: p.recordingCount)))
                }
                for t in tags where !query.contains(.tag(t.id)) && !t.title.isEmpty {
                    guard let quality = nameMatch(SearchFold.fold(t.title), typed) else { continue }
                    offer(Candidate(quality: quality, words: k, kindOrder: 1, count: t.recordingCount, name: t.title,
                                    suggestion: suggestion(text, words, k, filters: [.tag(t.id)], kind: .tag,
                                                           title: t.displayName,
                                                           accessibilityLabel: "Tag, \(t.title), \(countText(t.recordingCount))",
                                                           slot: nil, emoji: t.emoji, count: t.recordingCount)))
                }
            }
            // When.
            for (phrase, quality) in whenPhrases(typed, environment) {
                let filters = [phrase.dateRange.map { SearchFilter.date($0) },
                               phrase.timeOfDay.map { SearchFilter.timeOfDay($0) }].compactMap { $0 }
                // Already active (all of it): nothing to suggest.
                guard filters.contains(where: { !query.contains($0) }) else { continue }
                var titles: [String] = []
                var spoken: [String] = []
                if let d = phrase.dateRange {
                    titles.append(d.title(in: environment))
                    spoken.append("Date, " + d.accessibilityLabel(in: environment))
                }
                if let t = phrase.timeOfDay {
                    titles.append(t.title)
                    spoken.append("Time of day, " + t.accessibilityLabel)
                }
                offer(Candidate(quality: quality, words: k, kindOrder: 2, count: 0, name: titles.joined(),
                                suggestion: suggestion(text, words, k, filters: filters, kind: .when,
                                                       title: titles.joined(separator: " · "),
                                                       accessibilityLabel: spoken.joined(separator: ", "),
                                                       slot: nil, emoji: nil, count: nil)))
            }
        }
        var result: [SearchSuggestion] = []
        var whenCount = 0
        // When phrases only from the most words that make one: "18 nov" offers 18 Nov, not November too.
        let whenWords = found.values.filter { $0.suggestion.kind == .when }.map(\.words).max() ?? 0
        for c in found.values.sorted(by: { $0.ranksBefore($1) }) {
            if c.suggestion.kind == .when {
                guard whenCount < whenLimit, c.words == whenWords else { continue }
                whenCount += 1
            }
            result.append(c.suggestion)
            if result.count == limit { break }
        }
        return result
    }

    // MARK: Matching

    /// 0 exact, 1 the name starts with the typed words, 2 a later word of the name does; nil no match.
    static func nameMatch(_ name: String, _ typed: String) -> Int? {
        guard !typed.isEmpty else { return nil }
        if name == typed { return 0 }
        if name.hasPrefix(typed) { return 1 }
        var previous: Character?
        var index = name.startIndex
        while index < name.endIndex {
            let c = name[index]
            if let p = previous, !(p.isLetter || p.isNumber), c.isLetter || c.isNumber,
               name[index...].hasPrefix(typed) { return 2 }
            previous = c
            index = name.index(after: index)
        }
        return nil
    }

    /// The When phrases the typed words make: an exact parse (quality 0), else completions of the last word
    /// (quality 2).
    static func whenPhrases(_ typed: String, _ environment: SearchEnvironment) -> [(WhenPhrase, Int)] {
        if let exact = WhenPhrase.parse(typed, in: environment) { return [(exact, 0)] }
        let words = typed.split(separator: " ").map(String.init)
        guard let last = words.last else { return [] }
        let head = words.dropLast().joined(separator: " ")
        // A lone word needs three characters ("yes" → Yesterday); after other words one is enough ("18 n", "last w").
        guard words.count > 1 || last.count >= minCompletionCharacters, !last.allSatisfy(\.isASCIIDigit) else { return [] }
        var out: [(WhenPhrase, Int)] = []
        var seen = Set<WhenPhrase>()
        for word in completionVocabulary where word.hasPrefix(last) && word != last {
            let phrase = head.isEmpty ? word : head + " " + word
            if let parsed = WhenPhrase.parse(phrase, in: environment), seen.insert(parsed).inserted {
                out.append((parsed, 2))
            }
        }
        return out
    }

    /// Words a typed prefix may complete to, in the order completions are offered.
    static let completionVocabulary: [String] =
        ["today", "yesterday", "week", "month", "year", "days"] + MonthNames.completionWords

    // MARK: Building

    struct Candidate {
        var quality: Int
        var words: Int
        var kindOrder: Int
        var count: Int
        var name: String
        var suggestion: SearchSuggestion

        func ranksBefore(_ b: Candidate) -> Bool {
            if quality != b.quality { return quality < b.quality }
            if words != b.words { return words > b.words }
            if kindOrder != b.kindOrder { return kindOrder < b.kindOrder }
            if count != b.count { return count > b.count }
            return name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// The start of each whitespace-separated word of `text`.
    static func wordRanges(in text: String) -> [String.Index] {
        var starts: [String.Index] = []
        var inWord = false
        var i = text.startIndex
        while i < text.endIndex {
            let isSpace = text[i].isWhitespace
            if !isSpace, !inWord { starts.append(i) }
            inWord = !isSpace
            i = text.index(after: i)
        }
        return starts
    }

    private static func suggestion(_ text: String, _ words: [String.Index], _ k: Int, filters: [SearchFilter],
                                   kind: SearchFilter.Kind, title: String, accessibilityLabel: String, slot: Int?,
                                   emoji: String?, count: Int?) -> SearchSuggestion {
        var startWord = words.count - k
        // Take a joining word right before ("with", "on").
        if startWord > 0 {
            let prev = words[startWord - 1]..<words[startWord]
            let word = SearchFold.fold(String(text[prev]).trimmingCharacters(in: .whitespaces))
            if joiningWords.contains(word) { startWord -= 1 }
        }
        let replaced = words[startWord]..<text.endIndex
        let before = text[text.startIndex..<replaced.lowerBound]
        let remaining = before.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return SearchSuggestion(filters: filters, kind: kind, title: title, accessibilityLabel: accessibilityLabel,
                                slot: slot, emoji: emoji, count: count, replacedRange: replaced,
                                remainingText: remaining)
    }

    private static func countText(_ n: Int) -> String { n == 1 ? "1 recording" : "\(n) recordings" }
}
