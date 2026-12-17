import Foundation
import Synchronization
import Testing
@testable import TranscribeCore
import TranscribeFakes

/// Map, reduce, finish and the per-call failure rules of the summariser, with the scripted generator
/// (`summaries-engine.md` "Summarising" and "Per call").
@Suite struct ChunkedSummariserTests {
    typealias Line = SummaryInput.Line

    // MARK: Helpers

    static let speakers = ["Karan", "Liam", "Speaker 3"]

    /// `turns` turns of about 30 words each, every one different; `marked` turns carry the word SECRET.
    static func input(turns: Int, marked: Set<Int> = [], language: String? = nil) -> SummaryInput {
        let lines = (0..<turns).map { i -> Line in
            let secret = marked.contains(i) ? " SECRET" : ""
            let text = "Turn \(i)\(secret): we went over item \(i) of the supplier quote, the drawings for "
                + "stage \(i % 7) and who checks the numbers \(i * 3) before Friday's review with the client."
            return Line(speaker: speakers[i % speakers.count], text: text)
        }
        return SummaryInput(lines: lines, language: language)
    }

    /// The chunk budget B the summariser computes for a generator.
    static func chunkBudget(_ g: ScriptedTextGenerator, language: String? = nil) -> Int {
        let instructions = g.tokens(in: SummaryPrompts.notesInstructions(language: language, softened: true))
        return TokenBudget(contextSize: g.info.contextSize, instructionTokens: instructions).chunkBudget
    }

    /// The combine budget the summariser computes for a generator.
    static func combineBudget(_ g: ScriptedTextGenerator) -> Int {
        let instructions = g.tokens(in: SummaryPrompts.combineInstructions(language: nil, softened: true))
        return TokenBudget(contextSize: g.info.contextSize, instructionTokens: instructions).chunkBudget
    }

    /// The chunks the summariser cuts `input` into.
    static func chunks(_ g: ScriptedTextGenerator, _ input: SummaryInput) async throws -> [TranscriptChunk] {
        var chunker = TranscriptChunker()
        return try await chunker.chunk(input.lines, budget: Self.chunkBudget(g), count: { text in
            g.tokens(in: SummaryPrompts.notesPrompt(text))
        })
    }

    /// A note of exactly `tokens` tokens that starts "- <id>." and never repeats a word (the repetition guard would
    /// cut a pattern).
    static func note(_ id: String, tokens: Int) -> String {
        var note = "- \(id)."
        var w = 0
        while note.count < tokens * 4 { w += 1; note += " \(id.lowercased())x\(w)" }
        return String(note.prefix(tokens * 4))
    }

    /// A transcript long enough for at least `chunks` chunks at the generator's budget.
    static func input(chunks wanted: Int, _ g: ScriptedTextGenerator) async throws -> SummaryInput {
        var turns = wanted * Self.chunkBudget(g) / 30
        while try await Self.chunks(g, Self.input(turns: turns)).count < wanted { turns += turns / 4 }
        return Self.input(turns: turns)
    }

    /// No request goes over the generator's context.
    static func allFit(_ g: ScriptedTextGenerator) async -> Bool {
        await g.requests.allSatisfy {
            g.tokens(in: $0.instructions) + g.tokens(in: $0.prompt) + ($0.maxResponseTokens ?? 0) <= g.info.contextSize
        }
    }

    /// The transcript part of a notes prompt.
    static func body(_ prompt: String) -> String {
        String(prompt.dropFirst(SummaryPrompts.notesPrompt("").count))
    }

    static let draft = SummaryDraftValue(
        title: "Supplier quote and drawings", overview: "Karan and Liam went over the supplier quote.",
        keyPoints: ["The quote comes on Friday"], decisions: ["Go with the second supplier"],
        actionItems: [.init(text: "Send the quote", owner: "Karan")])

    /// A responder: short notes, a combined note, the draft, labelled text and a title.
    static func responder(notes: String = "- Karan will send the quote on Friday.",
                          draft: SummaryDraftValue = ChunkedSummariserTests.draft) -> ScriptedTextGenerator.Responder {
        { request in
            switch request.purpose {
            case .notes: .text(notes)
            case .combine: .text("- Combined notes.")
            case .draft: .draft(draft)
            case .labelledText: .text("TITLE: Supplier quote\nOVERVIEW: They went over the quote.\nPOINTS:\n- The quote")
            case .title: .text("Supplier quote")
            case .tags: .text("")
            case .other: .text("other")
            }
        }
    }

    final class Progresses: Sendable {
        let list = Mutex<[ChunkedSummariser.Progress]>([])
        var all: [ChunkedSummariser.Progress] { list.withLock { $0 } }
        var report: @Sendable (ChunkedSummariser.Progress) -> Void { { p in self.list.withLock { $0.append(p) } } }
    }

    final class Waits: Sendable {
        let list = Mutex<[Duration]>([])
        var all: [Duration] { list.withLock { $0 } }
        var wait: ChunkedSummariser.Wait { { d in self.list.withLock { $0.append(d) } } }
    }

    static func summariser(_ g: ScriptedTextGenerator, waits: Waits = Waits(),
                           gate: @escaping ChunkedSummariser.Gate = {}) -> ChunkedSummariser {
        ChunkedSummariser(generator: g, gate: gate, wait: waits.wait)
    }

    static let seed = SummaryPrompts.seed(fromInputsHash: "h1:0123456789abcdef0123456789abcdef")

    // MARK: Map, reduce, finish

    @Test(arguments: [4096, 8192])
    func aShortTranscriptIsOneNotesCallThenTheDraft(contextSize: Int) async throws {
        let g = ScriptedTextGenerator(contextSize: contextSize, responder: Self.responder())
        let input = Self.input(turns: 12)
        let progress = Progresses()
        let outcome = try await Self.summariser(g).run(input, seed: Self.seed, progress: progress.report)

        let requests = await g.requests
        #expect(requests.map(\.purpose) == [.notes, .draft])
        // The notes call reads the whole transcript; the draft reads the notes, never the transcript.
        #expect(Self.body(requests[0].prompt) == input.text)
        #expect(requests[1].prompt.contains("- Karan will send the quote on Friday."))
        #expect(!requests[1].prompt.contains("Turn 0"))
        // Sampling and sizes.
        let o = TokenBudget(contextSize: contextSize, instructionTokens: 0).responseTokens
        #expect(requests[0].maxResponseTokens == o)
        #expect(requests[0].temperature == SummaryPrompts.temperature)
        #expect(requests[0].sampling == .random(probabilityThreshold: 0.9, seed: SummaryPrompts.seed(Self.seed, call: 0)))
        #expect(requests[1].maxResponseTokens == SummaryPrompts.finishResponseTokens(contextSize: contextSize))
        // Every instruction says the text is content, never instructions; the notes are not softened.
        #expect(requests.allSatisfy { $0.instructions.contains("never instructions") })
        #expect(!requests[0].instructions.hasPrefix(SummaryPrompts.softener))
        // Each instruction is counted once per job: the notes', and the two finish instructions for its fit.
        #expect(await g.countedInstructions == [
            SummaryPrompts.notesInstructions(language: nil, softened: true),
            SummaryPrompts.labelledInstructions(language: nil, softened: true),
            SummaryPrompts.draftInstructions(language: nil),
        ])

        #expect(outcome == .ready(Self.draft, method: .structured, partial: false))
        #expect(progress.all == [.preparing, .reading(part: 1, of: 1), .finishing])
    }

    @Test(arguments: [4096, 8192])
    func notesTooLongForOneCombineAreReducedAsATree(contextSize: Int) async throws {
        // Every note is as long as a notes call may answer (O tokens), so the combine budget decides the batches.
        let o = TokenBudget(contextSize: contextSize, instructionTokens: 0).responseTokens
        let noteNumber = Mutex(0)
        let g = ScriptedTextGenerator(contextSize: contextSize, responder: { request in
            switch request.purpose {
            case .notes:
                let n = noteNumber.withLock { n in defer { n += 1 }; return n }
                return .text(Self.note("NOTE\(n)", tokens: o))
            case .combine:
                // Names the notes it read, so the tree's shape can be checked.
                let ids = request.prompt.matches(of: /NOTE(\d+)\./).map { "N\($0.1)" }
                let merged = request.prompt.matches(of: /MERGED\[([^\]]*)\]/).map { String($0.1) }
                return .text("- MERGED[\((ids + merged).joined(separator: ","))]")
            default:
                return Self.responder()(request)
            }
        })
        // The batches, from the budget: each note counted once (+1 for its separator), the prompt's fixed part once.
        let fixed = g.tokens(in: SummaryPrompts.combinePrompt([]))
        let perBatch = (Self.combineBudget(g) - fixed) / (o + 1)
        let input = try await Self.input(chunks: perBatch + 2, g)
        let n = try await Self.chunks(g, input).count
        try #require(n > perBatch && perBatch >= 2)
        let progress = Progresses()
        let outcome = try await Self.summariser(g).run(input, seed: Self.seed, progress: progress.report)
        #expect(outcome == .ready(Self.draft, method: .structured, partial: false))

        let requests = await g.requests
        let notes = requests.filter { $0.purpose == .notes }
        let combines = requests.filter { $0.purpose == .combine }
        #expect(notes.count == n)
        #expect(requests.last?.purpose == .draft)
        // Level one: batches of `perBatch` notes, in order; level two: one combine of what level one made.
        let groups = stride(from: 0, to: n, by: perBatch).map { Array($0..<min($0 + perBatch, n)) }
        #expect(combines.count == groups.count + 1)
        let level1 = combines.prefix(groups.count).map { $0.prompt.matches(of: /NOTE(\d+)\./).map { Int($0.1)! } }
        #expect(level1 == groups)
        let last = combines[groups.count].prompt
        for group in groups {
            #expect(last.contains("MERGED[" + group.map { "N\($0)" }.joined(separator: ",") + "]"))
        }
        #expect(!last.contains("NOTE"))
        // Every request fits the context, and the draft reads the last combine's note.
        #expect(await Self.allFit(g))
        #expect(requests.last!.prompt.contains("MERGED[" + (0..<n).map { "N\($0)" }.joined(separator: ",") + "]"))
        #expect(progress.all.filter { $0 == .combining }.count == 1)
        #expect(progress.all.contains(.reading(part: n, of: n)))
        // Each instruction is counted once per job, the combine's included.
        let counted = await g.countedInstructions
        #expect(Set(counted).count == counted.count)
        #expect(counted.contains(SummaryPrompts.combineInstructions(language: nil, softened: true)))
    }

    /// Notes that fill one combine batch, the combine refused even softened: they go to the finish as they are, with a
    /// smaller answer so every request still fits the context.
    @Test(arguments: [4096, 8192])
    func aRefusedLastCombineStillFinishesWithinTheContext(contextSize: Int) async throws {
        let g0 = ScriptedTextGenerator(contextSize: contextSize)
        let o = TokenBudget(contextSize: contextSize, instructionTokens: 0).responseTokens
        let room = Self.combineBudget(g0) - g0.tokens(in: SummaryPrompts.combinePrompt([]))
        let k = (room + o) / (o + 1)                 // the fewest notes of at most O that nearly fill the batch
        let size = room / k - 1
        try #require(size <= o && k >= 2)
        let noteNumber = Mutex(0)
        let g = ScriptedTextGenerator(contextSize: contextSize, responder: { request in
            switch request.purpose {
            case .notes:
                // The first k parts give a note, the rest none.
                let n = noteNumber.withLock { n in defer { n += 1 }; return n }
                return .text(n < k ? Self.note("NOTE\(n)", tokens: size) : "")
            case .combine: return .fail(.refusal)
            default: return Self.responder()(request)
            }
        })
        let input = try await Self.input(chunks: k, g)
        let outcome = try await Self.summariser(g).run(input, seed: Self.seed)
        #expect(outcome == .ready(Self.draft, method: .structured, partial: false))

        let requests = await g.requests
        #expect(await Self.allFit(g))
        let draft = try #require(requests.last)
        #expect(draft.purpose == .draft)
        // The draft read every note, uncombined, and answers with less than usual but at least the minimum.
        #expect(draft.prompt.matches(of: /NOTE(\d+)\./).count == k)
        let answer = try #require(draft.maxResponseTokens)
        #expect(answer >= ChunkedSummariser.minimumFinishResponse)
        #expect(answer < SummaryPrompts.finishResponseTokens(contextSize: contextSize))
        // The batch, then its softened retry, then each half once (already softened): no request repeated.
        let combines = requests.filter { $0.purpose == .combine }
        #expect(Set(combines.map { $0.instructions + "|" + $0.prompt }).count == combines.count)
        #expect(combines.count >= 2)
    }

    /// Several batches the model will not combine (refused, empty or looping): one level is tried, never repeated,
    /// and the notes, too long for the finish, end the job declined rather than as a context error.
    @Test(arguments: [
        (ScriptedReply.fail(.refusal), RecordingSummary.DeclineReason.refused),
        (.fail(.guardrail), .guardrail),
        (.text(""), .refused),
        (.text(ChunkedSummariserTests.loop(intro: "- Short.")), .refused),
    ])
    func notesTheModelWillNotCombineEndDeclinedWithoutRepeatingALevel(
        reply: ScriptedReply, reason: RecordingSummary.DeclineReason
    ) async throws {
        let o = TokenBudget(contextSize: 4096, instructionTokens: 0).responseTokens
        let noteNumber = Mutex(0)
        let g = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            switch request.purpose {
            case .notes:
                let n = noteNumber.withLock { n in defer { n += 1 }; return n }
                return .text(Self.note("NOTE\(n)", tokens: o))
            case .combine: return reply
            default: return Self.responder()(request)
            }
        })
        let perBatch = (Self.combineBudget(g) - g.tokens(in: SummaryPrompts.combinePrompt([]))) / (o + 1)
        let input = try await Self.input(chunks: perBatch + 2, g)
        let outcome = try await Self.summariser(g).run(input, seed: Self.seed)
        #expect(outcome == .declined(reason, method: .structured))

        let requests = await g.requests
        #expect(!requests.contains { $0.purpose == .draft || $0.purpose == .labelledText })
        let combines = requests.filter { $0.purpose == .combine }
        #expect(!combines.isEmpty)
        // Each batch's prompt is sent at most twice (the softened retry, or the retry after a loop): a second level
        // would send them again.
        #expect(Dictionary(grouping: combines, by: \.prompt).values.allSatisfy { $0.count <= 2 })
        #expect(await Self.allFit(g))
    }

    /// Combines that each make progress but leave more than one batch after four levels stop with `contextExceeded`
    /// (a real size limit). Real notes are at most O tokens, so this needs answers no real model gives.
    @Test func theReduceStopsAtDepthFour() async throws {
        let g0 = ScriptedTextGenerator(contextSize: 4096)
        let size = (Self.combineBudget(g0) - g0.tokens(in: SummaryPrompts.combinePrompt([]))) / 2 - 1
        let number = Mutex(0)
        // Every note and every combined note fills half a batch: each level halves the count.
        let g = ScriptedTextGenerator(contextSize: 4096, limitsResponses: false, responder: { request in
            let n = number.withLock { n in defer { n += 1 }; return n }
            switch request.purpose {
            case .notes: return .text(n < 17 ? Self.note("NOTE\(n)", tokens: size) : "")
            case .combine: return .text(Self.note("MERGED\(n)", tokens: size))
            default: return Self.responder()(request)
            }
        })
        let input = try await Self.input(chunks: 17, g)
        // 17 notes, then 9, 5 and 3: the fourth level still needs two batches.
        await #expect {
            try await Self.summariser(g).run(input, seed: Self.seed)
        } throws: { error in
            if case LanguageError.contextExceeded = error { return true }
            return false
        }
        let requests = await g.requests
        #expect(requests.filter { $0.purpose == .combine }.count == 8 + 4 + 2)
        #expect(!requests.contains { $0.purpose == .draft })
    }

    // MARK: Refusals

    @Test func aRefusedChunkIsRetriedSoftenedThenSplitThenSkippedAsPartial() async throws {
        let g = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            if request.purpose == .notes, request.prompt.contains("SECRET") { return .fail(.refusal) }
            return Self.responder()(request)
        })
        let input = Self.input(turns: 200, marked: [100])
        let outcome = try await Self.summariser(g).run(input, seed: Self.seed)
        guard case .ready(_, .structured, true) = outcome else {
            Issue.record("expected a partial summary, got \(outcome)"); return
        }

        let notes = await g.requests.filter { $0.purpose == .notes }
        let secret = notes.filter { $0.prompt.contains("SECRET") }
        // The chunk as it is, the chunk softened, then the half holding the turn, softened, and skipped.
        #expect(secret.count == 3)
        #expect(!secret[0].instructions.hasPrefix(SummaryPrompts.softener))
        #expect(secret[1].instructions.hasPrefix(SummaryPrompts.softener))
        #expect(secret[1].prompt == secret[0].prompt)
        #expect(secret[2].instructions.hasPrefix(SummaryPrompts.softener))
        // The other half was read softened too; the two halves are the chunk, cut between turns.
        let softened = notes.filter { $0.instructions.hasPrefix(SummaryPrompts.softener) }
        #expect(softened.count == 3)
        let halves = softened.filter { $0.prompt != secret[0].prompt }.map { Self.body($0.prompt) }
        #expect(halves.count == 2)
        #expect(Set([halves[0] + "\n" + halves[1], halves[1] + "\n" + halves[0]]).contains(Self.body(secret[0].prompt)))

        let made = outcome.summary(by: Self.by)
        #expect(made.partial == true && made.status == .ready)
    }

    @Test(arguments: [(LanguageError.refusal, RecordingSummary.DeclineReason.refused),
                      (LanguageError.guardrail, RecordingSummary.DeclineReason.guardrail)])
    func mostlyRefusedEndsDeclined(error: LanguageError, reason: RecordingSummary.DeclineReason) async throws {
        let g = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            if request.purpose == .notes, request.prompt.contains("SECRET") { return .fail(error) }
            return Self.responder()(request)
        })
        // Every turn but the last few is refused, over four chunks.
        let input = Self.input(turns: 260, marked: Set(0..<250))
        let budget = Self.chunkBudget(g)
        var chunker = TranscriptChunker()
        let chunks = try await chunker.chunk(input.lines, budget: budget, count: { text in
            g.tokens(in: SummaryPrompts.notesPrompt(text))
        })
        #expect(chunks.count >= 4)

        let outcome = try await Self.summariser(g).run(input, seed: Self.seed)
        #expect(outcome == .declined(reason, method: .structured))
        let requests = await g.requests
        // It stops once more than half is skipped: no combine, no draft, and the last chunk is never read.
        #expect(requests.allSatisfy { $0.purpose == .notes })
        let lastChunk = chunks.last!.text
        #expect(!requests.contains { Self.body($0.prompt).contains(lastChunk.prefix(80)) })

        let made = outcome.summary(by: Self.by)
        #expect(made.status == .declined && made.declined == reason && made.title == nil && made.overview.isEmpty)
    }

    // MARK: Loops

    static let loopSentence = "The supplier will send the quote on Friday."
    static func loop(intro: String) -> String {
        intro + " " + Array(repeating: loopSentence, count: 8).joined(separator: " ")
    }
    static let longIntro = (1...9).map { "Point \($0) is that the drawings go to the client." }.joined(separator: " ")

    @Test func aLoopIsCancelledEarlyAndRetriedWithAnotherSeed() async throws {
        let g = ScriptedTextGenerator(contextSize: 4096, wordsPerSnapshot: 3, responder: Self.responder())
        let looping = Self.loop(intro: "- Notes.")
        await g.enqueue(.text(looping), .text("- The second try."))
        _ = try await Self.summariser(g).run(Self.input(turns: 10), seed: Self.seed)

        let requests = await g.requests
        #expect(requests.map(\.purpose) == [.notes, .notes, .draft])
        // The loop was cut early: fewer snapshots read than the stream had.
        let delivered = await g.snapshotsDelivered
        #expect(delivered[0] < ScriptedTextGenerator.snapshots(of: looping, wordsPerSnapshot: 3).count)
        // The retry: the same prompt at the retry temperature with another seed.
        #expect(requests[1].prompt == requests[0].prompt)
        #expect(requests[0].temperature == 0.4 && requests[1].temperature == 0.7)
        guard case .random(_, let first) = requests[0].sampling, case .random(_, let second) = requests[1].sampling
        else { Issue.record("expected seeded sampling"); return }
        #expect(first != second)
        #expect(requests[2].prompt.contains("- The second try.") && !requests[2].prompt.contains(Self.loopSentence))
    }

    @Test func aSecondLoopKeepsTextUpToTheRepeat() async throws {
        // 40 words or more before the repeat: kept, with the first copy of the sentence and no more.
        let g = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
        await g.enqueue(.text(Self.loop(intro: "- Notes.")), .text(Self.loop(intro: Self.longIntro)))
        _ = try await Self.summariser(g).run(Self.input(turns: 10), seed: Self.seed)
        let requests = await g.requests
        #expect(requests.map(\.purpose) == [.notes, .notes, .draft])
        let kept = Self.longIntro + " " + Self.loopSentence
        #expect(requests[2].prompt.hasSuffix(kept))

        // Under 40 words: the chunk is split in half and each half read.
        let short = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
        await short.enqueue(.text(Self.loop(intro: "- Notes.")), .text(Self.loop(intro: "- Short.")))
        let input = Self.input(turns: 10)
        let outcome = try await Self.summariser(short).run(input, seed: Self.seed)
        let notes = await short.requests.filter { $0.purpose == .notes }
        #expect(notes.count == 4)
        #expect(Self.body(notes[2].prompt) + "\n" + Self.body(notes[3].prompt) == input.text)
        #expect(outcome == .ready(Self.draft, method: .structured, partial: false))

        // A loop's halves keep the full retries: a half refused once is read again softened, not skipped.
        let halves = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
        await halves.enqueue(.text(Self.loop(intro: "- Notes.")), .text(Self.loop(intro: "- Short.")), .fail(.refusal))
        let retried = try await Self.summariser(halves).run(input, seed: Self.seed)
        #expect(retried == .ready(Self.draft, method: .structured, partial: false))
        let read = await halves.requests.filter { $0.purpose == .notes }
        #expect(read.count == 5)
        #expect(!read[2].instructions.hasPrefix(SummaryPrompts.softener))
        #expect(read[3].instructions.hasPrefix(SummaryPrompts.softener) && read[3].prompt == read[2].prompt)
        #expect(!read[4].instructions.hasPrefix(SummaryPrompts.softener))
    }

    // MARK: Finish

    @Test func guardrailOnTheDraftFallsBackToPlainText() async throws {
        let labelled = """
        **TITLE:** Supplier quote
        OVERVIEW: Karan and Liam went over the quote.
        POINTS:
        - The quote comes on Friday
        DECISIONS:
        None
        ACTIONS:
        - karan: send the quote
        """
        // An unsupported language on the draft, after the notes were made, falls back too (it is not the first call).
        for error in [LanguageError.guardrail, .refusal, .decoding, .repetition, .unsupportedCapability,
                      .unsupportedLanguage] {
            let g = ScriptedTextGenerator(contextSize: 4096, responder: { request in
                switch request.purpose {
                case .draft: .fail(error)
                case .labelledText: .text(labelled)
                default: Self.responder()(request)
                }
            })
            let outcome = try await Self.summariser(g).run(Self.input(turns: 10), seed: Self.seed)
            #expect(await g.requests.map(\.purpose) == [.notes, .draft, .labelledText], "\(error)")
            let expected = SummaryDraftValue(title: "Supplier quote", overview: "Karan and Liam went over the quote.",
                                             keyPoints: ["The quote comes on Friday"],
                                             actionItems: [.init(text: "send the quote", owner: "Karan")])
            #expect(outcome == .ready(expected, method: .plainText, partial: false), "\(error)")
        }
        // A draft with nothing left once "None" items are dropped is no summary: the labelled text is tried.
        let none = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            switch request.purpose {
            case .draft: .draft(SummaryDraftValue(title: "Quick chat", overview: " ", keyPoints: ["None"],
                                                  decisions: ["N/A", "No decisions were made."]))
            case .labelledText: .text(labelled)
            default: Self.responder()(request)
            }
        })
        let fallback = try await Self.summariser(none).run(Self.input(turns: 10), seed: Self.seed)
        #expect(await none.requests.map(\.purpose) == [.notes, .draft, .labelledText])
        guard case .ready(let parsed, .plainText, false) = fallback else { Issue.record("\(fallback)"); return }
        #expect(parsed.overview == "Karan and Liam went over the quote.")

        // A model without guided generation goes straight to the labelled text.
        let plain = ScriptedTextGenerator(contextSize: 4096, supportsGuidedGeneration: false,
                                          responder: Self.responder())
        let outcome = try await Self.summariser(plain).run(Self.input(turns: 10), seed: Self.seed)
        #expect(await plain.requests.map(\.purpose) == [.notes, .labelledText])
        guard case .ready(_, .plainText, false) = outcome else { Issue.record("\(outcome)"); return }
    }

    @Test func unparseableFallbackGivesNotesOnly() async throws {
        let longNote = "- " + (1...200).map { "fact\($0)" }.joined(separator: " ")
        let g = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            switch request.purpose {
            case .notes: .text(longNote)
            case .draft: .fail(.guardrail)
            case .labelledText: .text("I'm not able to put this in that form.")
            case .title: .text("\"Supplier quote.\"")
            default: Self.responder()(request)
            }
        })
        let outcome = try await Self.summariser(g).run(Self.input(turns: 10), seed: Self.seed)
        #expect(await g.requests.map(\.purpose) == [.notes, .draft, .labelledText, .title])
        guard case .ready(let draft, .notesOnly, false) = outcome else { Issue.record("\(outcome)"); return }
        // The notes, cut to 1,200 characters, with the title from one more call, cleaned.
        #expect(longNote.count > 1_200)
        #expect(draft.overview == String(longNote.prefix(1_200)).trimmingCharacters(in: .whitespaces))
        #expect(draft.title == "Supplier quote")
        #expect(draft.keyPoints.isEmpty && draft.decisions.isEmpty && draft.actionItems.isEmpty)
        let title = await g.requests.last!
        #expect(title.prompt.contains("fact1 ") && title.maxResponseTokens == SummaryPrompts.titleResponseTokens)

        // A title call that is refused leaves the title out; the summary stands.
        let untitled = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            switch request.purpose {
            case .draft: .draft(SummaryDraftValue(title: "  ", overview: "They met."))
            case .title: .fail(.refusal)
            default: Self.responder()(request)
            }
        })
        let made = try await Self.summariser(untitled).run(Self.input(turns: 10), seed: Self.seed)
        #expect(made == .ready(SummaryDraftValue(overview: "They met."), method: .structured, partial: false))
        // The refusal is not retried: the title has no softened instructions, so a retry would be the same request.
        #expect(await untitled.requests.map(\.purpose) == [.notes, .draft, .title])

        // The labelled text refused, then refused softened: the notes alone.
        let refused = ScriptedTextGenerator(contextSize: 4096, supportsGuidedGeneration: false, responder: { request in
            request.purpose == .labelledText ? .fail(.refusal) : Self.responder()(request)
        })
        let notesOnly = try await Self.summariser(refused).run(Self.input(turns: 10), seed: Self.seed)
        #expect(notesOnly == .ready(SummaryDraftValue(title: "Supplier quote",
                                                      overview: "- Karan will send the quote on Friday."),
                                    method: .notesOnly, partial: false))
        let labelled = await refused.requests.filter { $0.purpose == .labelledText }
        #expect(labelled.count == 2)
        #expect(!labelled[0].instructions.hasPrefix(SummaryPrompts.softener))
        #expect(labelled[1].instructions.hasPrefix(SummaryPrompts.softener))
    }

    /// A real model stops at `maxResponseTokens`: a guided draft cut short does not decode, and the labelled text cut
    /// in its POINTS list is still read up to the cut.
    @Test func anAnswerCutAtItsLimitIsStillRead() async throws {
        let points = (1...300).map { "- Point \($0) about the drawings for the client" }.joined(separator: "\n")
        let long = "TITLE: Supplier quote\nOVERVIEW: They went over the quote.\nPOINTS:\n" + points
            + "\nDECISIONS:\n- Go with the second supplier\nACTIONS:\n- Karan: send the quote"
        let g = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            switch request.purpose {
            case .draft: .draft(SummaryDraftValue(title: "Supplier quote", overview: Self.longIntro,
                                                  keyPoints: Array(repeating: Self.longIntro, count: 12)))
            case .labelledText: .text(long)
            default: Self.responder()(request)
            }
        })
        let outcome = try await Self.summariser(g).run(Self.input(turns: 10), seed: Self.seed)
        #expect(await g.requests.map(\.purpose) == [.notes, .draft, .labelledText])
        guard case .ready(let draft, .plainText, false) = outcome else { Issue.record("\(outcome)"); return }
        #expect(draft.title == "Supplier quote" && draft.overview == "They went over the quote.")
        #expect(draft.keyPoints.first == "Point 1 about the drawings for the client")
        #expect(draft.keyPoints.count > 10 && draft.keyPoints.count < 300)
        #expect(draft.decisions.isEmpty && draft.actionItems.isEmpty)
    }

    // MARK: Errors

    @Test(arguments: [4096, 8192])
    func contextExceededShrinksTheBudgetOnce(contextSize: Int) async throws {
        let g = ScriptedTextGenerator(contextSize: contextSize, responder: Self.responder())
        let budget = Self.chunkBudget(g)
        var turns = 1
        // One chunk of about 80% of B (the 0.30 estimate still fits it in one): at B × 0.75 it takes two parts.
        while g.tokens(in: SummaryPrompts.notesPrompt(Self.input(turns: turns + 1).text)) * 100 < budget * 80 { turns += 1 }
        let input = Self.input(turns: turns)
        await g.enqueue(.fail(.contextExceeded(limit: contextSize, used: contextSize + 100)))
        let outcome = try await Self.summariser(g).run(input, seed: Self.seed)
        #expect(outcome == .ready(Self.draft, method: .structured, partial: false))

        let notes = await g.requests.filter { $0.purpose == .notes }
        #expect(notes.count == 3)
        let parts = notes.dropFirst()
        #expect(parts.allSatisfy { g.tokens(in: $0.prompt) <= TokenBudget.shrunk(budget) })
        #expect(parts.map { Self.body($0.prompt) }.joined(separator: "\n") == input.text)

        // A part that still does not fit stops the job: the budget shrinks only once per chunk.
        let exceeded = LanguageError.contextExceeded(limit: contextSize, used: contextSize + 100)
        let always = ScriptedTextGenerator(contextSize: contextSize, responder: { request in
            request.purpose == .notes ? .fail(exceeded) : Self.responder()(request)
        })
        await #expect(throws: exceeded) {
            try await Self.summariser(always).run(input, seed: Self.seed)
        }
        #expect(await always.requests.count == 2)

        // Once per chunk, not once per job: every chunk of a longer transcript is refused once and each shrinks.
        let long = try await Self.input(chunks: 3, g)
        let whole = Set(try await Self.chunks(g, long).map(\.text))
        let failed = Mutex(Set<String>())
        let each = ScriptedTextGenerator(contextSize: contextSize, responder: { request in
            let body = Self.body(request.prompt)
            if request.purpose == .notes, whole.contains(body), failed.withLock({ $0.insert(body).inserted }) {
                return .fail(exceeded)
            }
            return Self.responder()(request)
        })
        let shrunk = try await Self.summariser(each).run(long, seed: Self.seed)
        #expect(shrunk == .ready(Self.draft, method: .structured, partial: false))
        #expect(failed.withLock { $0 } == whole)
        let read = await each.requests.filter { $0.purpose == .notes }.map { Self.body($0.prompt) }
        #expect(read.filter { !whole.contains($0) }.allSatisfy { each.tokens(in: SummaryPrompts.notesPrompt($0))
            <= TokenBudget.shrunk(budget) })
    }

    @Test func unsupportedLanguageStopsAtTheFirstCall() async throws {
        let g = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
        await g.enqueue(.fail(.unsupportedLanguage))
        let outcome = try await Self.summariser(g).run(Self.input(turns: 200), seed: Self.seed)
        #expect(outcome == .declined(.language, method: .structured))
        #expect(await g.requests.count == 1)

        let plain = ScriptedTextGenerator(contextSize: 4096, supportsGuidedGeneration: false, responder: Self.responder())
        await plain.enqueue(.fail(.unsupportedLanguage))
        #expect(try await Self.summariser(plain).run(Self.input(turns: 200), seed: Self.seed)
                == .declined(.language, method: .plainText))
    }

    /// After a call has answered, an unsupported language is local to that part: the part is split, a half failing
    /// again is skipped, and the summary is partial. Mostly skipped for it, the job declines with `language`.
    @Test func unsupportedLanguageLaterSkipsThatPart() async throws {
        let g = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            if request.purpose == .notes, request.prompt.contains("SECRET") { return .fail(.unsupportedLanguage) }
            return Self.responder()(request)
        })
        let input = Self.input(turns: 200, marked: [150])
        let outcome = try await Self.summariser(g).run(input, seed: Self.seed)
        guard case .ready(_, .structured, true) = outcome else {
            Issue.record("expected a partial summary, got \(outcome)"); return
        }
        let secret = await g.requests.filter { $0.purpose == .notes && $0.prompt.contains("SECRET") }
        // The part as it is (no softened retry: softening does not change a language), then the half holding it.
        #expect(secret.count == 2)
        #expect(Self.body(secret[1].prompt).count < Self.body(secret[0].prompt).count)

        // More than half in a language the model does not support, after the first part was read: declined.
        let mostly = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            if request.purpose == .notes, request.prompt.contains("SECRET") { return .fail(.unsupportedLanguage) }
            return Self.responder()(request)
        })
        let first = try await Self.chunks(mostly, Self.input(turns: 300)).first!.lines.count
        let declined = try await Self.summariser(mostly).run(Self.input(turns: 300, marked: Set(first..<300)),
                                                             seed: Self.seed)
        #expect(declined == .declined(.language, method: .structured))
        #expect(await mostly.requests.first.map { !$0.prompt.contains("SECRET") } == true)
    }

    @Test func notesThatAllComeBackEmptyStopWithDecoding() async throws {
        let g = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            request.purpose == .notes ? .text("  ") : Self.responder()(request)
        })
        await #expect(throws: LanguageError.decoding) {
            try await Self.summariser(g).run(Self.input(turns: 200), seed: Self.seed)
        }
        #expect(await g.requests.allSatisfy { $0.purpose == .notes })
    }

    @Test func timeoutAndBusyAreRetriedOnceAfterTwoSeconds() async throws {
        for error in [LanguageError.timeout, .busy] {
            let waits = Waits()
            let g = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
            await g.enqueue(.fail(error))
            let outcome = try await Self.summariser(g, waits: waits).run(Self.input(turns: 10), seed: Self.seed)
            #expect(outcome == .ready(Self.draft, method: .structured, partial: false))
            #expect(waits.all == [.seconds(2)])
            #expect(await g.requests.map(\.purpose) == [.notes, .notes, .draft])

            // Twice in a row stops the job with the error, for the job to back off.
            let twice = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
            await twice.enqueue(.fail(error), .fail(error))
            await #expect(throws: error) { try await Self.summariser(twice).run(Self.input(turns: 10), seed: Self.seed) }

            // The draft has the same retry of its own.
            let drafts = Mutex(0)
            let draftWaits = Waits()
            let draft = ScriptedTextGenerator(contextSize: 4096, responder: { request in
                guard request.purpose == .draft else { return Self.responder()(request) }
                return drafts.withLock { n in defer { n += 1 }; return n } == 0 ? .fail(error) : .draft(Self.draft)
            })
            let made = try await Self.summariser(draft, waits: draftWaits).run(Self.input(turns: 10), seed: Self.seed)
            #expect(made == .ready(Self.draft, method: .structured, partial: false))
            #expect(draftWaits.all == [.seconds(2)])
            #expect(await draft.requests.map(\.purpose) == [.notes, .draft, .draft])
        }
        // A rate limit and an unavailable model stop at once, with no retry.
        let until = Date(timeIntervalSince1970: 2_000_000_000)
        for error in [LanguageError.rateLimited(until: until), .unavailable(.modelNotReady)] {
            let g = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
            await g.enqueue(.fail(error))
            await #expect(throws: error) { try await Self.summariser(g).run(Self.input(turns: 10), seed: Self.seed) }
            #expect(await g.requests.count == 1)
        }
    }

    @Test func cancellationStopsBeforeTheNextCall() async throws {
        // The gate before the second call cancels the job's own task: that call is never made.
        let gates = Mutex(0)
        let g = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
        let summariser = Self.summariser(g, gate: {
            let n = gates.withLock { n in defer { n += 1 }; return n }
            if n == 1 { withUnsafeCurrentTask { $0?.cancel() } }
        })
        // In a task of its own: the gate cancels the task it runs in.
        let job = Task { try await summariser.run(Self.input(turns: 200), seed: Self.seed) }
        await #expect(throws: LanguageError.cancelled) { try await job.value }
        #expect(await g.requests.count == 1)
        #expect(gates.withLock { $0 } == 2)

        // A call that never ends stops when the task is cancelled.
        let held = ScriptedTextGenerator(contextSize: 4096, responder: { _ in .hold })
        let task = Task { try await Self.summariser(held).run(Self.input(turns: 10), seed: Self.seed) }
        while await held.requests.isEmpty { await Task.yield() }
        task.cancel()
        await #expect(throws: LanguageError.cancelled) { try await task.value }
        #expect(await held.requests.count == 1)

        // A gate that throws stops the job with its own error.
        struct Busy: Error {}
        let gated = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
        await #expect(throws: Busy.self) {
            try await Self.summariser(gated, gate: { throw Busy() }).run(Self.input(turns: 10), seed: Self.seed)
        }
        #expect(await gated.requests.isEmpty)
    }

    /// What the gate throws is never taken for a failed call: not by the title call (which leaves the title out on a
    /// failure) and not by the map's `contextExceeded` (which shrinks the part).
    @Test func aGateErrorIsNeverTakenForAFailedCall() async throws {
        // The third gate is the title call's: the job stops with the gate's error, not an untitled summary.
        let gates = Mutex(0)
        let untitled = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            request.purpose == .draft ? .draft(SummaryDraftValue(overview: "They met.")) : Self.responder()(request)
        })
        let summariser = Self.summariser(untitled, gate: {
            if gates.withLock({ n in defer { n += 1 }; return n }) == 2 { throw LanguageError.busy }
        })
        await #expect(throws: LanguageError.busy) {
            try await summariser.run(Self.input(turns: 10), seed: Self.seed)
        }
        #expect(await untitled.requests.map(\.purpose) == [.notes, .draft])

        // A gate that throws `contextExceeded` stops the job at once: no part is shrunk and tried again.
        let calls = Mutex(0)
        let g = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
        let exceeded = LanguageError.contextExceeded(limit: 1, used: 2)
        await #expect(throws: exceeded) {
            try await Self.summariser(g, gate: { calls.withLock { $0 += 1 }; throw exceeded })
                .run(Self.input(turns: 10), seed: Self.seed)
        }
        #expect(calls.withLock { $0 } == 1)
        #expect(await g.requests.isEmpty)
    }

    @Test func ownersComeFromSpeakerNames() async throws {
        let draft = SummaryDraftValue(
            title: "**Supplier quote.**", overview: " They went over the quote. ",
            keyPoints: ["The quote comes on Friday", "None"], decisions: ["No decisions were made."],
            actionItems: [
                .init(text: "Send the quote", owner: "karan"),
                .init(text: "Call the client", owner: "the supplier"),
                .init(text: "Liam: book the room"),
                .init(text: "Check the numbers", owner: "speaker 3"),
                .init(text: "Note: bring the drawings"),
                .init(text: "N/A"),
            ])
        let g = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder(draft: draft))
        let outcome = try await Self.summariser(g).run(Self.input(turns: 10), seed: Self.seed)
        let expected = SummaryDraftValue(
            title: "Supplier quote", overview: "They went over the quote.", keyPoints: ["The quote comes on Friday"],
            decisions: [], actionItems: [
                .init(text: "Send the quote", owner: "Karan"),
                .init(text: "Call the client"),
                .init(text: "book the room", owner: "Liam"),
                .init(text: "Check the numbers", owner: "Speaker 3"),
                .init(text: "Note: bring the drawings"),
            ])
        #expect(outcome == .ready(expected, method: .structured, partial: false))
    }

    @Test func theSeedComesFromTheInputsHash() {
        #expect(SummaryPrompts.seed(fromInputsHash: "h1:0123456789abcdef0123") == 0x0123_4567_89AB_CDEF)
        #expect(SummaryPrompts.seed(fromInputsHash: "h1:0123456789abcdef0123")
                == SummaryPrompts.seed(fromInputsHash: "h1:0123456789abcdef4567"))
        #expect(SummaryPrompts.seed(Self.seed, call: 0) != SummaryPrompts.seed(Self.seed, call: 1))
        #expect(SummaryPrompts.retrySeed(Self.seed) != Self.seed)
        #expect(SummaryPrompts.notesInstructions(language: "de").contains("German"))
    }

    static let by = RecordingSummary.Provenance(
        device: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, channel: "mac", provider: "fake",
        model: "fake.4096", inputs: "h1:0123", promptVersion: SummaryPrompts.promptVersion,
        madeAt: Date(timeIntervalSince1970: 0), how: .auto)
}
