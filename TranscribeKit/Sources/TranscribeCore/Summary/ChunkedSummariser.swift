import Foundation

/// Makes a summary from a transcript with any `TextGenerating` (`summaries-engine.md` "Summarising" and "Per call"):
///
/// 1. **Map**: the transcript is cut into chunks that fit the budget (`TranscriptChunker`, `TokenBudget`) and each
///    chunk gets one notes call in a fresh session.
/// 2. **Reduce**: one combine call when the notes fit one prompt, else a tree of batches (at most 4 levels).
/// 3. **Finish**: the structured draft from the notes (never the raw transcript) when the model supports guided
///    generation; on a guardrail, a refusal, a decoding failure, no guided generation or a loop, the labelled plain
///    text read by `SummaryTextParser`; if that fails too, the notes alone. A missing title gets one more call.
///
/// Every call follows the per-call rules: a loop is retried once at a higher temperature with another seed, then the
/// text up to the repeat is kept when it has 40 words or more, else the chunk is split; a guardrail or refusal is
/// retried once with the softened instructions, then the chunk is split in half and a half refused again is skipped
/// (the summary is `partial`); more than half of the transcript skipped ends the job declined; `contextExceeded`
/// shrinks the budget to 3/4 and splits, once per chunk; `timeout` and `busy` are retried once after 2 s;
/// `unsupportedLanguage` before any call has answered ends the job declined (`language`) at once, and after that is
/// handled like a refusal (no softened retry); `rateLimited`, `unavailable` and anything else stop the job with that
/// error, for the job to back off. `gate` and `Task.checkCancellation()` run before every call.
///
/// Notes the model would not combine (a level of the reduce that made no progress, or a last combine that failed)
/// go to the finish as they are when they fit it, with a smaller answer if need be; when they do not fit, the job
/// ends declined, so a permanent refusal is never reported as a size problem.
///
/// Throws only `LanguageError` (`.cancelled` for cancellation) and whatever `gate` throws, passed through unchanged
/// (a gate's error is never taken for a failed call).
public struct ChunkedSummariser: Sendable {
    /// What the summariser is doing, for the views' "Reading part 2 of 5".
    public enum Progress: Sendable, Equatable {
        case preparing
        case reading(part: Int, of: Int)
        case combining
        case finishing
    }

    /// How a run ended. Holds model output: never log it.
    public enum Outcome: Sendable, Equatable {
        /// A summary: its content, how it was made and whether part of the conversation was skipped.
        case ready(SummaryDraftValue, method: RecordingSummary.Method, partial: Bool)
        /// The model would not summarise this conversation.
        case declined(RecordingSummary.DeclineReason, method: RecordingSummary.Method)

        /// The `RecordingSummary` to store, with the job's provenance.
        public func summary(by: RecordingSummary.Provenance) -> RecordingSummary {
            switch self {
            case .ready(let d, let method, let partial):
                .ready(title: d.title, overview: d.overview, keyPoints: d.keyPoints,
                       keyPointDetails: RecordingSummary.detailsField(d.keyPointDetails), decisions: d.decisions,
                       actionItems: d.actionItems, actionGroups: d.actionGroups.isEmpty ? nil : d.actionGroups,
                       partial: partial ? true : nil, method: method, by: by)
            case .declined(let reason, let method):
                .declined(reason, method: method, by: by)
            }
        }
    }

    /// Kept text after a second loop needs at least this many words, else the chunk is split.
    public static let minimumKeptWords = 40
    /// The most levels of combine calls.
    public static let maximumReduceDepth = 4
    /// The wait before the retry after `timeout` or `busy`.
    public static let busyRetryDelay: Duration = .seconds(2)
    /// The notes-only overview is the notes cut to this many characters.
    public static let notesOnlyLimit = RecordingSummary.overviewLimit
    /// The least the draft or the labelled text may answer with when uncombined notes leave less than
    /// `SummaryPrompts.finishResponseTokens`; below it the notes do not fit the finish.
    public static let minimumFinishResponse = TokenBudget.minimumResponse

    public typealias Gate = @Sendable () async throws -> Void
    public typealias Wait = @Sendable (Duration) async throws -> Void

    private let generator: any TextGenerating
    private let gate: Gate
    private let wait: Wait
    /// The user's summary instructions (D25), nil for the default. The draft and the labelled text always carry the
    /// guidance (this or the default); the notes and the combine carry it only when it is custom. Never log it.
    private let guidance: String?

    /// - Parameters:
    ///   - guidance: the user's summary instructions, nil for the default (`SummaryPrompts.customGuidance` cleans it).
    ///   - gate: runs before every model call (the jobs wait or stop there while the device is busy).
    ///   - wait: sleeps before the retry after `timeout` or `busy` (tests pass one that returns at once).
    public init(generator: any TextGenerating, guidance: String? = nil, gate: @escaping Gate = {},
                wait: @escaping Wait = { try await Task.sleep(for: $0) }) {
        self.generator = generator; self.gate = gate; self.wait = wait
        self.guidance = SummaryPrompts.customGuidance(guidance)
    }

    /// Summarises `input`. `seed` is the job's seed (`SummaryPrompts.seed(fromInputsHash:)`).
    public func run(_ input: SummaryInput, seed: UInt64,
                    progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> Outcome {
        var run = Run(input: input, seed: seed, info: generator.info)
        do {
            return try await summarise(&run, progress: progress)
        } catch Stop.declined(let reason) {
            return .declined(reason, method: run.declinedMethod)
        } catch let failure as GateFailure {
            // The gate's own error, unchanged (cancellation as `.cancelled`).
            if failure.error is CancellationError { throw LanguageError.cancelled }
            throw failure.error
        } catch let error as LanguageError {
            throw error
        } catch is CancellationError {
            throw LanguageError.cancelled
        }
    }

    // MARK: The run

    /// Ends the run early with a declined outcome.
    private enum Stop: Error {
        case declined(RecordingSummary.DeclineReason)
    }

    /// What the gate threw, wrapped so that no catch meant for a model call's error (the title's, the map's
    /// `contextExceeded`) takes it for one; `run` unwraps it.
    private struct GateFailure: Error {
        let error: any Error
    }

    private struct Run {
        let input: SummaryInput
        let seed: UInt64
        let info: LanguageModelInfo
        /// Characters of the rendered transcript, to measure what was skipped.
        let totalCharacters: Int
        var skippedCharacters = 0
        /// Skipped characters by the reason they were skipped.
        var skippedBy: [RecordingSummary.DeclineReason: Int] = [:]
        /// Combine calls refused even softened, by reason.
        var notCombinedBy: [RecordingSummary.DeclineReason: Int] = [:]
        /// Whether any call has answered yet (`unsupportedLanguage` before that declines the whole job).
        var answered = false
        var calls = 0
        /// Instruction token counts, counted once per job.
        var instructionTokens: [String: Int] = [:]

        init(input: SummaryInput, seed: UInt64, info: LanguageModelInfo) {
            self.input = input; self.seed = seed; self.info = info
            self.totalCharacters = max(1, input.lines.reduce(0) { $0 + $1.rendered.count + 1 })
        }

        var language: String? { input.language }
        var partial: Bool { skippedCharacters > 0 }
        var declinedMethod: RecordingSummary.Method { info.supportsGuidedGeneration ? .structured : .plainText }

        /// The speakers, in order of first turn, as the lines write them.
        var speakerNames: [String] {
            var seen = Set<String>()
            return input.lines.map(\.speaker).filter { seen.insert($0).inserted }
        }

        mutating func nextSeed() -> UInt64 {
            defer { calls += 1 }
            return SummaryPrompts.seed(seed, call: calls)
        }

        /// The decline reason for a tally: `guardrail` or `language` when it caused more than half, else `refused`.
        static func reason(_ tally: [RecordingSummary.DeclineReason: Int]) -> RecordingSummary.DeclineReason {
            let total = tally.values.reduce(0, +)
            if tally[.guardrail, default: 0] * 2 > total { return .guardrail }
            if tally[.language, default: 0] * 2 > total { return .language }
            return .refused
        }
    }

    private static func declineReason(_ error: LanguageError?) -> RecordingSummary.DeclineReason {
        switch error {
        case .guardrail: .guardrail
        case .unsupportedLanguage: .language
        default: .refused
        }
    }

    private func summarise(_ run: inout Run, progress: @Sendable (Progress) -> Void) async throws -> Outcome {
        progress(.preparing)
        // I: the longer (softened) notes instructions, so the softened retry fits the same chunks.
        let notesInstructions = try await instructionTokens(
            SummaryPrompts.notesInstructions(language: run.language, softened: true, guidance: guidance), &run)
        let budget = TokenBudget(contextSize: run.info.contextSize, instructionTokens: notesInstructions)
        guard budget.isUsable else {
            throw LanguageError.contextExceeded(limit: run.info.contextSize, used: notesInstructions)
        }
        var chunker = TranscriptChunker()
        let chunks = try await chunker.chunk(run.input.lines, budget: budget.chunkBudget, count: countNotesPrompt)

        // Map.
        var notes: [String] = []
        for (i, chunk) in chunks.enumerated() {
            progress(.reading(part: i + 1, of: chunks.count))
            notes += try await mapNotes(chunk.lines, budget: budget.chunkBudget, shrunk: false, softened: false, &run)
        }
        guard !notes.isEmpty else { throw LanguageError.decoding }

        // Reduce.
        if notes.count > 1 {
            progress(.combining)
            notes = try await reduce(notes, &run)
        }

        // Finish.
        progress(.finishing)
        guard let responseTokens = try await finishResponseTokens(notes, &run) else {
            // Only notes the model would not combine can be too long for the finish (one note is at most O).
            guard notes.count > 1 else {
                throw LanguageError.contextExceeded(limit: run.info.contextSize,
                                                    used: try await count(SummaryPrompts.draftPrompt(notes)))
            }
            throw Stop.declined(Run.reason(run.notCombinedBy))
        }
        var (draft, method) = try await finish(notes, speakerNames: run.speakerNames,
                                               responseTokens: responseTokens, &run)
        if draft.title == nil {
            draft.title = try await title(notes, &run)
        }
        return .ready(draft, method: method, partial: run.partial)
    }

    // MARK: Map

    /// Notes on `lines`, following the per-call rules; skipped parts are added to `run.skippedCharacters`.
    private func mapNotes(_ lines: [SummaryInput.Line], budget: Int, shrunk: Bool, softened: Bool,
                          _ run: inout Run) async throws -> [String] {
        let text = TranscriptChunker.render(lines)
        let language = run.language
        let guidance = guidance
        let outcome: CallOutcome
        do {
            outcome = try await call(
                purpose: .notes,
                instructions: {
                    SummaryPrompts.notesInstructions(language: language, softened: $0, guidance: guidance)
                },
                prompt: SummaryPrompts.notesPrompt(text),
                maxResponseTokens: TokenBudget(contextSize: run.info.contextSize, instructionTokens: 0).responseTokens,
                startSoftened: softened, &run)
        } catch LanguageError.contextExceeded(let limit, let used) {
            // Once per chunk: B × 0.75, and the chunk packed again; a part that still does not fit stops the job.
            guard !shrunk else { throw LanguageError.contextExceeded(limit: limit, used: used) }
            let smaller = TokenBudget.shrunk(budget)
            var chunker = TranscriptChunker()
            let parts = try await chunker.chunk(lines, budget: smaller, count: countNotesPrompt)
            var notes: [String] = []
            for part in parts {
                notes += try await mapNotes(part.lines, budget: smaller, shrunk: true, softened: softened, &run)
            }
            return notes
        }

        switch outcome {
        case .text(let note):
            return note.isEmpty ? [] : [note]
        case .looped(let kept):
            if Self.wordCount(kept) >= Self.minimumKeptWords { return [kept] }
            guard let (a, b) = Self.halves(lines) else {
                if kept.isEmpty { try skip(lines, refusal: nil, &run); return [] }
                return [kept]
            }
            return try await mapNotes(a, budget: budget, shrunk: shrunk, softened: softened, &run)
                + mapNotes(b, budget: budget, shrunk: shrunk, softened: softened, &run)
        case .refused(let error):
            // A half that is refused again is skipped; a whole chunk is split in half first.
            guard !softened, let (a, b) = Self.halves(lines) else {
                try skip(lines, refusal: error, &run)
                return []
            }
            return try await mapNotes(a, budget: budget, shrunk: shrunk, softened: true, &run)
                + mapNotes(b, budget: budget, shrunk: shrunk, softened: true, &run)
        }
    }

    /// Records skipped lines; more than half of the transcript skipped ends the job declined.
    private func skip(_ lines: [SummaryInput.Line], refusal: LanguageError?, _ run: inout Run) throws {
        let characters = lines.reduce(0) { $0 + $1.rendered.count + 1 }
        run.skippedCharacters += characters
        run.skippedBy[Self.declineReason(refusal), default: 0] += characters
        if run.skippedCharacters * 2 > run.totalCharacters {
            // Named after what skipped most of it.
            throw Stop.declined(Run.reason(run.skippedBy))
        }
    }

    private var countNotesPrompt: TranscriptChunker.Counter {
        let generator = generator
        return { text in
            do { return try await generator.countTokens(prompt: SummaryPrompts.notesPrompt(text)) }
            catch { throw LanguageError(error) }
        }
    }

    /// Two halves of a piece: at the turn boundary nearest the middle, else one turn at its sentence (or word)
    /// nearest the middle; nil for one word.
    static func halves(_ lines: [SummaryInput.Line]) -> ([SummaryInput.Line], [SummaryInput.Line])? {
        if lines.count >= 2 {
            let cut = TranscriptChunker.middleBoundary(lines)
            return (Array(lines[..<cut]), Array(lines[cut...]))
        }
        guard let line = lines.first, let (a, b) = TranscriptChunker.halve(line) else { return nil }
        return ([a], [b])
    }

    // MARK: Reduce

    /// Notes combined into one: a single combine call when they fit one prompt, else batches that fit, combined
    /// level by level (at most `maximumReduceDepth` levels in all). A level that combined nothing ends the reduce
    /// with its notes, so refusals are never repeated level after level; the finish decides whether they fit.
    private func reduce(_ start: [String], _ run: inout Run) async throws -> [String] {
        let instructions = try await instructionTokens(
            SummaryPrompts.combineInstructions(language: run.language, softened: true, guidance: guidance), &run)
        let budget = TokenBudget(contextSize: run.info.contextSize, instructionTokens: instructions).chunkBudget
        var notes = start
        var depth = 0
        while notes.count > 1 {
            depth += 1
            let batches = try await batch(notes, budget: budget)
            guard depth < Self.maximumReduceDepth || batches.count == 1 else {
                let used = try await count(SummaryPrompts.combinePrompt(notes))
                throw LanguageError.contextExceeded(limit: budget, used: used)
            }
            var next: [String] = []
            for batch in batches {
                next += try await combine(batch, softened: false, &run)
            }
            let progressed = next.count < notes.count
            notes = next
            // The last combine: what it made goes to the finish as it is. No progress: the same batches would only
            // be refused again.
            if batches.count == 1 || !progressed { break }
        }
        return notes
    }

    /// Notes packed in order into batches whose combine prompt fits `budget`: each note counted once, a batch's
    /// fixed part once, and a batch whose exact count is still over the budget halved.
    private func batch(_ notes: [String], budget: Int) async throws -> [[String]] {
        let fixed = try await count(SummaryPrompts.combinePrompt([]))
        var batches: [[String]] = []
        var current: [String] = []
        var used = fixed
        for note in notes {
            let size = try await count(note) + 1
            if !current.isEmpty && used + size > budget {
                batches.append(current); current = []; used = fixed
            }
            current.append(note); used += size
        }
        if !current.isEmpty { batches.append(current) }
        guard batches.count == 1 else { return batches }
        // One batch: check the whole prompt exactly, since this is the call the estimate decides on.
        let exact = try await count(SummaryPrompts.combinePrompt(notes))
        guard exact > budget, notes.count >= 2 else { return batches }
        let mid = notes.count / 2
        return [Array(notes[..<mid]), Array(notes[mid...])]
    }

    /// One batch combined into a note. A loop or refusal that cannot be retried splits the batch; a single note
    /// that cannot be combined is kept as it is (it already went through the model once, so nothing is lost).
    private func combine(_ batch: [String], softened: Bool, _ run: inout Run) async throws -> [String] {
        guard batch.count > 1 else { return batch }
        let language = run.language
        let guidance = guidance
        let outcome = try await call(
            purpose: .combine,
            instructions: {
                SummaryPrompts.combineInstructions(language: language, softened: $0, guidance: guidance)
            },
            prompt: SummaryPrompts.combinePrompt(batch),
            maxResponseTokens: TokenBudget(contextSize: run.info.contextSize, instructionTokens: 0).responseTokens,
            startSoftened: softened, &run)
        switch outcome {
        case .text(let note):
            return note.isEmpty ? batch : [note]
        case .looped(let kept):
            if Self.wordCount(kept) >= Self.minimumKeptWords { return [kept] }
            return try await combineHalves(batch, softened: softened, &run)
        case .refused(let error):
            run.notCombinedBy[Self.declineReason(error), default: 0] += 1
            return try await combineHalves(batch, softened: true, &run)
        }
    }

    private func combineHalves(_ batch: [String], softened: Bool, _ run: inout Run) async throws -> [String] {
        let mid = batch.count / 2
        return try await combine(Array(batch[..<mid]), softened: softened, &run)
            + combine(Array(batch[mid...]), softened: softened, &run)
    }

    // MARK: Finish

    /// How many tokens the draft and the labelled text may answer with for these notes:
    /// `SummaryPrompts.finishResponseTokens`, or less when the prompt leaves less room (C − I − prompt − S, with I
    /// the longer of the two finish instructions as they are sent, guidance included, so a longer guidance leaves
    /// less room); nil when that is under `minimumFinishResponse`.
    private func finishResponseTokens(_ notes: [String], _ run: inout Run) async throws -> Int? {
        let language = run.language
        let guided = run.info.supportsGuidedGeneration
        var instructions = try await instructionTokens(
            SummaryPrompts.labelledInstructions(language: language, softened: true, guidance: guidance), &run)
        var prompt = try await count(SummaryPrompts.labelledPrompt(notes))
        if guided {
            instructions = max(instructions, try await instructionTokens(
                SummaryPrompts.draftInstructions(language: language, guidance: guidance), &run))
            if SummaryPrompts.draftPrompt(notes) != SummaryPrompts.labelledPrompt(notes) {
                prompt = max(prompt, try await count(SummaryPrompts.draftPrompt(notes)))
            }
        }
        let context = run.info.contextSize
        let room = context - instructions - prompt - TokenBudget(contextSize: context, instructionTokens: 0).margin
        guard room >= Self.minimumFinishResponse else { return nil }
        return min(SummaryPrompts.finishResponseTokens(contextSize: context), room)
    }

    /// The draft (tidied), then the labelled text, then the notes alone.
    private func finish(_ notes: [String], speakerNames: [String], responseTokens: Int,
                        _ run: inout Run) async throws -> (SummaryDraftValue, RecordingSummary.Method) {
        let language = run.language
        let guidance = guidance
        if run.info.supportsGuidedGeneration,
           let draft = try await structuredDraft(notes, speakerNames: speakerNames, responseTokens: responseTokens,
                                                 &run) {
            return (draft, .structured)
        }
        let outcome = try await call(
            purpose: .labelledText,
            instructions: { SummaryPrompts.labelledInstructions(language: language, softened: $0, guidance: guidance) },
            prompt: SummaryPrompts.labelledPrompt(notes), maxResponseTokens: responseTokens,
            startSoftened: false, &run)
        switch outcome {
        case .text(let text), .looped(let text):
            if let parsed = SummaryTextParser.parse(text, speakerNames: speakerNames) {
                let draft = Self.tidied(parsed, speakerNames: speakerNames)
                if !draft.isEmpty { return (draft, .plainText) }
            }
        case .refused:
            break
        }
        let joined = notes.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let overview = String(joined.prefix(Self.notesOnlyLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
        return (SummaryDraftValue(overview: overview), .notesOnly)
    }

    /// The guided draft, tidied, or nil to fall back to the labelled plain text (guardrail, refusal, decoding, no
    /// guided generation, a loop, an unsupported language, or a draft with nothing left once tidied, such as lists
    /// that only say "None"). `timeout` and `busy` are retried once after 2 s.
    private func structuredDraft(_ notes: [String], speakerNames: [String], responseTokens: Int,
                                 _ run: inout Run) async throws -> SummaryDraftValue? {
        let request = GenerationRequest(
            purpose: .draft, instructions: SummaryPrompts.draftInstructions(language: run.language, guidance: guidance),
            prompt: SummaryPrompts.draftPrompt(notes), maxResponseTokens: responseTokens,
            temperature: SummaryPrompts.temperature, sampling: SummaryPrompts.sampling(seed: run.nextSeed()))
        var waited = false
        while true {
            try await beforeCall()
            do {
                let draft = Self.tidied(try await generator.generateDraft(request), speakerNames: speakerNames)
                run.answered = true
                return draft.isEmpty ? nil : draft
            } catch {
                switch LanguageError(error) {
                case .guardrail, .refusal, .decoding, .unsupportedCapability, .repetition:
                    return nil
                case .timeout, .busy:
                    guard !waited else { throw LanguageError(error) }
                    waited = true
                    try await wait(Self.busyRetryDelay)
                case .unsupportedLanguage:
                    // The notes were made, so the model reads this conversation: the labelled text is tried.
                    if !run.answered { throw Stop.declined(.language) }
                    return nil
                case let other:
                    throw other
                }
            }
        }
    }

    /// One more call for a missing title; a title the model will not give is left out (the date shows instead).
    /// It starts "softened" so a refusal is not retried: the title has no softened instructions, and the same request
    /// with the same seed would only be refused again. A loop still gets its retry with another seed.
    private func title(_ notes: [String], _ run: inout Run) async throws -> String? {
        let instructions = SummaryPrompts.titleInstructions(language: run.language)
        let outcome: CallOutcome
        do {
            outcome = try await call(
                purpose: .title, instructions: { _ in instructions },
                prompt: SummaryPrompts.titlePrompt(notes), maxResponseTokens: SummaryPrompts.titleResponseTokens,
                startSoftened: true, &run)
        } catch let error as LanguageError where error != .cancelled {
            // The summary is made: a failed title call does not undo it.
            if case .unavailable = error { throw error }
            if case .rateLimited = error { throw error }
            return nil
        } catch is Stop {
            return nil
        }
        switch outcome {
        case .text(let text), .looped(let text): return TitleCleaner.clean(text)
        case .refused: return nil
        }
    }

    /// The draft as stored: a clean title, "None" items dropped, owners only when they name a speaker (written as
    /// the speaker list writes them), and "Karan: send the quote" with no owner read as owner Karan.
    static func tidied(_ draft: SummaryDraftValue, speakerNames: [String]) -> SummaryDraftValue {
        func list(_ items: [String]) -> [String] {
            items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !SummaryTextParser.isNone($0) }
        }
        var d = draft
        d.title = draft.title.flatMap(TitleCleaner.clean)
        d.overview = draft.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        // Each point keeps its own details; a dropped point takes its details with it.
        let groups = draft.keyPoints.indices.compactMap { i -> (String, [String])? in
            let point = draft.keyPoints[i].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !point.isEmpty, !SummaryTextParser.isNone(point) else { return nil }
            return (point, list(draft.details(ofPoint: i)))
        }
        d.keyPoints = groups.map(\.0)
        d.keyPointDetails = groups.contains { !$0.1.isEmpty } ? groups.map(\.1) : []
        d.decisions = list(draft.decisions)
        // Each action keeps its topic; a topic that is "None" or blank, or holds a single task (a headline over one task
        // only adds a click: qwen3:14b gave every task its own topic, 2026-12-11), leaves its actions without one.
        // A topic that names a speaker (qwen3:14b grouped the tasks by person, 2026-12-11) is that person's: it is
        // written as the speaker list writes it, and gives its tasks with no owner that owner.
        let actionGroups = draft.actionItemGroups.map { g -> RecordingSummary.ActionItemGroup in
            let raw = g.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let person = raw.flatMap { SummaryTextParser.speakerName($0, in: speakerNames) }
            let title = person ?? raw
            var items = g.items.compactMap { item -> RecordingSummary.ActionItem? in
                let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !SummaryTextParser.isNone(text) else { return nil }
                if let owner = item.owner, !owner.trimmingCharacters(in: .whitespaces).isEmpty {
                    return .init(text: text, owner: SummaryTextParser.speakerName(owner, in: speakerNames))
                }
                return SummaryTextParser.actionItem(text, speakerNames: speakerNames)
            }
            if let person {
                items = items.map { $0.owner == nil ? .init(text: $0.text, owner: person) : $0 }
            }
            let topic = items.count < 2 ? nil : title.flatMap { $0.isEmpty || SummaryTextParser.isNone($0) ? nil : $0 }
            return .init(title: topic, items: items)
        }
        let stored = RecordingSummary.actionStorage(actionGroups)
        d.actionItems = stored.items
        d.actionGroups = stored.groups ?? []
        return d
    }

    // MARK: One call

    private enum CallOutcome {
        case text(String)
        /// Looped twice: the text up to the first repeat of the second try.
        case looped(kept: String)
        /// A guardrail or refusal on the softened try, or an unsupported language after the first answer.
        case refused(LanguageError)
    }

    /// One plain-text call with the per-call retries: a loop once with another seed at the retry temperature, a
    /// guardrail or refusal once with the softened instructions (unless the call starts softened), `timeout` or
    /// `busy` once after 2 s. `unsupportedLanguage` before any call has answered stops the job declined; after that it
    /// comes back as `.refused` at once (softening does not change a language). `contextExceeded` and everything else
    /// is thrown.
    private func call(purpose: GenerationPurpose, instructions: (Bool) -> String, prompt: String,
                      maxResponseTokens: Int, startSoftened: Bool, _ run: inout Run) async throws -> CallOutcome {
        var softened = startSoftened
        var reseeded = false
        var waited = false
        var seed = run.nextSeed()
        while true {
            try await beforeCall()
            let request = GenerationRequest(
                purpose: purpose, instructions: instructions(softened), prompt: prompt,
                maxResponseTokens: maxResponseTokens,
                temperature: reseeded ? SummaryPrompts.retryTemperature : SummaryPrompts.temperature,
                sampling: SummaryPrompts.sampling(seed: seed))
            let kept: String
            do {
                let result = try await generator.generate(request, guard: .standard)
                run.answered = true
                guard result.stoppedForRepetition else {
                    return .text(result.text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                kept = result.text
            } catch {
                switch LanguageError(error) {
                case .repetition:
                    kept = ""
                case .guardrail, .refusal:
                    if softened { return .refused(LanguageError(error)) }
                    softened = true
                    continue
                case .timeout, .busy:
                    guard !waited else { throw LanguageError(error) }
                    waited = true
                    try await wait(Self.busyRetryDelay)
                    continue
                case .unsupportedLanguage:
                    if !run.answered { throw Stop.declined(.language) }
                    return .refused(.unsupportedLanguage)
                case let other:
                    throw other
                }
            }
            // A loop: once more with another seed, then keep what came before the repeat.
            if reseeded { return .looped(kept: kept.trimmingCharacters(in: .whitespacesAndNewlines)) }
            reseeded = true
            seed = SummaryPrompts.retrySeed(seed)
        }
    }

    private func beforeCall() async throws {
        do { try Task.checkCancellation() } catch { throw LanguageError.cancelled }
        do { try await gate() } catch { throw GateFailure(error: error) }
        do { try Task.checkCancellation() } catch { throw LanguageError.cancelled }
    }

    // MARK: Counting

    private func instructionTokens(_ text: String, _ run: inout Run) async throws -> Int {
        if let known = run.instructionTokens[text] { return known }
        let tokens: Int
        do { tokens = try await generator.countTokens(instructions: text) } catch { throw LanguageError(error) }
        run.instructionTokens[text] = tokens
        return tokens
    }

    private func count(_ prompt: String) async throws -> Int {
        do { return try await generator.countTokens(prompt: prompt) } catch { throw LanguageError(error) }
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }
            .count
    }
}
