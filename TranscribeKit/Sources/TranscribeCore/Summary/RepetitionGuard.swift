import Foundation

/// Spots a model stuck in a loop while its answer streams (`summaries-engine.md` "Per call"), so the call can be
/// cancelled early instead of filling its whole response budget. Two signs, either one trips it:
///
/// - **sentence**: one sentence of at least `minSentenceLength` letters and digits (compared without case, accents,
///   punctuation or spacing) appears `sentenceRepeats` times. A sentence ends at `.`, `!`, `?` or `…` followed by a
///   space or the end of the text, or at a line break.
/// - **run**: the text ends with `runRepeats` copies of one stretch of at least `minRunLength` characters (whitespace
///   runs count as one space; the last copy may lack its final character, the space trimmed off the end). This
///   catches loops without sentence punctuation, such as a repeated list.
///
/// `Hit.kept` is the text up to the first repeat: everything before the second copy.
public struct RepetitionGuard: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable { case sentence, run }

    public struct Hit: Sendable, Equatable {
        public var kind: Kind
        /// The text before the first repeat began, trailing whitespace trimmed.
        public var kept: String
        public init(kind: Kind, kept: String) { self.kind = kind; self.kept = kept }
    }

    public var isEnabled: Bool
    public var minSentenceLength: Int
    public var sentenceRepeats: Int
    public var minRunLength: Int
    public var runRepeats: Int

    public init(isEnabled: Bool = true, minSentenceLength: Int = 20, sentenceRepeats: Int = 3,
                minRunLength: Int = 40, runRepeats: Int = 3) {
        self.isEnabled = isEnabled; self.minSentenceLength = minSentenceLength
        self.sentenceRepeats = max(2, sentenceRepeats); self.minRunLength = max(1, minRunLength)
        self.runRepeats = max(2, runRepeats)
    }

    /// The design's values: a 20-character sentence three times, or three copies of a 40-character run.
    public static let standard = RepetitionGuard()
    /// Never trips.
    public static let off = RepetitionGuard(isEnabled: false)

    /// The repeat in `text`, if any. When both signs trip, the sentence wins: its cut falls on a sentence end, where
    /// a run's may fall a character or two before it (a run's copies can start anywhere in the loop).
    public func check(_ text: String) -> Hit? {
        guard isEnabled, !text.isEmpty else { return nil }
        return sentenceHit(text) ?? runHit(text)
    }

    /// Consumes a stream of snapshots (each the whole answer so far), checking every one. Returns as soon as the
    /// guard trips, which stops the iteration and so cancels the stream; else the last snapshot. Errors from the
    /// stream are rethrown as they are.
    public func watch<Snapshots: AsyncSequence>(_ snapshots: Snapshots) async throws -> GenerationResult
    where Snapshots.Element == String {
        var last = ""
        for try await snapshot in snapshots {
            last = snapshot
            if let hit = check(snapshot) { return GenerationResult(text: hit.kept, repetition: hit.kind) }
        }
        return GenerationResult(text: last)
    }

    // MARK: Sentences

    private static let terminators: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]

    private func sentenceHit(_ text: String) -> Hit? {
        var seen: [String: [String.Index]] = [:]
        var start = text.startIndex
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            var end = text.index(after: i)
            let isEnd: Bool
            if c.isNewline {
                isEnd = true
            } else if Self.terminators.contains(c) {
                while end < text.endIndex, Self.terminators.contains(text[end]) { end = text.index(after: end) }
                isEnd = end == text.endIndex || text[end].isWhitespace
            } else {
                isEnd = false
            }
            if isEnd {
                let sentence = text[start..<end]
                let key = Self.normalise(sentence)
                if key.count >= minSentenceLength {
                    let first = sentence.firstIndex(where: { !$0.isWhitespace }) ?? sentence.startIndex
                    seen[key, default: []].append(first)
                    if let starts = seen[key], starts.count >= sentenceRepeats {
                        return Hit(kind: .sentence, kept: Self.trimmedEnd(text[..<starts[1]]))
                    }
                }
                start = end
            }
            i = end
        }
        return nil
    }

    /// Letters and digits only, folded for case and accents, words joined by one space.
    static func normalise(_ s: Substring) -> String {
        let folded = String(s).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var out = ""
        var gap = false
        for ch in folded {
            if ch.isLetter || ch.isNumber {
                if gap && !out.isEmpty { out.append(" ") }
                gap = false
                out.append(ch)
            } else {
                gap = true
            }
        }
        return out
    }

    // MARK: Runs

    private func runHit(_ text: String) -> Hit? {
        // Whitespace runs collapsed to one space, each character mapped back to where it is in `text`.
        var chars: [Character] = []
        var origin: [String.Index] = []
        var lastWasSpace = false
        for idx in text.indices {
            let c = text[idx]
            if c.isWhitespace || c.isNewline {
                if !lastWasSpace && !chars.isEmpty { chars.append(" "); origin.append(idx) }
                lastWasSpace = true
            } else {
                chars.append(c); origin.append(idx); lastWasSpace = false
            }
        }
        while chars.last == " " { chars.removeLast(); origin.removeLast() }
        let n = chars.count
        guard runRepeats * minRunLength - 1 <= n else { return nil }
        for p in minRunLength...((n + 1) / runRepeats) {
            // Characters at the end that equal the one `p` before: the periodic stretch is `matches + p` long.
            var matches = 0
            while matches < n - p, chars[n - 1 - matches] == chars[n - 1 - matches - p] { matches += 1 }
            if matches + p >= runRepeats * p - 1 {
                let stretchStart = n - (matches + p)
                let secondCopy = stretchStart + p
                return Hit(kind: .run, kept: Self.trimmedEnd(text[..<origin[secondCopy]]))
            }
        }
        return nil
    }

    private static func trimmedEnd(_ s: Substring) -> String {
        var s = s
        while let last = s.last, last.isWhitespace || last.isNewline { s.removeLast() }
        return String(s)
    }
}
