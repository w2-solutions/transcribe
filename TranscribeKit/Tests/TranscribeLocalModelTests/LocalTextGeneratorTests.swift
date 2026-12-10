import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeLocalModel

/// The errors a generator or session reported through its failure callback.
final class FailureLog: Sendable {
    private let value = Mutex<[LanguageError]>([])
    var all: [LanguageError] { value.withLock { $0 } }
    var record: @Sendable (LanguageError) -> Void { { [self] error in value.withLock { $0.append(error) } } }
}

/// `TextGenerating` over a local server: one request per call, the sampling mapped, the repetition guard run while
/// the answer streams, and `LanguageError` only.
@Suite("Local text generator")
struct LocalTextGeneratorTests {
    static let profile = LocalModelProfile(model: "qwen3:14b", serverContext: 8_192)

    static func generator(_ server: ScriptedServer, failures: FailureLog = FailureLog(),
                          traits: LocalModelTraits = LocalModelTraits()) throws -> LocalTextGenerator {
        LocalTextGenerator(client: try client(for: server), profile: profile, traits: traits,
                           onFailure: failures.record)
    }

    @Test func sendsTheInstructionsAndThePromptWithTheRequestsLimits() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse(SSE.answer(["Notes ", "here."])))
        let generator = try Self.generator(server)
        let result = try await generator.generate(
            GenerationRequest(purpose: .notes, instructions: "Write notes.", prompt: "Priya: hello.",
                              maxResponseTokens: 321, temperature: 0.7, sampling: .greedy),
            guard: .standard)
        #expect(result == GenerationResult(text: "Notes here."))
        let body = try #require(server.requests.first?.json)
        #expect(body["model"] as? String == "qwen3:14b")
        let messages = try #require(body["messages"] as? [[String: String]])
        // The answer's limit is also said in words, after the instructions (321 tokens: under 170 words).
        #expect(messages == [["role": "system", "content": "Write notes. Keep the whole answer under 170 words."],
                             ["role": "user", "content": "Priya: hello."]])
        #expect(body["max_tokens"] as? Int == 321)
        // Greedy is temperature 0, whatever the request's temperature.
        #expect(body["temperature"] as? Double == 0)
        #expect(body["top_p"] == nil && body["seed"] == nil)
        #expect(body["stream"] as? Bool == true)
    }

    @Test func randomSamplingSendsItsThresholdSeedAndTemperature() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
        let generator = try Self.generator(server)
        _ = try await generator.generate(
            GenerationRequest(purpose: .labelledText, instructions: "", prompt: "p", maxResponseTokens: nil,
                              temperature: 0.6, sampling: .random(probabilityThreshold: 0.9, seed: UInt64.max)),
            guard: .standard)
        let body = try #require(server.requests.first?.json)
        #expect(body["temperature"] as? Double == 0.6)
        #expect(body["top_p"] as? Double == 0.9)
        #expect(body["seed"] as? Int == OpenAIWire.seed(UInt64.max))
        #expect(body["max_tokens"] == nil)
        // No instructions, no system message.
        #expect((body["messages"] as? [[String: String]]) == [["role": "user", "content": "p"]])
    }

    /// The guard cuts a looping answer: the result keeps the text before the repeat, and reading stops, which
    /// closes the connection while the server still had more to send.
    @Test func theRepetitionGuardStopsALoopingStream() async throws {
        let server = try await ScriptedServer()
        let loop = Array(repeating: SSE.content("The team agreed to book the hall. "), count: 60)
        server.route("/v1/chat/completions", .sse([SSE.content("Summary: ")] + loop + [SSE.finish(), SSE.done],
                                                  delay: .milliseconds(10)))
        let generator = try Self.generator(server)
        let result = try await generator.generate(
            GenerationRequest(purpose: .notes, instructions: "i", prompt: "p", maxResponseTokens: 500),
            guard: .standard)
        #expect(result.repetition != nil)
        #expect(result.text.hasPrefix("Summary: The team agreed to book the hall."))
        #expect(result.text.count < 120)
        #expect(await server.wait(.seconds(3)) { $0.streams.first?.clientClosed == true })
        let stream = try #require(server.streams.first)
        #expect(stream.sent < stream.total, "sent \(stream.sent) of \(stream.total)")
    }

    @Test func thereIsNoGuidedGeneration() async throws {
        let server = try await ScriptedServer()
        let generator = try Self.generator(server)
        #expect(!generator.info.supportsGuidedGeneration)
        #expect(generator.info.kind == .localServer)
        #expect(generator.info.modelID == "qwen3:14b")
        #expect(generator.info.contextSize == Self.profile.contextSize(thinks: false))
        await #expect(throws: LanguageError.unsupportedCapability) {
            _ = try await generator.generateDraft(GenerationRequest(purpose: .draft, instructions: "", prompt: ""))
        }
        #expect(server.requests.isEmpty)
    }

    @Test func countsTokensByTheEstimate() async throws {
        let server = try await ScriptedServer()
        let generator = try Self.generator(server)
        let text = String(repeating: "word ", count: 30)
        #expect(try await generator.countTokens(prompt: text) == LocalTokenEstimate.message(text))
        // The instructions' count includes the word limit `generate` adds.
        #expect(try await generator.countTokens(instructions: text)
                == LocalTokenEstimate.message(text) + LocalTokenEstimate.tokens(LocalTextGenerator.wordLimit(1_000)))
        #expect(server.requests.isEmpty)
    }

    /// Stopped part way, the call is cancelled, never a cut answer passed off as finished.
    @Test func aCancelledCallThrowsCancelled() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse([SSE.content("A beginning")], hold: true))
        let failures = FailureLog()
        let generator = try Self.generator(server, failures: failures)
        let call = Task {
            try await generator.generate(GenerationRequest(purpose: .notes, instructions: "i", prompt: "p"),
                                         guard: .standard)
        }
        #expect(await server.wait { $0.streams.first?.sent == 1 })
        try await Task.sleep(for: .milliseconds(50))
        call.cancel()
        await #expect(throws: LanguageError.cancelled) { _ = try await call.value }
        #expect(await server.wait(.seconds(3)) { $0.streams.first?.clientClosed == true })
        // A cancelled call is still a failed call for the callback; the provider ignores all but `.unavailable`.
        #expect(failures.all.allSatisfy { $0 == .cancelled })
    }

    @Test func failuresAreLanguageErrorsAndReachTheCallback() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .json(#"{"error":"model 'qwen3:14b' not found"}"#, status: 404),
                     .json(#"{"error":"boom"}"#, status: 500))
        let failures = FailureLog()
        let generator = try Self.generator(server, failures: failures)
        let request = GenerationRequest(purpose: .notes, instructions: "i", prompt: "p")
        await #expect(throws: LanguageError.unavailable(.modelNotDownloaded)) {
            _ = try await generator.generate(request, guard: .standard)
        }
        await #expect(throws: LanguageError.other(code: LocalErrors.Code.httpBase + 500)) {
            _ = try await generator.generate(request, guard: .standard)
        }
        #expect(failures.all == [.unavailable(.modelNotDownloaded), .other(code: LocalErrors.Code.httpBase + 500)])

        let port = try await closedPort()
        let gone = LocalTextGenerator(client: LoopbackHTTPClient(endpoint: LoopbackEndpoint(port: port)),
                                      profile: Self.profile, onFailure: failures.record)
        await #expect(throws: LanguageError.unavailable(.serverNotRunning)) {
            _ = try await gone.generate(request, guard: .standard)
        }
        #expect(failures.all.last == .unavailable(.serverNotRunning))
    }

    /// Each call is one request with only its own messages: nothing carries over.
    @Test func callsShareNothing() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse(SSE.answer(["one"])), .sse(SSE.answer(["two"])))
        let generator = try Self.generator(server)
        _ = try await generator.generate(GenerationRequest(purpose: .notes, instructions: "i", prompt: "first"),
                                         guard: .standard)
        let second = try await generator.generate(GenerationRequest(purpose: .notes, instructions: "i", prompt: "second"),
                                                  guard: .standard)
        #expect(second.text == "two")
        let messages = try #require(server.requests.last?.json?["messages"] as? [[String: String]])
        #expect(messages == [["role": "system", "content": "i"], ["role": "user", "content": "second"]])
    }

    /// A local model does not know its token limit, so the limit is said in words: a little over half a word a token,
    /// rounded down to tens, at least 10. No limit, no sentence.
    @Test func theWordLimitFollowsTheTokenLimit() async throws {
        #expect(LocalTextGenerator.wordLimit(1_000) == "Keep the whole answer under 550 words.")
        #expect(LocalTextGenerator.wordLimit(486) == "Keep the whole answer under 260 words.")
        #expect(LocalTextGenerator.wordLimit(20) == "Keep the whole answer under 10 words.")
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
        let generator = try Self.generator(server)
        _ = try await generator.generate(GenerationRequest(purpose: .notes, instructions: "Write notes.", prompt: "p"),
                                         guard: .standard)
        _ = try await generator.generate(GenerationRequest(purpose: .notes, instructions: "", prompt: "p",
                                                           maxResponseTokens: 100), guard: .standard)
        let sent = server.requests.compactMap { $0.json?["messages"] as? [[String: String]] }
        #expect(sent[0] == [["role": "system", "content": "Write notes."], ["role": "user", "content": "p"]])
        #expect(sent[1] == [["role": "system", "content": "Keep the whole answer under 50 words."],
                            ["role": "user", "content": "p"]])
    }
}
