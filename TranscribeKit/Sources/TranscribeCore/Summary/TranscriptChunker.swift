import Foundation

/// A run of whole turns (or the parts of one long turn) that one notes call reads.
public struct TranscriptChunk: Sendable, Equatable {
    public var lines: [SummaryInput.Line]
    /// The exact token count of the chunk's whole prompt, as the counter gave it.
    public var tokens: Int

    public init(lines: [SummaryInput.Line], tokens: Int) { self.lines = lines; self.tokens = tokens }

    /// The lines as the prompt reads them, one per turn.
    public var text: String { TranscriptChunker.render(lines) }
}

/// Cuts a transcript into chunks that fit a token budget (`summaries-engine.md` "Chunking"):
///
/// - lines are packed greedily on turn boundaries, estimating `characters × ratio` tokens (`ratio` starts at 0.30);
/// - each chunk's whole prompt is counted exactly once, by the caller's counter (it wraps the chunk's text in the
///   prompt and asks the model);
/// - a chunk counted over the budget is split at the turn boundary nearest its middle and both halves are counted;
/// - after the first count of a pack estimated at half the budget or more, the ratio becomes the measured one × 1.05
///   and the rest is packed again with it (that pack, when counted over the budget, is packed again too, rather
///   than split); a smaller pack (a short first turn before a long one) would measure mostly the prompt's fixed part;
/// - a turn longer than the budget is split at sentence ends, else at words, and every part keeps the speaker; a
///   word longer than the room (a URL, a pasted blob) is cut into pieces of characters.
///
/// It never crosses a turn: every line ends up whole in exactly one chunk, or split into parts that follow each other,
/// in order. Throws `LanguageError.contextExceeded` only when a part of one word is still counted over the budget
/// (the counter disagrees with every estimate, or the speaker's name alone fills it), and whatever the counter throws.
public struct TranscriptChunker: Sendable {
    public static let startRatio = 0.30
    /// The measured ratio is raised by this much, so the next estimates err on the large side.
    public static let measuredMargin = 1.05

    /// Counts the tokens of the whole prompt for a chunk's text.
    public typealias Counter = @Sendable (String) async throws -> Int

    /// Estimated tokens per character.
    public private(set) var ratio: Double
    /// Whether `ratio` comes from a count yet.
    public private(set) var hasMeasured: Bool

    public init(ratio: Double = TranscriptChunker.startRatio) {
        self.ratio = ratio; self.hasMeasured = false
    }

    /// The chunks of `lines`, each with its exact token count, every count at most `budget`.
    public mutating func chunk(_ lines: [SummaryInput.Line], budget: Int,
                               count: Counter) async throws -> [TranscriptChunk] {
        guard budget > 0 else { throw LanguageError.contextExceeded(limit: max(0, budget), used: 0) }
        var queue = lines[...]
        var chunks: [TranscriptChunk] = []
        while let head = queue.first {
            try Task.checkCancellation()
            // A turn too long for the budget is split into parts with the current ratio.
            if estimate(Self.characters(head)) > budget {
                let parts = splitLong(head, maxCharacters: maxCharacters(budget))
                if parts.count > 1 {
                    queue = (parts + queue.dropFirst())[...]
                    continue
                }
                // Cannot be cut by the estimate (one word, or a name longer than the budget): count it and halve it
                // by its exact count, or report that it does not fit.
                chunks += try await fit([head], budget: budget, count: count)
                queue = queue.dropFirst()
                continue
            }
            var taken = 1
            var characters = Self.characters(head)
            while taken < queue.count {
                let next = characters + 1 + Self.characters(queue[queue.startIndex + taken])
                guard estimate(next) <= budget else { break }
                characters = next
                taken += 1
            }
            let candidate = Array(queue.prefix(taken))
            // Only a pack estimated at half the budget or more sets the ratio: the prompt's fixed part would make
            // a short first turn's ratio far too high, and every later chunk half empty.
            if !hasMeasured && estimate(characters) * 2 >= budget {
                let tokens = try await count(Self.render(candidate))
                hasMeasured = true
                if tokens > 0, characters > 0 {
                    ratio = Double(tokens) / Double(characters) * Self.measuredMargin
                }
                guard tokens <= budget else { continue }   // packed again from here with the measured ratio
                chunks.append(TranscriptChunk(lines: candidate, tokens: tokens))
            } else {
                chunks += try await fit(candidate, budget: budget, count: count)
            }
            queue = queue.dropFirst(taken)
        }
        return chunks
    }

    /// Counts `lines`; over the budget, splits at the turn boundary nearest the middle (one long line: at the
    /// sentence, else the word, nearest its middle) and fits each half.
    private func fit(_ lines: [SummaryInput.Line], budget: Int, count: Counter) async throws -> [TranscriptChunk] {
        try Task.checkCancellation()
        let tokens = try await count(Self.render(lines))
        if tokens <= budget { return [TranscriptChunk(lines: lines, tokens: tokens)] }
        let halves: ([SummaryInput.Line], [SummaryInput.Line])
        if lines.count >= 2 {
            let cut = Self.middleBoundary(lines)
            halves = (Array(lines[..<cut]), Array(lines[cut...]))
        } else if let (a, b) = Self.halve(lines[0]) {
            halves = ([a], [b])
        } else {
            throw LanguageError.contextExceeded(limit: budget, used: tokens)
        }
        return try await fit(halves.0, budget: budget, count: count)
            + fit(halves.1, budget: budget, count: count)
    }

    // MARK: Estimates

    private func estimate(_ characters: Int) -> Int { Int((Double(characters) * ratio).rounded(.up)) }

    /// The most characters a part of a long turn may have under the current ratio.
    private func maxCharacters(_ budget: Int) -> Int { max(1, Int(Double(budget) / ratio)) }

    static func characters(_ line: SummaryInput.Line) -> Int { line.rendered.count }

    static func render(_ lines: [SummaryInput.Line]) -> String { lines.map(\.rendered).joined(separator: "\n") }

    /// The index (1..<count) whose cut leaves the two sides' characters closest to equal.
    static func middleBoundary(_ lines: [SummaryInput.Line]) -> Int {
        let sizes = lines.map { characters($0) + 1 }
        let total = sizes.reduce(0, +)
        var best = 1
        var bestGap = Int.max
        var before = 0
        for cut in 1..<lines.count {
            before += sizes[cut - 1]
            let gap = abs(2 * before - total)
            if gap < bestGap { bestGap = gap; best = cut }
        }
        return best
    }

    // MARK: Long turns

    /// One turn cut into parts of at most `maxCharacters` rendered characters: whole sentences where they fit, else
    /// words, else characters; each part keeps the speaker.
    func splitLong(_ line: SummaryInput.Line, maxCharacters: Int) -> [SummaryInput.Line] {
        let prefix = SummaryInput.Line(speaker: line.speaker, text: "").rendered.count
        let room = max(1, maxCharacters - prefix)
        var parts: [String] = []
        var current = ""
        func flush() { if !current.isEmpty { parts.append(current); current = "" } }
        for sentence in Self.sentences(line.text) {
            if sentence.count > room {
                flush()
                parts += Self.pack(Self.words(sentence), room: room)
                continue
            }
            if current.isEmpty {
                current = sentence
            } else if current.count + 1 + sentence.count <= room {
                current += " " + sentence
            } else {
                flush(); current = sentence
            }
        }
        flush()
        return parts.map { SummaryInput.Line(speaker: line.speaker, text: $0) }
    }

    /// Words packed into parts of at most `room` characters; a longer word is cut into pieces.
    private static func pack(_ words: [String], room: Int) -> [String] {
        var parts: [String] = []
        var current = ""
        for word in words {
            var word = word
            while word.count > room {
                if !current.isEmpty { parts.append(current); current = "" }
                parts.append(String(word.prefix(room)))
                word = String(word.dropFirst(room))
            }
            if word.isEmpty { continue }
            if current.isEmpty {
                current = word
            } else if current.count + 1 + word.count <= room {
                current += " " + word
            } else {
                parts.append(current); current = word
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// One line cut in two at the sentence end nearest its middle, else the word nearest it; nil for one word.
    static func halve(_ line: SummaryInput.Line) -> (SummaryInput.Line, SummaryInput.Line)? {
        let sentences = sentences(line.text)
        let pieces = sentences.count >= 2 ? sentences : words(line.text)
        guard pieces.count >= 2 else { return nil }
        let total = pieces.reduce(0) { $0 + $1.count + 1 }
        var best = 1
        var bestGap = Int.max
        var before = 0
        for cut in 1..<pieces.count {
            before += pieces[cut - 1].count + 1
            let gap = abs(2 * before - total)
            if gap < bestGap { bestGap = gap; best = cut }
        }
        return (SummaryInput.Line(speaker: line.speaker, text: pieces[..<best].joined(separator: " ")),
                SummaryInput.Line(speaker: line.speaker, text: pieces[best...].joined(separator: " ")))
    }

    /// Sentences of one line (lines are already on one line): a sentence ends at `.`, `!`, `?` or `…` (and any run
    /// of them, with closing quotes or brackets) followed by a space.
    static func sentences(_ text: String) -> [String] {
        let enders: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
        let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»"]
        var out: [String] = []
        var current = ""
        var chars = text.makeIterator()
        var pendingEnd = false
        while let c = chars.next() {
            if c.isWhitespace {
                if pendingEnd {
                    let s = current.trimmingCharacters(in: .whitespaces)
                    if !s.isEmpty { out.append(s) }
                    current = ""
                    pendingEnd = false
                    continue
                }
                current.append(c)
                continue
            }
            if enders.contains(c) {
                pendingEnd = true
            } else if !(pendingEnd && closers.contains(c)) {
                pendingEnd = false
            }
            current.append(c)
        }
        let s = current.trimmingCharacters(in: .whitespaces)
        if !s.isEmpty { out.append(s) }
        return out
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }
}
