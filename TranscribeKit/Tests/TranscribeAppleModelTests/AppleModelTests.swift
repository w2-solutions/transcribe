import Foundation
import Testing
import TranscribeCore
import TranscribeAppleModel
@testable import TranscribeKit

/// The real on-device model, gated: `cd TranscribeKit && TRANSCRIBE_APPLE_MODEL=1 swift test --filter AppleModelTests`
/// on a Mac with Apple Intelligence on (`summaries-engine-status.md` "Testing"). Not part of the regular `swift test`. The
/// fixture is a synthetic 45-minute planning meeting of three fictional people. Each case prints what it measured,
/// for "Real-model runs".
@Suite("Apple model (gated)", .enabled(if: ProcessInfo.processInfo.environment["TRANSCRIBE_APPLE_MODEL"] == "1"),
       .serialized)
struct AppleModelTests {
    struct Fixture: Decodable {
        struct Turn: Decodable { let speaker: String; let text: String }
        let language: String?
        let durationSeconds: Int
        let turns: [Turn]
    }

    static func fixture() throws -> SummaryInput {
        let url = try #require(Bundle.module.url(forResource: "planning-meeting", withExtension: "json",
                                                 subdirectory: "Fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        return SummaryInput.make(turns: fixture.turns.map { ($0.speaker, $0.text) }, language: fixture.language)
    }

    static func generator() throws -> any TextGenerating {
        let provider = AppleLanguageProvider()
        let availability = provider.availability()
        print("AppleModelTests: availability \(availability)")
        #expect(availability == .available)
        return try provider.generator()
    }

    @Test func reportsContextAndVariant() throws {
        let info = try Self.generator().info
        print("AppleModelTests: model \(info.modelID), context \(info.contextSize), guided \(info.supportsGuidedGeneration)")
        #expect(info.kind == .apple)
        #expect(info.modelID.hasPrefix("apple."))
        #expect(info.contextSize >= 4_096)
        #expect(AppleLanguageProvider().supports(languageCode: "en"))
    }

    /// The chunker starts at 0.30 tokens per character and then uses the measured ratio × 1.05; a real ratio far from
    /// that would leave chunks half empty or make every first count go over.
    @Test func tokenCountRatioIsWithinTheEstimate() async throws {
        let generator = try Self.generator()
        let text = try Self.fixture().text
        let sample = String(text.prefix(6_000))
        let tokens = try await generator.countTokens(prompt: sample)
        let ratio = Double(tokens) / Double(sample.count)
        print("AppleModelTests: \(tokens) tokens for \(sample.count) characters, ratio \(ratio)")
        #expect(ratio > 0.1 && ratio <= TranscriptChunker.startRatio * 1.5)
        let instructions = try await generator.countTokens(instructions: SummaryPrompts.notesInstructions(language: "en"))
        print("AppleModelTests: notes instructions \(instructions) tokens")
        #expect(instructions > 0)
    }

    /// The whole summariser on the fixture. A `.ready` result alone proves little: the summariser shrinks a chunk
    /// that went over the context, skips refused or looping parts (`partial`) and falls back from the guided draft to
    /// the labelled text. So every error the model threw is counted, and the run must have fit its budget (no
    /// `contextExceeded`), skipped nothing and, where the model has guided generation, ended with the guided draft.
    @Test(.timeLimit(.minutes(20))) func summarisesTheFixtureWithinContext() async throws {
        let generator = CountingGenerator(try Self.generator())
        let input = try Self.fixture()
        let clock = ContinuousClock()
        let start = clock.now
        let progress = ProgressLog()
        let outcome = try await ChunkedSummariser(generator: generator).run(input, seed: 0x2026_1203) {
            progress.add($0)
        }
        let elapsed = clock.now - start
        print("AppleModelTests: \(input.wordCount) words in \(elapsed), progress \(progress.steps)")
        print("AppleModelTests: \(generator.calls) calls, errors \(generator.errorSummary)")
        #expect(generator.contextExceeded == 0, "a chunk went over the context and was shrunk")
        switch outcome {
        case .ready(let draft, let method, let partial):
            print("AppleModelTests: ready, method \(method.rawValue), partial \(partial), title \(draft.title ?? "-")")
            print("AppleModelTests: overview \(draft.overview)")
            print("AppleModelTests: \(draft.keyPoints.count) points, \(draft.decisions.count) decisions, "
                  + "\(draft.actionItems.count) actions, owners \(draft.actionItems.compactMap(\.owner))")
            #expect(!draft.overview.isEmpty)
            #expect(!partial, "a part of the transcript was skipped")
            if generator.info.supportsGuidedGeneration {
                #expect(method == .structured, "the guided draft failed and the summariser fell back")
            }
        case .declined(let reason, let method):
            Issue.record("declined: \(reason.rawValue), method \(method.rawValue)")
        }
    }

    /// Chat over the 45-minute fixture (too long for the instructions at 4K or 8K, so retrieval with the two tools and
    /// the injected passages): the answer names the venue (the Harbourside Hall) and gives a time as [m:ss]. The
    /// fixture's turns have no times, so each gets an even share of its length.
    @Test(.timeLimit(.minutes(5))) @MainActor func chatFindsAFactViaSearch() async throws {
        let url = try #require(Bundle.module.url(forResource: "planning-meeting", withExtension: "json",
                                                 subdirectory: "Fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let step = Double(fixture.durationSeconds) / Double(max(1, fixture.turns.count))
        let lines = ChatTranscript.lines(turns: fixture.turns.enumerated().map {
            (start: Double($0.offset) * step, speaker: $0.element.speaker, text: $0.element.text)
        })
        let transcript = ChatTranscript(id: "fixture", title: "Planning meeting", date: Date(),
                                        duration: Double(fixture.durationSeconds), lines: lines,
                                        language: fixture.language)
        let provider = AppleLanguageProvider()
        let chat = TranscriptChat(transcript: transcript, summary: nil, provider: provider, jobs: nil)
        print("AppleModelTests: chat availability \(chat.availability)")
        try #require(chat.availability == .available)
        let clock = ContinuousClock()
        let start = clock.now
        let question = "Which venue are they booking, and when is the deposit due?"
        chat.send(question)
        while chat.isResponding { try await Task.sleep(for: .milliseconds(100)) }
        let answer = try #require(chat.messages.last)
        print("AppleModelTests: chat \(answer.status) in \(clock.now - start), \(answer.text.count) characters")
        print("AppleModelTests: chat answer \(answer.text)")
        print("AppleModelTests: chat mode \(String(describing: chat.engine.mode)), context "
              + "\(chat.engine.budget?.contextSize ?? 0), tool outputs \(chat.engine.toolbox?.outputs.count ?? 0), "
              + "\(chat.engine.toolbox?.remaining ?? 0) of R left")
        // The fixture is too long for the instructions on any model so far: this case tests our retrieval (M15
        // review), and the fact is in the passages the engine sent with the question, as fitted to R.
        #expect(chat.engine.mode == .retrieval)
        let injected = chat.engine.lastInjectedPassages
        print("AppleModelTests: chat injected \(injected?.count ?? 0) characters of passages")
        #expect(injected?.contains("Harbourside") == true, "the injected passages hold no Harbourside turn")
        #expect(answer.status == .done)
        #expect(answer.text.localizedCaseInsensitiveContains("Harbourside"))
        #expect(answer.text.range(of: #"\[\d{1,2}:\d{2}(:\d{2})?\]"#, options: .regularExpression) != nil,
                "the answer gives no [m:ss] time")
    }

    /// The guided `SummaryDraft` on its own, from short notes: the streamed snapshots end in a whole draft.
    @Test(.timeLimit(.minutes(5))) func draftsFromShortNotes() async throws {
        let generator = try Self.generator()
        try #require(generator.info.supportsGuidedGeneration, "the model reports no guided generation")
        let notes = ["Priya, Tom and Ana planned the spring launch. They moved the launch from February to March "
                     + "because the supplier quote is late. Tom will ask the supplier for the quote by Friday. Ana "
                     + "will update the budget once the quote arrives. They agreed to meet again next Tuesday."]
        let request = GenerationRequest(purpose: .draft, instructions: SummaryPrompts.draftInstructions(language: "en"),
                                        prompt: SummaryPrompts.draftPrompt(notes), maxResponseTokens: 600,
                                        temperature: SummaryPrompts.temperature,
                                        sampling: SummaryPrompts.sampling(seed: 0x2026_1203))
        let draft = try await generator.generateDraft(request)
        print("AppleModelTests: draft title \(draft.title ?? "-"), \(draft.keyPoints.count) points, "
              + "\(draft.decisions.count) decisions, \(draft.actionItems.count) actions, "
              + "owners \(draft.actionItems.compactMap(\.owner))")
        #expect(!draft.overview.isEmpty)
        #expect(!(draft.title ?? "").isEmpty)
    }
}

/// Passes every call to the real generator and counts the `LanguageError`s it throws, by log name, so the gated run
/// can see the failures the summariser recovers from (a shrink, a skipped part, a fallback).
final class CountingGenerator: TextGenerating, @unchecked Sendable {
    private let base: any TextGenerating
    private let lock = NSLock()
    private var errors: [String: Int] = [:]
    private var callCount = 0
    private var contextCount = 0

    init(_ base: any TextGenerating) { self.base = base }

    var info: LanguageModelInfo { base.info }
    var calls: Int { lock.withLock { callCount } }
    var contextExceeded: Int { lock.withLock { contextCount } }
    var errorSummary: String {
        lock.withLock { errors.isEmpty ? "none" : errors.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }
            .joined(separator: ", ") }
    }

    private func counted<T>(_ call: () async throws -> T) async throws -> T {
        lock.withLock { callCount += 1 }
        do {
            return try await call()
        } catch {
            let mapped = LanguageError(error)
            lock.withLock {
                if case .contextExceeded = mapped { contextCount += 1 }
                let name = mapped.logName.split(separator: "(").first.map(String.init) ?? mapped.logName
                errors[name, default: 0] += 1
            }
            throw error
        }
    }

    func countTokens(instructions: String) async throws -> Int {
        try await counted { try await base.countTokens(instructions: instructions) }
    }

    func countTokens(prompt: String) async throws -> Int {
        try await counted { try await base.countTokens(prompt: prompt) }
    }

    func generate(_ request: GenerationRequest, guard repetitionGuard: RepetitionGuard) async throws -> GenerationResult {
        let result = try await counted { try await base.generate(request, guard: repetitionGuard) }
        // A loop the guard cut is a result, not an error: counted too.
        if let kind = result.repetition { lock.withLock { errors["loop.\(kind.rawValue)", default: 0] += 1 } }
        return result
    }

    func generateDraft(_ request: GenerationRequest) async throws -> SummaryDraftValue {
        try await counted { try await base.generateDraft(request) }
    }
}

/// The progress steps of one run, for the printout.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ step: ChunkedSummariser.Progress) { lock.withLock { list.append("\(step)") } }
    var steps: String { lock.withLock { list.joined(separator: ", ") } }
}
