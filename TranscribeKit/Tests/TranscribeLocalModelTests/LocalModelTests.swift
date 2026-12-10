import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeKit
@testable import TranscribeLocalModel

/// The model the gated suite runs, from `TRANSCRIBE_LOCAL_MODEL`.
let localModelUnderTest = ProcessInfo.processInfo.environment["TRANSCRIBE_LOCAL_MODEL"].flatMap { $0.isEmpty ? nil : $0 }

/// A real model on a real server on this Mac, gated:
/// `cd TranscribeKit && TRANSCRIBE_LOCAL_MODEL=qwen3:14b swift test --filter LocalModelTests`, with the server at
/// `TRANSCRIBE_LOCAL_SERVER` (default Ollama's `http://127.0.0.1:11434`). Not part of the regular `swift test`.
/// Requests go only to this Mac. The fixture is the synthetic 45-minute planning meeting of three fictional people
/// that `AppleModelTests` uses. Each case prints what it measured, prefixed `LocalModelTests:`.
@Suite("Local model (gated)", .enabled(if: localModelUnderTest != nil), .serialized)
struct LocalModelTests {
    static let model = localModelUnderTest
    static let server = ProcessInfo.processInfo.environment["TRANSCRIBE_LOCAL_SERVER"] ?? "http://127.0.0.1:11434"

    struct Fixture: Decodable {
        struct Turn: Decodable { let speaker: String; let text: String }
        let language: String?
        let durationSeconds: Int
        let turns: [Turn]
    }

    /// The planning meeting, or the transcript file at `TRANSCRIBE_SUMMARY_FIXTURE` (the same JSON: `language`,
    /// `durationSeconds`, `turns` of `speaker` and `text`), for trying a real recording kept outside the repo.
    static func fixture() throws -> Fixture {
        let custom = ProcessInfo.processInfo.environment["TRANSCRIBE_SUMMARY_FIXTURE"].flatMap { $0.isEmpty ? nil : $0 }
        let url = try custom.map { URL(fileURLWithPath: $0) }
            ?? #require(Bundle.module.url(forResource: "planning-meeting", withExtension: "json",
                                          subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    static func input() throws -> SummaryInput {
        let fixture = try fixture()
        return SummaryInput.make(turns: fixture.turns.map { ($0.speaker, $0.text) }, language: fixture.language)
    }

    /// A provider on a monitor of the server (its kind told as a typed address's is) that has looked once and found
    /// the model ready.
    static func provider() async throws -> LocalModelProvider {
        let endpoint = try #require(LoopbackEndpoint(server), "\(server) is not an address on this Mac")
        let monitor = LocalServerMonitor(endpoint: endpoint, rule: .typed, pace: .typed, polls: false)
        let provider = LocalModelProvider(monitor: monitor, model: try #require(model))
        let status = await provider.refresh()
        try #require(status.isReady, "the server at \(server) is not ready: \(status)")
        return provider
    }

    /// A generator built from the provider's finding, on the server's one client, with an `onEnd` that sees every
    /// finished answer.
    static func generator(onEnd: @escaping @Sendable (LocalCompletion.End) -> Void) async throws
        -> (LocalTextGenerator, LocalModelProvider) {
        let provider = try await provider()
        guard case .ready(let listed, let serverContext) = provider.status else {
            throw LanguageError.unavailable(.serverNotRunning)
        }
        let generator = LocalTextGenerator(client: provider.client,
                                           profile: LocalModelProfile(model: listed, serverContext: serverContext),
                                           onEnd: onEnd)
        return (generator, provider)
    }

    @Test func serverIsReadyAndReportsItsContext() async throws {
        let provider = try await Self.provider()
        let info = try provider.generator().info
        print("LocalModelTests: kind \(provider.monitor.kind?.rawValue ?? "unknown"), model \(info.modelID), "
              + "context \(info.contextSize), guided \(info.supportsGuidedGeneration)")
        #expect(provider.availability() == .available)
        #expect(info.kind == .localServer)
        #expect(info.contextSize >= 1_024)
    }

    @Test(.timeLimit(.minutes(5))) func thinkingNeverReachesTheAnswer() async throws {
        let ends = EndBox()
        let (generator, _) = try await Self.generator(onEnd: ends.record)
        let clock = ContinuousClock()
        let start = clock.now
        let result = try await generator.generate(
            GenerationRequest(purpose: .other, instructions: "Answer briefly.",
                              prompt: "What is the capital of Australia? One sentence.", maxResponseTokens: 60),
            guard: .standard)
        let end = ends.last
        print("LocalModelTests: answer in \(clock.now - start): \(result.text)")
        print("LocalModelTests: end finish \(String(describing: end?.finish)), usage "
              + "\(end?.usage.map { "\($0.promptTokens)+\($0.completionTokens)" } ?? "-"), reasoning characters "
              + "\(end?.reasoningCharacters ?? -1), thought inline \(end?.thoughtInline ?? false), visible "
              + "\(end?.visibleCharacters ?? -1), answers \(ends.all.count)")
        #expect(!result.text.isEmpty)
        #expect(!result.text.contains("<think") && !result.text.contains("</think"))
        #expect(result.text.localizedCaseInsensitiveContains("Canberra"))
    }

    /// The summariser and the chat fit prompts to the context by the estimate, and Ollama cuts an over-long prompt
    /// from the front without saying so: the estimate must not be below what the server counts. The prompt is kept
    /// to at most half the context, so the server's count is of the whole prompt.
    @Test(.timeLimit(.minutes(5))) func theTokenEstimateIsNotBelowTheServersCount() async throws {
        let ends = EndBox()
        let (generator, _) = try await Self.generator(onEnd: ends.record)
        let instructions = "Reply with one word."
        let text = try Self.input().text
        let budget = generator.info.contextSize / 2
        var length = min(6_000, text.count)
        while length > 500 {
            let estimate = LocalTokenEstimate.message(instructions) + LocalTokenEstimate.message(String(text.prefix(length)))
            if estimate <= budget { break }
            length -= 250
        }
        let prompt = String(text.prefix(length))
        let estimate = try await generator.countTokens(instructions: instructions)
            + (try await generator.countTokens(prompt: prompt))
        _ = try await generator.generate(GenerationRequest(purpose: .other, instructions: instructions, prompt: prompt,
                                                           maxResponseTokens: 20), guard: .standard)
        let actual = try #require(ends.last?.usage?.promptTokens, "the server sent no usage")
        print("LocalModelTests: prompt of \(prompt.count) characters (context \(generator.info.contextSize), "
              + "estimate kept to \(budget)): estimate \(estimate), server prompt_tokens \(actual), real ratio "
              + String(format: "%.3f", Double(actual) / Double(prompt.count + instructions.count))
              + " tokens per character, estimate/actual " + String(format: "%.2f", Double(estimate) / Double(actual)))
        #expect(estimate >= actual)
    }

    /// The whole summariser on the fixture, as `AppleModelTests` runs it: a `.ready` result is not enough, so every
    /// error the model threw is counted, and the largest request is compared with the server's context.
    @Test(.timeLimit(.minutes(30))) func summarisesTheFixtureWithinContext() async throws {
        let ends = EndBox()
        let (local, provider) = try await Self.generator(onEnd: ends.record)
        let generator = CountingGenerator(local)
        let input = try Self.input()
        let clock = ContinuousClock()
        let start = clock.now
        let progress = ProgressLog()
        let outcome = try await ChunkedSummariser(generator: generator).run(input, seed: 0x2026_1203) {
            progress.add($0)
        }
        let elapsed = clock.now - start
        let serverContext: Int
        if case .ready(_, let context) = provider.status { serverContext = context } else { serverContext = 0 }
        let largest = ends.all.compactMap { $0.usage.map { $0.promptTokens + $0.completionTokens } }.max() ?? 0
        let finishes = Dictionary(grouping: ends.all.map { String(describing: $0.finish) }, by: { $0 })
            .map { "\($0.key) ×\($0.value.count)" }.sorted().joined(separator: ", ")
        print("LocalModelTests: \(input.wordCount) words in \(elapsed), progress \(progress.steps)")
        print("LocalModelTests: \(generator.calls) calls, \(ends.all.count) answers, errors \(generator.errorSummary), "
              + "finishes \(finishes)")
        let cut = ends.all.filter { $0.finish == .length }.count
        let stopped = ends.all.filter { $0.finish == .stop }.count
        print("LocalModelTests: answers ended length \(cut), stop \(stopped), other "
              + "\(ends.all.count - cut - stopped) (with the word limit in the instructions)")
        print("LocalModelTests: largest request \(largest) tokens (prompt + answer) against the server's context "
              + "\(serverContext); budget context \(local.info.contextSize)")
        #expect(generator.contextExceeded == 0, "a chunk went over the context and was shrunk")
        #expect(largest <= serverContext, "a request went past the server's context")
        switch outcome {
        case .ready(let draft, let method, let partial):
            print("LocalModelTests: ready, method \(method.rawValue), partial \(partial)")
            print("LocalModelTests: title \(draft.title ?? "-")")
            print("LocalModelTests: overview \(draft.overview)")
            for (i, point) in draft.keyPoints.enumerated() {
                print("LocalModelTests: key point: \(point)")
                for detail in draft.details(ofPoint: i) { print("LocalModelTests:     detail: \(detail)") }
            }
            for decision in draft.decisions { print("LocalModelTests: decision: \(decision)") }
            for group in draft.actionItemGroups {
                let indent = group.title == nil ? "" : "    "
                if let title = group.title { print("LocalModelTests: action topic: \(title)") }
                for item in group.items {
                    print("LocalModelTests: \(indent)action: \(item.text) (owner \(item.owner ?? "none"))")
                }
            }
            #expect(!draft.overview.isEmpty)
            #expect(!partial, "a part of the transcript was skipped")
            let all = ([draft.title ?? "", draft.overview] + draft.keyPoints + draft.decisions
                       + draft.actionItems.map(\.text)).joined(separator: "\n")
            #expect(!all.contains("<think") && !all.contains("</think"))
        case .declined(let reason, let method):
            Issue.record("declined: \(reason.rawValue), method \(method.rawValue)")
        }
    }

    /// A chat over the first turns of the fixture, short enough for the whole transcript to go in the instructions;
    /// the follow-up only makes sense with the first answer.
    @Test(.timeLimit(.minutes(10))) @MainActor func chatAnswersFromTheWholeTranscript() async throws {
        let fixture = try Self.fixture()
        let turns = Array(fixture.turns.prefix(21))
        let step = Double(fixture.durationSeconds) / Double(max(1, fixture.turns.count))
        let lines = ChatTranscript.lines(turns: turns.enumerated().map {
            (start: Double($0.offset) * step, speaker: $0.element.speaker, text: $0.element.text)
        })
        let transcript = ChatTranscript(id: "fixture-start", title: "Planning meeting", date: Date(),
                                        duration: Double(turns.count) * step, lines: lines,
                                        language: fixture.language)
        let provider = try await Self.provider()
        let chat = TranscriptChat(transcript: transcript, summary: nil, provider: provider, jobs: nil)
        print("LocalModelTests: chat availability \(chat.availability)")
        try #require(chat.availability == .available)
        let clock = ContinuousClock()
        var answers: [ChatMessage] = []
        for question in ["Which venue are they booking?",
                         "Who will send the form for it, and by what date is its deposit due?"] {
            let start = clock.now
            chat.send(question)
            while chat.isResponding { try await Task.sleep(for: .milliseconds(100)) }
            let answer = try #require(chat.messages.last)
            answers.append(answer)
            print("LocalModelTests: chat \(answer.status) in \(clock.now - start), \(answer.text.count) characters")
            print("LocalModelTests: chat question \(question)")
            print("LocalModelTests: chat answer \(answer.text)")
        }
        print("LocalModelTests: chat mode \(String(describing: chat.engine.mode)), context "
              + "\(chat.engine.budget?.contextSize ?? 0)")
        #expect(chat.engine.mode == .whole)
        for answer in answers {
            #expect(answer.status == .done)
            #expect(!answer.text.isEmpty)
            #expect(!answer.text.contains("<think") && !answer.text.contains("</think"))
        }
        #expect(answers.first?.text.localizedCaseInsensitiveContains("Harbourside") == true)
    }

    /// A chat over the whole fixture, too long to send whole, answered with the tools (blueprint §6): the model
    /// should search, and the answer should name the venue. Prints counts only.
    @Test(.timeLimit(.minutes(10))) func chatAnswersWithTheTools() async throws {
        let fixture = try Self.fixture()
        let step = Double(fixture.durationSeconds) / Double(max(1, fixture.turns.count))
        let lines = ChatTranscript.lines(turns: fixture.turns.enumerated().map {
            (start: Double($0.offset) * step, speaker: $0.element.speaker, text: $0.element.text)
        })
        let transcript = ChatTranscript(id: "fixture-tools", title: "Planning meeting", date: Date(),
                                        duration: Double(fixture.durationSeconds), lines: lines,
                                        language: fixture.language)
        let provider = try await Self.provider()
        let toolbox = TranscriptToolbox(index: TranscriptIndex(transcript))
        let session = try provider.chatSession(
            instructions: ChatPrompts.retrievalInstructions(transcript, summary: nil, tools: true), toolbox: toolbox,
            history: [])
        try #require(session.info.supportsTools, "the server says the model takes no tools")
        toolbox.setCounter { [weak session] text in
            guard let session else { throw LanguageError.cancelled }
            return try await session.countTokens(text)
        }
        let budget = ChatBudget.plan(contextSize: session.info.contextSize)
        toolbox.startTurn(budget: budget.retrieval)
        let clock = ContinuousClock()
        let start = clock.now
        var answer = ""
        for try await snapshot in session.respond(
            to: ChatPrompts.question("Which venue are they booking, and by what date is its deposit due?",
                                     passages: nil),
            maxResponseTokens: budget.answer) {
            answer = snapshot
        }
        print("LocalModelTests: tool chat in \(clock.now - start), \(toolbox.outputs.count) tool answers, "
              + "\(budget.retrieval - toolbox.remaining) of \(budget.retrieval) retrieval tokens, "
              + "\(answer.count) characters, names the venue: "
              + "\(answer.localizedCaseInsensitiveContains("Harbourside"))")
        #expect(!toolbox.outputs.isEmpty, "the model called no tool")
        #expect(!answer.isEmpty && answer != ChatToolSpec.noAnswer)
        #expect(!answer.contains("<think") && !answer.contains("tool_call"))
        #expect(answer.localizedCaseInsensitiveContains("Harbourside"))
    }
}

/// Passes every call to the real generator and counts the `LanguageError`s it throws, by log name (as in
/// `AppleModelTests`).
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
