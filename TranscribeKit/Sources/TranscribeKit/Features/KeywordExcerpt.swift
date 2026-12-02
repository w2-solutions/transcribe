import Foundation
import TranscribeCore

/// A result row's excerpt while a keyword is active (redesign round 3): about 90 characters of the transcript around
/// the first match, cut at word boundaries, with "…" where cut, and the match's range inside it.
public struct KeywordExcerpt: Equatable, Sendable {
    /// "…the supplier quotes came back on Friday, so that item is done…" (one line: line breaks become spaces).
    public var text: String
    /// The match inside `text`.
    public var matchRange: Range<String.Index>

    /// The text before the match, the match itself and the text after it, for `Text(before) + Text(match).bold() + …`.
    public var parts: (before: String, match: String, after: String) {
        (String(text[..<matchRange.lowerBound]), String(text[matchRange]), String(text[matchRange.upperBound...]))
    }

    /// About how long an excerpt is, in characters, the ellipses not counted.
    public static let targetLength = 90
    /// About how much of it comes before the match.
    public static let leadLength = 30

    /// The excerpt around the first match of `keyword` in `text` (case and diacritics ignored, the keyword trimmed),
    /// or nil when there is none.
    public static func make(in text: String, keyword: String) -> KeywordExcerpt? {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, let match = SearchFold.firstRange(of: term, in: text) else { return nil }
        return make(in: text, match: match)
    }

    /// The excerpt around `match`, a range of `text`.
    static func make(in text: String, match: Range<String.Index>) -> KeywordExcerpt {
        let matchLength = text.distance(from: match.lowerBound, to: match.upperBound)
        let lead = Swift.max(0, Swift.min(leadLength, (targetLength - matchLength) / 2 + 10))
        let trail = Swift.max(0, targetLength - matchLength - lead)

        // Start: back `lead` characters, then forward to the start of a word (unless at the text's start).
        var start = text.index(match.lowerBound, offsetBy: -lead, limitedBy: text.startIndex) ?? text.startIndex
        if start > text.startIndex, !text[text.index(before: start)].isWhitespace {
            if let space = text[start..<match.lowerBound].firstIndex(where: \.isWhitespace) {
                start = text.index(after: space)
            } else {
                start = match.lowerBound
            }
        }
        // End: forward `trail` characters, then back to the end of a word (unless at the text's end).
        var end = text.index(match.upperBound, offsetBy: trail, limitedBy: text.endIndex) ?? text.endIndex
        if end < text.endIndex, !text[end].isWhitespace {
            if let space = text[match.upperBound..<end].lastIndex(where: \.isWhitespace) {
                end = space
            } else {
                end = match.upperBound
            }
        }
        let before = flatten(text[start..<match.lowerBound], trimLeading: true)
        let matched = flatten(text[match], trimLeading: false)
        let after = flatten(text[match.upperBound..<end], trimLeading: false, trimTrailing: true)
        let lead1 = (start > text.startIndex ? "…" : "") + before
        let full = lead1 + matched + after + (end < text.endIndex ? "…" : "")
        let lo = full.index(full.startIndex, offsetBy: lead1.count)
        let hi = full.index(lo, offsetBy: matched.count)
        return KeywordExcerpt(text: full, matchRange: lo..<hi)
    }

    /// Runs of whitespace (line breaks between turns too) become one space.
    private static func flatten(_ s: Substring, trimLeading: Bool, trimTrailing: Bool = false) -> String {
        var out = ""
        var lastWasSpace = false
        for c in s {
            if c.isWhitespace {
                if !lastWasSpace { out.append(" ") }
                lastWasSpace = true
            } else {
                out.append(c)
                lastWasSpace = false
            }
        }
        if trimLeading { while out.first == " " { out.removeFirst() } }
        if trimTrailing { while out.last == " " { out.removeLast() } }
        return out
    }
}

/// The transcript text excerpts are cut from, kept for the last few recordings asked about, so a visible row decodes
/// its transcript at most once per keyword session.
///
/// An excerpt is only ever made from what Find in transcript can reach (`TranscriptViewState.searchHits`): one turn's
/// text at a time, with filler words left out when the transcript hides them. So a row shows an excerpt exactly when
/// opening it with Find shows a match (a filler such as "um" with fillers hidden, or words across a change of speaker,
/// give no excerpt and open the transcript without Find).
///
/// Cheap per visible row: a recording whose `searchText` (already in memory with the row) does not contain the keyword
/// returns nil at once (the keyword then matched a tag); a one-word keyword inside `previewText` (the transcript's
/// first 200 characters, turns joined by spaces) is cut from it without decoding while fillers show; only otherwise is
/// `transcriptData` decoded, reading the turns' word texts only, and the text is cached by recording id and data size
/// (an LRU of `capacity` entries).
@MainActor
public final class KeywordExcerptCache {
    public static let shared = KeywordExcerptCache()

    public let capacity: Int
    private var texts: [UUID: Entry] = [:]
    private var order: [UUID] = []
    /// How many transcripts were decoded (tests).
    public private(set) var decodeCount = 0

    private struct Entry {
        let size: Int
        let text: String
        /// `text` with filler words removed, made the first time it is asked for.
        var withoutFillers: String?
    }

    public init(capacity: Int = 48) { self.capacity = Swift.max(1, capacity) }

    /// The excerpt of `recording`'s transcript around the first match of `keyword` that Find in transcript would
    /// show, or nil when Find would find nothing there (the match was in the title, a name or a tag, was a filler
    /// word the transcript hides, or ran across two turns: show the usual preview).
    /// - Parameter hideFillers: the transcript's "Remove filler words" setting.
    public func excerpt(for recording: Recording, keyword: String, hideFillers: Bool = false) -> KeywordExcerpt? {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, !term.contains(where: \.isNewline), Self.mayContain(recording.searchText, term, hideFillers)
        else { return nil }
        // The preview is the transcript's start with turns joined by spaces: a one-word match there (it cannot run
        // across turns) whose excerpt fits inside it is the transcript's first match.
        if !hideFillers, !term.contains(where: \.isWhitespace) {
            let preview = recording.previewText
            if let match = SearchFold.firstRange(of: term, in: preview) {
                let tail = preview.distance(from: match.upperBound, to: preview.endIndex)
                if preview.count < 200 || tail >= KeywordExcerpt.targetLength {
                    return KeywordExcerpt.make(in: preview, match: match)
                }
            }
        }
        guard let text = findableText(of: recording, hideFillers: hideFillers) else { return nil }
        // Turns are separated by line breaks, which a trimmed keyword without one never matches: a match is inside
        // one turn, as Find's.
        return KeywordExcerpt.make(in: text, keyword: term)
    }

    /// Whether the transcript can hold `term` at all, from the search text in memory (no decoding). With fillers
    /// hidden the filter joins words a filler stood between and moves its full stop ("thanks, um." → "thanks."), so
    /// each of the term's words is looked for on its own.
    private static func mayContain(_ searchText: String, _ term: String, _ hideFillers: Bool) -> Bool {
        guard hideFillers else { return SearchFold.contains(searchText, term) }
        let words = term.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        return words.allSatisfy { SearchFold.contains(searchText, $0) }
    }

    /// Whether Find in transcript shows at least one match of `keyword` in `recording` (a Library result opens with
    /// Find only then).
    public func findWillMatch(_ recording: Recording, keyword: String, hideFillers: Bool) -> Bool {
        excerpt(for: recording, keyword: keyword, hideFillers: hideFillers) != nil
    }

    /// The transcript as plain text (`TranscriptDocument.plainText`: each turn's words joined by spaces, turns by line
    /// breaks; empty when there are no turns, as Find then has nothing to search), cached.
    public func transcriptText(of recording: Recording) -> String? {
        entry(of: recording)?.text
    }

    /// The text Find searches: `transcriptText`, with filler words removed turn by turn when they are hidden.
    func findableText(of recording: Recording, hideFillers: Bool) -> String? {
        guard var e = entry(of: recording) else { return nil }
        guard hideFillers else { return e.text }
        if let filtered = e.withoutFillers { return filtered }
        let filtered = FillerWordFilter.filter(e.text)
        e.withoutFillers = filtered
        texts[recording.id] = e
        return filtered
    }

    private func entry(of recording: Recording) -> Entry? {
        guard let data = recording.transcriptData else { return nil }
        if let hit = texts[recording.id], hit.size == data.count {
            touch(recording.id)
            return hit
        }
        guard let decoded = try? JSONDecoder().decode(TextOnly.self, from: data) else { return nil }
        decodeCount += 1
        let text = decoded.turns.map { $0.words.map(\.text).joined(separator: " ") }.joined(separator: "\n")
        let e = Entry(size: data.count, text: text)
        texts[recording.id] = e
        touch(recording.id)
        while order.count > capacity { texts[order.removeFirst()] = nil }
        return e
    }

    /// Forgets every cached transcript.
    public func removeAll() {
        texts = [:]
        order = []
    }

    private func touch(_ id: UUID) {
        order.removeAll { $0 == id }
        order.append(id)
    }

    /// The parts of a `TranscriptDocument` an excerpt needs.
    private struct TextOnly: Decodable {
        struct Word: Decodable { let text: String }
        struct Turn: Decodable { let words: [Word] }
        let turns: [Turn]
    }
}
