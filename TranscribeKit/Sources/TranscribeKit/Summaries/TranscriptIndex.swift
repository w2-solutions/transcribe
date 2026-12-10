import Foundation
import Synchronization
import TranscribeCore

// What chat reads (`summaries-ui.md` "Decisions: chat engine"): the transcript with times, our own keyword search
// over it, and the two tools a chat over a long transcript gets. No embeddings: none is reliable on iOS 27 without a
// download, so retrieval is word counts (tf × idf) over passages of about 120 words.

/// The transcript a chat reads: one line per turn with its start and end times, named as the summary inputs name it
/// (`SummaryInputs`: a named or auto-labelled speaker's name, else "Speaker N"; filler words removed). Made from a
/// recording here, or by sharing from a shared copy, so chat never needs a `Recording`.
///
/// `SummaryInput` has no times, so chat has its own value (built in M15; the design named `SummaryInput`).
public struct ChatTranscript: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        /// Seconds from the start of the recording.
        public var start: TimeInterval
        /// When the turn ends (never before `start`; `start` when not known).
        public var end: TimeInterval
        public var speaker: String
        /// The turn's text on one line, filler words removed.
        public var text: String
        public init(start: TimeInterval, end: TimeInterval? = nil, speaker: String, text: String) {
            self.start = start; self.end = max(start, end ?? start); self.speaker = speaker; self.text = text
        }
    }

    public var id: String
    public var title: String
    public var date: Date
    /// The recording's length in seconds.
    public var duration: TimeInterval
    public var lines: [Line]
    /// The pinned language (ISO 639-1), or nil when automatic.
    public var language: String?

    public init(id: String, title: String, date: Date, duration: TimeInterval, lines: [Line], language: String?) {
        self.id = id; self.title = title; self.date = date; self.duration = duration; self.lines = lines
        self.language = language
    }

    /// Lines from turns: each text has filler words removed and is put on one line; turns with no text left go.
    public static func lines(turns: [(start: TimeInterval, speaker: String, text: String)]) -> [Line] {
        lines(turns: turns.map { turn -> (start: TimeInterval, end: TimeInterval?, speaker: String, text: String) in
            (start: turn.start, end: nil, speaker: turn.speaker, text: turn.text)
        })
    }

    /// Lines from turns with their end times.
    public static func lines(turns: [(start: TimeInterval, end: TimeInterval?, speaker: String, text: String)])
        -> [Line] {
        turns.compactMap { turn in
            let text = FillerWordFilter.filter(turn.text)
                .split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
            return text.isEmpty ? nil : Line(start: turn.start, end: turn.end, speaker: turn.speaker, text: text)
        }
    }

    /// What a stored recording's chat transcript is made from, read on the main actor without decoding anything (F1,
    /// as the summary inputs' `SummaryInputs.Source`): the recording's stored values, its transcript's JSON and each
    /// speaker's printed name by key. `make(_:)` on it decodes and renders anywhere, so a chat builds its lines and
    /// its index off the main actor.
    public struct Source: Sendable, Equatable {
        public var id: String
        public var title: String
        public var date: Date
        public var duration: TimeInterval
        public var transcriptData: Data?
        /// The pinned language (ISO 639-1), or nil when automatic.
        public var language: String?
        /// The printed name of each speaker key (`SummaryInputs.names`).
        public var names: [String: String]
    }

    /// The cheap part: a stored recording's values and its speakers' names; nothing is decoded.
    @MainActor public static func source(_ r: Recording) -> Source {
        Source(id: r.id.uuidString, title: r.displayTitle, date: r.createdAt, duration: r.duration,
               transcriptData: r.transcriptData, language: r.languageRaw, names: SummaryInputs.names(r))
    }

    /// The expensive part (the transcript's JSON decoded, every turn's filler words removed), callable off the main
    /// actor: the transcript, its speakers named as the summary inputs name them.
    public static func make(_ source: Source) -> ChatTranscript {
        make(source, document: source.transcriptData.flatMap { try? TranscriptDocument.decode($0) })
    }

    /// `make(_:)` with the transcript already decoded from `source.transcriptData`.
    static func make(_ source: Source, document: TranscriptDocument?) -> ChatTranscript {
        let turns = (document?.turns ?? []).map { turn in
            (start: turn.range.start, end: Optional(turn.range.end),
             speaker: turn.effectiveSpeakerKey.flatMap { source.names[$0] } ?? SummaryInputs.unknownSpeakerName,
             text: turn.text)
        }
        return ChatTranscript(id: source.id, title: source.title, date: source.date, duration: source.duration,
                              lines: lines(turns: turns), language: source.language)
    }

    /// A stored recording's transcript, its speakers named as the summary inputs name them (on the main actor: tests;
    /// a chat builds it off the main actor from `source(_:)`).
    @MainActor public static func make(_ r: Recording) -> ChatTranscript {
        make(source(r))
    }

    public var isEmpty: Bool { lines.isEmpty }

    /// Whether turns with these texts leave a line once filler words are removed: what `make` would keep, without
    /// naming the speakers (the transcript screen asks this of the turns it has decoded already).
    public static func hasText(_ texts: some Sequence<String>) -> Bool {
        texts.contains { !FillerWordFilter.filter($0).allSatisfy { $0.isWhitespace || $0.isNewline } }
    }

    /// Long times ("0:00:07") on every line of a recording of an hour or more, as the transcript screen shows them.
    public var usesLongTimes: Bool { DisplayFormat.usesLongTimes(duration: duration) }

    /// "m:ss" (or "h:mm:ss"), as the transcript screen shows a turn's time.
    public func time(_ t: TimeInterval) -> String { DisplayFormat.turnTime(t, longForm: usesLongTimes) }

    /// `[m:ss] Name: text`.
    public func render(_ line: Line) -> String { "[\(time(line.start))] \(line.speaker): \(line.text)" }

    /// Every line rendered, one per turn.
    public func render(_ lines: some Collection<Line>) -> String { lines.map(render).joined(separator: "\n") }

    /// The speakers in order of first appearance.
    public var speakers: [String] {
        var seen = Set<String>()
        return lines.compactMap { seen.insert($0.speaker).inserted ? $0.speaker : nil }
    }

    /// A time written "m:ss", "h:mm:ss" or plain seconds (brackets allowed), or nil.
    public static func parseTime(_ text: String) -> TimeInterval? {
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "[]")))
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) }) else {
            return nil
        }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count, numbers.allSatisfy({ $0 >= 0 }) else { return nil }
        if parts.count > 1, numbers.dropFirst().contains(where: { $0 >= 60 }) { return nil }
        return TimeInterval(numbers.reduce(0) { $0 * 60 + $1 })
    }
}

/// Our own keyword search over a chat transcript (`summaries-ui.md` "TranscriptIndex"): passages of about 120 words,
/// each one speaker's (consecutive turns of one speaker joined, a longer turn split at sentence ends, else at words),
/// folded as the Library search folds (`SearchFold`), with a short English stop list. A passage's score is the sum of
/// tf × idf over the query's words; when the query names a speaker (`names`: a name written with a capital, or a
/// "Speaker 2" label), that name's words are not scored (a person seldom says their own name) and that speaker's
/// passages score (sum + 1) × 2. The top 5 come back in time order.
public struct TranscriptIndex: Sendable {
    public static let passageWords = 120
    public static let topCount = 5

    public struct Passage: Sendable, Equatable {
        public var start: TimeInterval
        /// The end of the passage's last line.
        public var end: TimeInterval
        public var speaker: String
        public var lines: [ChatTranscript.Line]
        public var wordCount: Int { lines.reduce(0) { $0 + TranscriptIndex.wordCount($1.text) } }
    }

    public let transcript: ChatTranscript
    public let passages: [Passage]
    /// Each passage's term counts.
    private let terms: [[String: Int]]
    /// How many passages hold each term.
    private let documentFrequency: [String: Int]

    public init(_ transcript: ChatTranscript) {
        self.transcript = transcript
        passages = Self.passages(transcript.lines)
        terms = passages.map { p in
            var counts: [String: Int] = [:]
            for line in p.lines { for term in Self.terms(line.text) { counts[term, default: 0] += 1 } }
            return counts
        }
        var df: [String: Int] = [:]
        for counts in terms { for term in counts.keys { df[term, default: 0] += 1 } }
        documentFrequency = df
    }

    /// The best `limit` passages for a query, in time order; none when no word of the query is in the transcript.
    public func search(_ query: String, limit: Int = TranscriptIndex.topCount) -> [Passage] {
        let scored = scores(query).enumerated().filter { $0.element > 0 }
        let top = scored.sorted { $0.element != $1.element ? $0.element > $1.element : $0.offset < $1.offset }
            .prefix(limit).map(\.offset)
        return top.sorted().map { passages[$0] }
    }

    /// Every passage's score for a query (tests).
    func scores(_ query: String) -> [Double] {
        let named = Self.namedSpeakers(in: query, among: transcript.speakers)
        let queryTerms = Set(Self.terms(query)).subtracting(named.flatMap(Self.words))
        let n = Double(passages.count)
        return passages.indices.map { i in
            var score = 0.0
            for term in queryTerms {
                guard let tf = terms[i][term], let df = documentFrequency[term] else { continue }
                score += Double(tf) * log(1 + n / Double(df))
            }
            return named.contains(passages[i].speaker) ? (score + 1) * 2 : score
        }
    }

    /// A passage rendered as the chat reads it: one `[m:ss] Name: text` line per turn.
    public func render(_ passage: Passage) -> String { transcript.render(passage.lines) }

    /// The lines said between two times (inclusive): every line that overlaps them, so a turn that began earlier
    /// and is still going is read too.
    public func lines(from: TimeInterval, to: TimeInterval) -> [ChatTranscript.Line] {
        transcript.lines.filter { $0.start <= to && $0.end >= from }
    }

    // MARK: Words

    /// A short English stop list: words too common to tell passages apart.
    static let stopWords: Set<String> = [
        "a", "about", "after", "all", "also", "am", "an", "and", "any", "are", "as", "at", "be", "because", "been",
        "but", "by", "can", "could", "did", "do", "does", "for", "from", "get", "got", "had", "has", "have", "he",
        "her", "him", "his", "how", "i", "if", "in", "into", "is", "it", "its", "just", "like", "me", "my", "no", "not",
        "of", "on", "or", "our", "out", "say", "said", "she", "so", "some", "that", "the", "their", "them", "then",
        "there", "they", "this", "to", "up", "us", "was", "we", "were", "what", "when", "where", "which", "who", "why",
        "will", "with", "would", "you", "your",
    ]

    /// Folded words: lower case, no diacritics, split at anything but letters and digits.
    static func words(_ text: String) -> [String] {
        SearchFold.fold(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// The words a passage is scored by: folded, stop words left out.
    static func terms(_ text: String) -> [String] { words(text).filter { !stopWords.contains($0) } }

    static func wordCount(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    /// The speakers a query names (`names`). When one named name's words are all in another's ("Karan" and
    /// "Karan Shah"), only the longer counts.
    static func namedSpeakers(in query: String, among speakers: [String]) -> Set<String> {
        let all = Set(words(query))
        let capitalised = capitalisedWords(query)
        let matched = speakers.filter { names($0, all: all, capitalised: capitalised) }
        let sets = matched.map { Set(words($0)) }
        return Set(matched.indices.filter { i in
            !sets.indices.contains { j in j != i && sets[i].isStrictSubset(of: sets[j]) }
        }.map { matched[$0] })
    }

    /// Whether a query names a speaker (M15 review). A "Speaker 2" label: both its words, in any case. A person's
    /// name only as a name is written, with a capital (or in a script without case), so "the max budget" never names
    /// Max and "the bill" never names Bill: every word of the name, or the first name ("Karan" for "Karan Shah"). Never
    /// the bare "Speaker" of turns with no speaker, nor a one-word name that is a stop word ("Will").
    static func names(_ speaker: String, all: Set<String>, capitalised: Set<String>) -> Bool {
        let name = words(speaker)
        guard !name.isEmpty, name != words(SummaryInputs.unknownSpeakerName) else { return false }
        if name.count > 1, name[0] == "speaker", name.dropFirst().allSatisfy({ $0.allSatisfy(\.isNumber) }) {
            return name.allSatisfy(all.contains)
        }
        if name.count == 1 { return !stopWords.contains(name[0]) && capitalised.contains(name[0]) }
        if name.allSatisfy(capitalised.contains) { return true }
        guard name[0] != "speaker", !stopWords.contains(name[0]) else { return false }
        return capitalised.contains(name[0])
    }

    /// The folded words of a text that are written with a capital, or in a script without case.
    static func capitalisedWords(_ text: String) -> Set<String> {
        Set(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .filter { word in word.first.map { !$0.isLowercase } ?? false }
            .flatMap { words(String($0)) })
    }

    // MARK: Passages

    static func passages(_ lines: [ChatTranscript.Line]) -> [Passage] {
        var result: [Passage] = []
        for line in lines.flatMap(split) {
            let words = wordCount(line.text)
            if var last = result.last, last.speaker == line.speaker, last.wordCount + words <= passageWords {
                last.lines.append(line)
                last.end = line.end
                result[result.count - 1] = last
            } else {
                result.append(Passage(start: line.start, end: line.end, speaker: line.speaker, lines: [line]))
            }
        }
        return result
    }

    /// A line of more than `passageWords` words in pieces of at most that many, cut at sentence ends where one falls
    /// in the second half of a piece, else at words. Every piece keeps the line's start and end times.
    static func split(_ line: ChatTranscript.Line) -> [ChatTranscript.Line] {
        let words = line.text.split(whereSeparator: \.isWhitespace)
        guard words.count > passageWords else { return [line] }
        var pieces: [ChatTranscript.Line] = []
        var i = 0
        while i < words.count {
            var end = min(i + passageWords, words.count)
            if end < words.count, let cut = (i + passageWords / 2..<end).last(where: { endsSentence(words[$0]) }) {
                end = cut + 1
            }
            pieces.append(ChatTranscript.Line(start: line.start, end: line.end, speaker: line.speaker,
                                              text: words[i..<end].joined(separator: " ")))
            i = end
        }
        return pieces
    }

    private static func endsSentence(_ word: Substring) -> Bool {
        guard let last = word.last else { return false }
        return ".!?…".contains(last)
    }
}

/// The two tools of a chat over a long transcript (`ChatToolbox`), over a `TranscriptIndex`. One retrieval budget per
/// turn (R tokens, `ChatBudget.retrieval`) is shared by the passages injected into the question and every tool
/// output: each takes what remains, cut at a line with "…(more: read a later range)", measured with the session's
/// own counter. With nothing left a tool says so.
public final class TranscriptToolbox: ChatToolbox {
    /// What a cut output ends with.
    public static let moreNote = "…(more: read a later range)"
    /// What a tool answers when the turn's budget is spent.
    public static let noRoom = "(No more room this turn: answer with what you have.)"
    /// Below this many tokens left, nothing more is given.
    static let minimumRoom = 24

    public typealias Counter = @Sendable (String) async throws -> Int

    public let index: TranscriptIndex

    private struct State {
        var remaining = 0
        var counter: Counter?
        var outputs: [String] = []
    }
    private let state = Mutex(State())

    public init(index: TranscriptIndex) { self.index = index }

    /// The counter outputs are measured with (the chat session's `countTokens`). Without one, 1 token per 3
    /// characters, a high estimate.
    public func setCounter(_ counter: @escaping Counter) { state.withLock { $0.counter = counter } }

    /// A new turn: `budget` tokens for its injected passages and tool outputs.
    public func startTurn(budget: Int) {
        state.withLock { $0.remaining = max(0, budget); $0.outputs = [] }
    }

    /// Tokens left this turn.
    public var remaining: Int { state.withLock { $0.remaining } }
    /// Whether a tool can still answer with anything but `noRoom` this turn.
    public var hasRoom: Bool { remaining >= Self.minimumRoom }
    /// What the tools answered this turn, in order (tests).
    public var outputs: [String] { state.withLock { $0.outputs } }

    public func reserve(_ tokens: Int) -> Bool {
        state.withLock { s in
            guard tokens <= s.remaining else { return false }
            s.remaining -= max(0, tokens)
            return true
        }
    }

    public func searchTranscript(query: String) async -> String {
        let passages = index.search(query)
        let output: String
        if passages.isEmpty {
            output = "No passages match \"\(query)\". Try other words, or read a range of times."
        } else {
            output = await fit(passages.map(index.render).joined(separator: "\n\n"))
        }
        state.withLock { $0.outputs.append(output) }
        return output
    }

    public func readTranscript(from: String, to: String) async -> String {
        let output: String
        if let start = ChatTranscript.parseTime(from), let end = ChatTranscript.parseTime(to) {
            let lines = index.lines(from: min(start, end), to: max(start, end))
            let t = index.transcript
            output = lines.isEmpty
                ? "Nothing was said between \(t.time(min(start, end))) and \(t.time(max(start, end))). The recording "
                    + "is \(t.time(t.duration)) long."
                : await fit(t.render(lines))
        } else {
            output = "Write times as m:ss, for example 1:05."
        }
        state.withLock { $0.outputs.append(output) }
        return output
    }

    /// `text` cut to what remains of the turn's budget, at a line where it can, with `moreNote` when cut; the tokens
    /// it takes are spent. `noRoom` when too little is left.
    public func fit(_ text: String) async -> String {
        let (remaining, counter) = state.withLock { ($0.remaining, $0.counter) }
        guard remaining >= Self.minimumRoom else { return Self.noRoom }
        let count: Counter = counter ?? { ($0.count + 2) / 3 }
        func measure(_ s: String) async -> Int { (try? await count(s)) ?? (s.count + 2) / 3 }

        var candidate = text
        var tokens = await measure(candidate)
        if tokens > remaining {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            var keep = Int(Double(lines.count) * Double(remaining) / Double(max(tokens, 1)))
            var fitted: (String, Int)?
            for _ in 0..<6 where keep > 0 {
                let c = lines.prefix(keep).joined(separator: "\n") + "\n" + Self.moreNote
                let n = await measure(c)
                if n <= remaining { fitted = (c, n); break }
                keep = min(keep - 1, Int(Double(keep) * Double(remaining) / Double(n) * 0.9))
            }
            if fitted == nil {
                // Not even one whole line fits: the first one, cut at a word.
                var chars = Int(Double(lines.first?.count ?? 0) * Double(remaining) / Double(max(tokens, 1)))
                for _ in 0..<6 where chars > 0 {
                    let head = String((lines.first ?? "").prefix(chars))
                    let cut = head.lastIndex(where: \.isWhitespace).map { String(head[..<$0]) } ?? head
                    let c = cut + " " + Self.moreNote
                    let n = await measure(c)
                    if n <= remaining { fitted = (c, n); break }
                    chars = min(chars - 1, Int(Double(chars) * Double(remaining) / Double(n) * 0.9))
                }
            }
            guard let fitted else { return Self.noRoom }
            (candidate, tokens) = fitted
        }
        let spent = state.withLock { s -> Bool in
            guard tokens <= s.remaining else { return false }
            s.remaining -= tokens
            return true
        }
        // Another tool spent the room while this one measured: try again with what is left.
        return spent ? candidate : await fit(text)
    }
}
