import Foundation
import Synchronization
import Testing
@testable import TranscribeCore

/// Chunks never cross a turn, fit the budget by exact count, and each is counted once
/// (`summaries-engine.md` "Chunking").
@Suite struct TranscriptChunkerTests {
    typealias Line = SummaryInput.Line

    @Test(arguments: [4096, 8192])
    func chunksNeverCrossATurnAndFitTheBudgetAt4KAnd8K(contextSize: Int) async throws {
        let budget = TokenBudget(contextSize: contextSize, instructionTokens: 300).chunkBudget
        let lines = Self.conversation(turns: 400, seed: UInt64(contextSize))
        let counter = PromptCounter()
        var chunker = TranscriptChunker()
        let chunks = try await chunker.chunk(lines, budget: budget, count: counter.count)

        // Every turn whole, in exactly one chunk, in order.
        #expect(chunks.flatMap(\.lines) == lines)
        #expect(chunks.count > 1)
        for (i, chunk) in chunks.enumerated() {
            #expect(chunk.tokens <= budget)
            #expect(chunk.tokens == PromptCounter.tokens(chunk.text))
            #expect(counter.times(chunk.text) == 1, "chunk \(i) counted \(counter.times(chunk.text)) times")
            // Greedy packing: every chunk but the last is well filled.
            if i < chunks.count - 1 { #expect(chunk.tokens * 10 >= budget * 8, "chunk \(i): \(chunk.tokens)") }
        }
        // The prompt template is small and this counter is 0.25 per character, so the measured ratio × 1.05 is
        // below the 0.30 start.
        #expect(chunker.hasMeasured)
        #expect(chunker.ratio < TranscriptChunker.startRatio && chunker.ratio > 0.25)
        // No text was counted twice.
        #expect(counter.all.count == Set(counter.all).count)
    }

    @Test func aTurnLongerThanTheBudgetIsSplitAtSentences() async throws {
        let sentences = (1...120).map { "Sentence number \($0) is about the supplier quote and the drawings." }
        let long = Line(speaker: "Karan", text: sentences.joined(separator: " "))
        let lines = [Line(speaker: "Liam", text: "Shall we start with the quote?"), long,
                     Line(speaker: "Liam", text: "Thanks, that helps.")]
        let budget = 600
        let counter = PromptCounter()
        var chunker = TranscriptChunker()
        let chunks = try await chunker.chunk(lines, budget: budget, count: counter.count)

        let all = chunks.flatMap(\.lines)
        #expect(all.first == lines[0])
        #expect(all.last == lines[2])
        let parts = Array(all.dropFirst().dropLast())
        #expect(parts.count > 2)
        // Every part keeps the speaker and ends at a sentence end; together they are the turn.
        #expect(parts.allSatisfy { $0.speaker == "Karan" && $0.text.hasSuffix(".") })
        #expect(parts.map(\.text).joined(separator: " ") == long.text)
        for part in parts {
            let partSentences = part.text.components(separatedBy: ". ").count
            #expect(partSentences >= 1)
            #expect(sentences.contains { part.text.hasPrefix($0) })
        }
        for chunk in chunks {
            #expect(chunk.tokens <= budget)
            #expect(counter.times(chunk.text) == 1)
        }
        // The short first turn did not set the ratio (its count is mostly the prompt's fixed part); the first part
        // of the long turn did, so the parts after it are well filled.
        #expect(chunker.ratio < 0.30)
        #expect(chunks.dropFirst().dropLast(2).allSatisfy { $0.tokens * 10 >= budget * 8 })
    }

    @Test func aSentenceLongerThanTheBudgetIsSplitAtWords() async throws {
        let words = (1...700).map { "word\($0)" }
        let long = Line(speaker: "Speaker 3", text: words.joined(separator: " "))
        var chunker = TranscriptChunker()
        let chunks = try await chunker.chunk([long], budget: 400, count: PromptCounter().count)
        let parts = chunks.flatMap(\.lines)
        #expect(parts.count > 1)
        #expect(parts.allSatisfy { $0.speaker == "Speaker 3" })
        #expect(parts.map(\.text).joined(separator: " ") == long.text)   // cut only between words
        #expect(chunks.allSatisfy { $0.tokens <= 400 })
    }

    @Test func overBudgetChunkIsSplitAfterExactCount() async throws {
        // Turns marked DENSE count three times their estimate: a chunk packed by the estimate goes over the budget,
        // and only the exact count shows it.
        var lines = Self.conversation(turns: 40, seed: 7)
        lines += Self.conversation(turns: 30, seed: 8).map { Line(speaker: $0.speaker, text: "DENSE " + $0.text) }
        lines += Self.conversation(turns: 20, seed: 9)
        let budget = 1_000
        let counter = PromptCounter(denseFactor: 3)
        var chunker = TranscriptChunker()
        let chunks = try await chunker.chunk(lines, budget: budget, count: counter.count)

        #expect(chunks.flatMap(\.lines) == lines)
        let emitted = Set(chunks.map(\.text))
        for chunk in chunks {
            #expect(chunk.tokens <= budget)
            #expect(counter.times(chunk.text) == 1)
        }
        // Some packs were counted over the budget, never kept, and split at the turn boundary nearest their middle,
        // both halves counted again.
        let over = counter.all.filter { counter.tokens($0) > budget }
        #expect(!over.isEmpty)
        for text in over {
            #expect(!emitted.contains(text))
            let turns = text.components(separatedBy: "\n")
            guard turns.count >= 2 else { continue }
            let cut = Self.middle(turns)
            #expect(counter.times(turns[..<cut].joined(separator: "\n")) == 1)
            #expect(counter.times(turns[cut...].joined(separator: "\n")) == 1)
        }
    }

    @Test func aFirstChunkCountedOverBudgetIsPackedAgainWithTheMeasuredRatio() async throws {
        // 0.5 tokens per character: the 0.30 start packs a first chunk the count puts over the budget.
        let lines = Self.conversation(turns: 60, seed: 3)
        let counter = PromptCounter(charactersPerToken: 2)
        var chunker = TranscriptChunker()
        let chunks = try await chunker.chunk(lines, budget: 800, count: counter.count)

        let first = try #require(counter.all.first)
        #expect(counter.tokens(first) > 800)
        #expect(!chunks.map(\.text).contains(first))
        #expect(chunks.flatMap(\.lines) == lines)
        #expect(chunks.allSatisfy { $0.tokens <= 800 })
        #expect(chunker.ratio > 0.5)
    }

    /// A word longer than the room (a URL, a pasted blob) is cut into pieces of characters, so a summary of a
    /// transcript holding one is not refused.
    @Test func aWordLongerThanTheBudgetIsCutIntoPieces() async throws {
        let blob = String((0..<5_000).map { i in Character(UnicodeScalar(UInt8(97 + i % 26))) })
        let lines = [Line(speaker: "Liam", text: "Here is the link."), Line(speaker: "Karan", text: blob),
                     Line(speaker: "Liam", text: "Thanks.")]
        let budget = 400
        let counter = PromptCounter()
        var chunker = TranscriptChunker()
        let chunks = try await chunker.chunk(lines, budget: budget, count: counter.count)

        let all = chunks.flatMap(\.lines)
        #expect(all.first == lines[0])
        #expect(all.last == lines[2])
        let pieces = Array(all.dropFirst().dropLast())
        #expect(pieces.count >= 4)
        #expect(pieces.allSatisfy { $0.speaker == "Karan" })
        #expect(pieces.map(\.text).joined() == blob)
        for chunk in chunks {
            #expect(chunk.tokens <= budget)
            #expect(chunk.tokens == PromptCounter.tokens(chunk.text))
        }
    }

    /// Throws only when a piece of one word is still counted over the budget: the counter disagrees with every
    /// estimate, or the speaker's name alone fills the budget.
    @Test func aPieceThatCannotFitThrowsContextExceeded() async {
        var chunker = TranscriptChunker()
        let line = Line(speaker: "Karan", text: String(repeating: "x", count: 50))
        await #expect(throws: LanguageError.contextExceeded(limit: 10, used: 1_000)) {
            // The counter says every prompt is far over: cutting runs out at one character.
            _ = try await chunker.chunk([line], budget: 10, count: { _ in 1_000 })
        }
    }

    @Test func noLinesNoChunks() async throws {
        var chunker = TranscriptChunker()
        let chunks = try await chunker.chunk([], budget: 1_000, count: PromptCounter().count)
        #expect(chunks.isEmpty)
        #expect(!chunker.hasMeasured)
    }

    // MARK: Helpers

    /// The turn index whose cut leaves both sides' characters (each line plus its line break) closest to equal.
    static func middle(_ turns: [String]) -> Int {
        let sizes = turns.map { $0.count + 1 }
        let total = sizes.reduce(0, +)
        var best = 1, bestGap = Int.max, before = 0
        for cut in 1..<turns.count {
            before += sizes[cut - 1]
            if abs(2 * before - total) < bestGap { bestGap = abs(2 * before - total); best = cut }
        }
        return best
    }

    /// A deterministic conversation: three speakers, one to six sentences per turn.
    static func conversation(turns: Int, seed: UInt64) -> [Line] {
        var rng = SeededGenerator(seed: seed)
        let speakers = ["Karan", "Liam", "Speaker 3"]
        let words = ["quote", "supplier", "drawings", "Friday", "budget", "site", "visit", "plan", "agreed", "send",
                     "the", "and", "we", "will", "next", "week", "costs", "team", "review", "meeting", "room"]
        return (0..<turns).map { i in
            let sentences = (0..<Int.random(in: 1...6, using: &rng)).map { _ in
                let count = Int.random(in: 5...18, using: &rng)
                let s = (0..<count).map { _ in words[Int.random(in: 0..<words.count, using: &rng)] }
                    .joined(separator: " ")
                return s.prefix(1).uppercased() + s.dropFirst() + "."
            }
            return Line(speaker: speakers[i % speakers.count], text: sentences.joined(separator: " "))
        }
    }
}

/// Counts a chunk's whole prompt: a short template plus the chunk, `charactersPerToken` per token, rounded up; a
/// turn marked DENSE counts `denseFactor` times. Records every text it was asked about.
private final class PromptCounter: Sendable {
    static let template = "Write notes on this part of a conversation.\n\n"
    let charactersPerToken: Int
    let denseFactor: Int
    private let counted = Mutex<[String]>([])

    init(charactersPerToken: Int = 4, denseFactor: Int = 1) {
        self.charactersPerToken = charactersPerToken; self.denseFactor = denseFactor
    }

    static func tokens(_ text: String) -> Int { PromptCounter().tokens(text) }

    func tokens(_ text: String) -> Int {
        let base = (Self.template.count + text.count + charactersPerToken - 1) / charactersPerToken
        let dense = text.components(separatedBy: "\n").filter { $0.contains("DENSE") }
            .reduce(0) { $0 + ($1.count + charactersPerToken - 1) / charactersPerToken }
        return base + dense * (denseFactor - 1)
    }

    var count: TranscriptChunker.Counter {
        { [self] text in
            counted.withLock { $0.append(text) }
            return tokens(text)
        }
    }

    var all: [String] { counted.withLock { $0 } }
    func times(_ text: String) -> Int { counted.withLock { $0.filter { $0 == text }.count } }
}

/// SplitMix64, so the conversations are the same on every run.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
