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
        // The instructions are counted once per job.
        #expect(await g.countedInstructions.count == 1)

        #expect(outcome == .ready(Self.draft, method: .structured, partial: false))
        #expect(progress.all == [.preparing, .reading(part: 1, of: 1), .finishing])
    }

    @Test func notesTooLongForOneCombineAreReducedAsATree() async throws {
        // Each note is 900 tokens: three fit a combine prompt at 4K, four do not.
        let noteNumber = Mutex(0)
        let g = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            switch request.purpose {
            case .notes:
                let n = noteNumber.withLock { n in defer { n += 1 }; return n }
                // 3,600 characters of words that never repeat (the repetition guard would cut a pattern).
                var note = "- NOTE\(n)."
                var w = 0
                while note.count < 3_590 { w += 1; note += " w\(n)x\(w)" }
                return .text(String(note.prefix(3_600)))
            case .combine:
                // Names the notes it read, so the tree's shape can be checked.
                let ids = request.prompt.matches(of: /NOTE(\d+)\./).map { "N\($0.1)" }
                let merged = request.prompt.matches(of: /MERGED\[([^\]]*)\]/).map { String($0.1) }
                return .text("- MERGED[\((ids + merged).joined(separator: ","))]")
            default:
                return Self.responder()(request)
            }
        })
        let input = Self.input(turns: 760)
        var chunker = TranscriptChunker()
        let n = try await chunker.chunk(input.lines, budget: Self.chunkBudget(g), count: { text in
            g.tokens(in: SummaryPrompts.notesPrompt(text))
        }).count
        #expect(n >= 7)
        let progress = Progresses()
        let outcome = try await Self.summariser(g).run(input, seed: Self.seed, progress: progress.report)
        #expect(outcome == .ready(Self.draft, method: .structured, partial: false))

        let requests = await g.requests
        let notes = requests.filter { $0.purpose == .notes }
        let combines = requests.filter { $0.purpose == .combine }
        #expect(notes.count == n)
        #expect(requests.last?.purpose == .draft)
        // Level one: batches of three notes, in order; level two: one combine of what level one made.
        let groups = stride(from: 0, to: n, by: 3).map { Array($0..<min($0 + 3, n)) }
        #expect(combines.count == groups.count + 1)
        let level1 = combines.prefix(groups.count).map { $0.prompt.matches(of: /NOTE(\d+)\./).map { Int($0.1)! } }
        #expect(level1 == groups)
        let last = combines[groups.count].prompt
        for group in groups {
            #expect(last.contains("MERGED[" + group.map { "N\($0)" }.joined(separator: ",") + "]"))
        }
        #expect(!last.contains("NOTE"))
        // Every combine fits the context, and the draft reads the last combine's note.
        for c in combines {
            #expect(g.tokens(in: c.instructions) + g.tokens(in: c.prompt) + (c.maxResponseTokens ?? 0) <= 4096)
        }
        #expect(requests.last!.prompt.contains("MERGED[" + (0..<n).map { "N\($0)" }.joined(separator: ",") + "]"))
        #expect(progress.all.filter { $0 == .combining }.count == 1)
        #expect(progress.all.contains(.reading(part: n, of: n)))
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
        for error in [LanguageError.guardrail, .refusal, .decoding, .repetition, .unsupportedCapability] {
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
        #expect(await untitled.requests.map(\.purpose) == [.notes, .draft, .title, .title])
    }

    // MARK: Errors

    @Test func contextExceededShrinksTheBudgetOnce() async throws {
        let g = ScriptedTextGenerator(contextSize: 4096, responder: Self.responder())
        let budget = Self.chunkBudget(g)
        var turns = 1
        // One chunk of about 80% of B (the 0.30 estimate still fits it in one): at B × 0.75 it takes two parts.
        while g.tokens(in: SummaryPrompts.notesPrompt(Self.input(turns: turns + 1).text)) * 100 < budget * 80 { turns += 1 }
        let input = Self.input(turns: turns)
        await g.enqueue(.fail(.contextExceeded(limit: 4096, used: 4200)))
        let outcome = try await Self.summariser(g).run(input, seed: Self.seed)
        #expect(outcome == .ready(Self.draft, method: .structured, partial: false))

        let notes = await g.requests.filter { $0.purpose == .notes }
        #expect(notes.count == 3)
        let parts = notes.dropFirst()
        #expect(parts.allSatisfy { g.tokens(in: $0.prompt) <= TokenBudget.shrunk(budget) })
        #expect(parts.map { Self.body($0.prompt) }.joined(separator: "\n") == input.text)

        // A part that still does not fit stops the job: the budget shrinks only once per chunk.
        let always = ScriptedTextGenerator(contextSize: 4096, responder: { request in
            request.purpose == .notes ? .fail(.contextExceeded(limit: 4096, used: 4200)) : Self.responder()(request)
        })
        await #expect(throws: LanguageError.contextExceeded(limit: 4096, used: 4200)) {
            try await Self.summariser(always).run(input, seed: Self.seed)
        }
        #expect(await always.requests.count == 2)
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
