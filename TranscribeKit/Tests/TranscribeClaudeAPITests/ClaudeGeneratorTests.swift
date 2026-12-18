import Foundation
import Testing
import TranscribeCore
@testable import TranscribeClaudeAPI

/// `TextGenerating` over one Claude model: one streamed request per call, the word limit in the instructions, room
/// for thinking in `max_tokens`, and `LanguageError` only.
@Suite("Claude text generator")
struct ClaudeGeneratorTests {
    static let key = "sk-ant-api03-0123456789abcdefghij"

    static func generator(_ transport: ScriptedClaudeTransport, log: ClaudeFailureLog = ClaudeFailureLog(),
                          model: String = "claude-opus-5-5") -> ClaudeTextGenerator {
        ClaudeTextGenerator(profile: ClaudeModelProfile(model: model), transport: transport, apiKey: key,
                            onFailure: log.record, onSuccess: log.success)
    }

    @Test func sendsTheInstructionsPromptLimitAndEffort() async throws {
        let transport = ScriptedClaudeTransport([.stream(ClaudeSSE.answer(["Notes ", "here."]))])
        let log = ClaudeFailureLog()
        let result = try await Self.generator(transport, log: log).generate(
            GenerationRequest(purpose: .notes, instructions: "Write notes.", prompt: "Priya: hello.",
                              maxResponseTokens: 321),
            guard: .standard)
        #expect(result == GenerationResult(text: "Notes here."))
        #expect(log.succeeded == 1 && log.all.isEmpty)
        let request = try #require(transport.requests.first)
        #expect(request.method == .post && request.path == "/v1/messages")
        #expect(request.apiKey == Self.key)
        let body = try #require(transport.body(0))
        #expect(body["system"]?.string == "Write notes. Keep the whole answer under 190 words.")
        #expect(body["max_tokens"]?.int == 321 + ClaudeTextGenerator.thinkingAllowance)
        #expect(body["output_config"]?["effort"]?.string == "medium")
        #expect(body["messages"]?.array?.first?["content"]?.array?.first?["text"]?.string == "Priya: hello.")
    }

    @Test func shortJobsAskForLowEffort() {
        #expect(ClaudeTextGenerator.effort(.title) == .low)
        #expect(ClaudeTextGenerator.effort(.tags) == .low)
        #expect(ClaudeTextGenerator.effort(.notes) == .medium)
        #expect(ClaudeTextGenerator.effort(.combine) == .medium)
    }

    @Test func aRefusalThrowsRefusal() async {
        let transport = ScriptedClaudeTransport([.stream(ClaudeSSE.answer([], reason: "refusal"))])
        await #expect(throws: LanguageError.refusal) {
            _ = try await Self.generator(transport).generate(
                GenerationRequest(purpose: .notes, instructions: "i", prompt: "p"), guard: .standard)
        }
    }

    @Test func aStreamThatStopsEarlyIsAnError() async {
        let transport = ScriptedClaudeTransport([.stream(ClaudeSSE.start + ClaudeSSE.text(0, ["Half"]))])
        await #expect(throws: LanguageError.other(code: ClaudeErrors.Code.endedEarly)) {
            _ = try await Self.generator(transport).generate(
                GenerationRequest(purpose: .notes, instructions: "i", prompt: "p"), guard: .standard)
        }
    }

    @Test func aRejectedKeyReachesTheCallback() async {
        let transport = ScriptedClaudeTransport([.status(401, #"{"type":"error","error":{"type":"authentication_error"}}"#)])
        let log = ClaudeFailureLog()
        await #expect(throws: LanguageError.unavailable(.keyRejected)) {
            _ = try await Self.generator(transport, log: log).generate(
                GenerationRequest(purpose: .title, instructions: "i", prompt: "p"), guard: .standard)
        }
        #expect(log.all == [.unavailable(.keyRejected)])
        #expect(log.succeeded == 0)
    }

    @Test func anErrorEventInsideTheStreamIsMapped() async {
        let transport = ScriptedClaudeTransport([.stream(ClaudeSSE.start + [
            ClaudeSSE.data(#"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#)])])
        let error = await #expect(throws: LanguageError.self) {
            _ = try await Self.generator(transport).generate(
                GenerationRequest(purpose: .notes, instructions: "i", prompt: "p"), guard: .standard)
        }
        guard case .rateLimited? = error else {
            Issue.record("expected rateLimited, got \(String(describing: error))")
            return
        }
    }

    @Test func noGuidedGenerationAndAnEstimatedCount() async throws {
        let transport = ScriptedClaudeTransport()
        let generator = Self.generator(transport)
        #expect(!generator.info.supportsGuidedGeneration)
        await #expect(throws: LanguageError.unsupportedCapability) {
            _ = try await generator.generateDraft(GenerationRequest(purpose: .draft, instructions: "", prompt: ""))
        }
        let text = String(repeating: "word ", count: 30)
        #expect(try await generator.countTokens(prompt: text) == ClaudeTokenEstimate.message(text))
        #expect(transport.requests.isEmpty)
    }
}
