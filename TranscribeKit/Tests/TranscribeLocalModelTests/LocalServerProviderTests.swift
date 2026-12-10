import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeLocalModel

/// Counts calls of an availability handler.
final class CallCount: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    var handler: @Sendable () -> Void { { [self] in value.withLock { $0 += 1 } } }
}

/// The provider and its look at the server: status by plain GETs, the model matched to the server's name, the
/// context read from each server's own status page, and Ollama's cloud models never used.
@Suite("Local server provider")
struct LocalServerProviderTests {
    static func provider(_ server: ScriptedServer, model: String = "qwen3:14b") -> LocalServerProvider {
        LocalServerProvider(address: server.address, model: model, polls: false)
    }

    @Test func nothingListeningIsServerNotRunning() async throws {
        let port = try await closedPort()
        let provider = LocalServerProvider(address: "http://127.0.0.1:\(port)", model: "qwen3", polls: false)
        #expect(await provider.refresh() == .serverNotRunning)
        #expect(provider.availability() == .unavailable(.serverNotRunning))
        #expect(throws: LanguageError.unavailable(.serverNotRunning)) { _ = try provider.generator() }
        #expect(throws: LanguageError.unavailable(.serverNotRunning)) {
            _ = try provider.chatSession(instructions: "i", toolbox: nil)
        }
    }

    @Test func somethingThatIsNotAModelServerIsServerNotRunning() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .html("<html><body>My web app</body></html>"))
        let provider = Self.provider(server)
        #expect(await provider.refresh() == .serverNotRunning)
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"]), status: 500))
        #expect(await provider.refresh() == .serverNotRunning)
        // A redirect is not a model list either, and is not followed.
        server.route("/v1/models", .redirect(to: "http://127.0.0.1:1/v1/models"))
        #expect(await provider.refresh() == .serverNotRunning)
    }

    @Test func aServerWithoutTheModelIsModelNotDownloaded() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["llama3.2:latest", "qwen3:8b"])))
        let provider = Self.provider(server)
        #expect(await provider.refresh() == .modelNotDownloaded)
        #expect(provider.availability() == .unavailable(.modelNotDownloaded))
        #expect(throws: LanguageError.unavailable(.modelNotDownloaded)) { _ = try provider.generator() }
        // Ollama with no model at all.
        server.route("/v1/models", .json(#"{"object":"list","data":null}"#))
        #expect(await provider.refresh() == .modelNotDownloaded)
    }

    @Test func theModelNameMatchesTheServersOwn() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["llama3.2:latest", "Qwen3:latest", "qwen3:14b"])))
        for (typed, listed) in [("qwen3", "Qwen3:latest"), ("QWEN3:14B", "qwen3:14b"), (" qwen3:14b ", "qwen3:14b"),
                                ("Llama3.2", "llama3.2:latest")] {
            let provider = Self.provider(server, model: typed)
            #expect(await provider.refresh() == .ready(model: listed, serverContext: LocalModelProfile.cautiousContext),
                    "\(typed)")
            #expect(try provider.generator().info.modelID == listed, "\(typed)")
        }
        for typed in ["qwen", "qwen3:4b", "llama3.2:1b"] {
            #expect(await Self.provider(server, model: typed).refresh() == .modelNotDownloaded, "\(typed)")
        }
        #expect(LocalServerProbe.match("qwen3", in: ["qwen3:latest"]) == "qwen3:latest")
        #expect(LocalServerProbe.match("qwen3:latest", in: ["qwen3"]) == nil)
        #expect(LocalServerProbe.match("", in: ["qwen3"]) == nil)
    }

    @Test func aReadyServerGivesAGeneratorWithTheCautiousContext() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = Self.provider(server)
        #expect(provider.status == .serverNotRunning, "before the first look")
        #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 4_096))
        #expect(provider.availability() == .available)
        #expect(provider.status.isReady)
        #expect(provider.kind == .localServer)
        #expect(provider.supports(languageCode: "en") && provider.supports(languageCode: "ja"))
        let info = try provider.generator().info
        #expect(info == LanguageModelInfo(kind: .localServer, modelID: "qwen3:14b",
                                          contextSize: LocalModelProfile(model: "x").contextSize(thinks: false),
                                          supportsGuidedGeneration: false, supportsTools: false))
        #expect(info.contextSize == 3_892)
        #expect(try provider.chatSession(instructions: "i", toolbox: nil).info == info)
        // Looking sends only GETs: no prompt, no model loaded.
        #expect(server.requests.allSatisfy { $0.method == "GET" })
        #expect(server.requests(to: "/v1/chat/completions").isEmpty)
        #expect(Set(server.requests.map(\.path)).isSubset(of: ["/v1/models", "/api/ps", "/props", "/api/v1/models",
                                                               "/api/v0/models", "/api/tags"]))
    }

    static func ollama(_ server: ScriptedServer, loaded context: Int?) {
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let loaded = context.map { #"{"models":[{"name":"qwen3:14b","model":"qwen3:14b","context_length":\#($0)}]}"# }
        server.route("/api/ps", .json(loaded ?? #"{"models":[]}"#))
        server.route("/api/tags", .json(#"{"models":[{"name":"qwen3:14b","model":"qwen3:14b"}]}"#))
    }

    /// Ollama's loaded context is whoever loaded the model last, so looking never reads it: it is the cautious
    /// context until one of Transcribe's own answers shows what the model holds.
    @Test func ollamasContextIsLearntFromAnAnswerNotFromLooking() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: 16_384)
        server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
        let provider = Self.provider(server)
        let calls = CallCount()
        provider.setOnAvailabilityChange(calls.handler)
        #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 4_096))
        #expect(calls.count == 1)
        let generator = try provider.generator()
        #expect(generator.info.contextSize == 4_096 - 4_096 / 20)
        let request = GenerationRequest(purpose: .notes, instructions: "i", prompt: "p")
        #expect(try await generator.generate(request, guard: .standard).text == "ok")
        // The answer confirmed the context: the status and the next generator use it, with no announcement.
        #expect(provider.status == .ready(model: "qwen3:14b", serverContext: 16_384))
        #expect(try provider.generator().info.contextSize == 16_384 - 16_384 / 20)
        #expect(calls.count == 1, "only the context changed")
        // A later look keeps what an answer taught, whatever the loaded list says now.
        Self.ollama(server, loaded: 2_048)
        #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 16_384))
        // More than the largest context is not used.
        Self.ollama(server, loaded: 262_144)
        _ = try await provider.generator().generate(request, guard: .standard)
        #expect(provider.status == .ready(model: "qwen3:14b", serverContext: LocalModelProfile.largestContext))
        #expect(try provider.generator().info.contextSize
                == LocalModelProfile.largestContext - LocalModelProfile.largestContext / 20)
    }

    /// An answer that got less context than its job was budgeted for may have lost the start of its prompt: it is
    /// failed as `contextExceeded`, and the smaller context is used from then on.
    @Test func anAnswerWithLessContextThanBudgetedFails() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: 16_384)
        server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
        let provider = Self.provider(server)
        #expect(await provider.refresh().isReady)
        let request = GenerationRequest(purpose: .notes, instructions: "i", prompt: "p")
        _ = try await provider.generator().generate(request, guard: .standard)
        let budgeted = try provider.generator()
        #expect(budgeted.info.contextSize == 16_384 - 16_384 / 20)
        // Another client reloaded the model with Ollama's default.
        Self.ollama(server, loaded: 4_096)
        await #expect(throws: LanguageError.contextExceeded(limit: 4_096, used: 0)) {
            _ = try await budgeted.generate(request, guard: .standard)
        }
        #expect(provider.status == .ready(model: "qwen3:14b", serverContext: 4_096))
        #expect(try provider.generator().info.contextSize == 4_096 - 4_096 / 20)
        // A chat answer is checked the same way and leaves no half exchange.
        Self.ollama(server, loaded: 16_384)
        _ = try await provider.generator().generate(request, guard: .standard)
        let session = try provider.chatSession(instructions: "i", toolbox: nil)
        Self.ollama(server, loaded: 8_192)
        let (_, error) = await collect(session.respond(to: "q", maxResponseTokens: nil))
        #expect(error as? LanguageError == .contextExceeded(limit: 8_192, used: 0))
        #expect(try await session.transcriptTokens() == LocalTokenEstimate.message("i"))
        // An answer from a server that is not Ollama is not checked against `/api/ps`.
        let llama = try await ScriptedServer()
        llama.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        llama.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
        let other = Self.provider(llama)
        #expect(await other.refresh().isReady)
        _ = try await other.generator().generate(request, guard: .standard)
        #expect(llama.requests(to: "/api/ps").count == 1, "only the look asked")
    }

    /// When Ollama's model list cannot be read, where the model runs is unknown: not ready this time.
    @Test func anUnreadableOllamaModelListIsNotReady() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: nil)
        server.route("/api/tags", .json(#"{"error":"boom"}"#, status: 500))
        let provider = Self.provider(server)
        #expect(await provider.refresh() == .serverNotRunning)
        server.route("/api/tags", .html("<html></html>"))
        #expect(await provider.refresh() == .serverNotRunning)
        Self.ollama(server, loaded: nil)
        #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 4_096))
    }

    @Test func llamaCppAndLMStudioContextsAreRead() async throws {
        let llama = try await ScriptedServer()
        llama.route("/v1/models", .json(SSE.models(["model.gguf"])))
        llama.route("/props", .json(#"{"default_generation_settings":{"n_ctx":8192},"total_slots":1}"#))
        #expect(await Self.provider(llama, model: "model.gguf").refresh()
                == .ready(model: "model.gguf", serverContext: 8_192))

        let lmV1 = try await ScriptedServer()
        lmV1.route("/v1/models", .json(SSE.models(["qwen3-14b"])))
        lmV1.route("/api/v1/models", .json(#"{"models":[{"key":"qwen3-14b","loaded_instances":[{"config":{"context_length":12000}},{"config":{"context_length":9000}}]},{"key":"other","loaded_instances":[{"config":{"context_length":2048}}]}]}"#))
        #expect(await Self.provider(lmV1, model: "qwen3-14b").refresh()
                == .ready(model: "qwen3-14b", serverContext: 9_000))

        let lmV0 = try await ScriptedServer()
        lmV0.route("/v1/models", .json(SSE.models(["qwen3-14b"])))
        lmV0.route("/api/v0/models", .json(#"{"object":"list","data":[{"id":"qwen3-14b","state":"loaded","loaded_context_length":6000,"max_context_length":40960}]}"#))
        #expect(await Self.provider(lmV0, model: "qwen3-14b").refresh()
                == .ready(model: "qwen3-14b", serverContext: 6_000))
        // A model LM Studio has not loaded says nothing about its context.
        lmV0.route("/api/v0/models", .json(#"{"object":"list","data":[{"id":"qwen3-14b","state":"not-loaded","max_context_length":40960}]}"#))
        #expect(await Self.provider(lmV0, model: "qwen3-14b").refresh()
                == .ready(model: "qwen3-14b", serverContext: 4_096))
    }

    /// Ollama passes its cloud models on to ollama.com: never used as a model on this Mac.
    @Test func aCloudModelIsNotOnThisMac() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["gpt-oss:120b-cloud", "remote:latest", "qwen3:14b"])))
        server.route("/api/ps", .json(#"{"models":[]}"#))
        server.route("/api/tags", .json(#"{"models":[{"name":"remote:latest","model":"remote:latest","remote_host":"https://ollama.com:443"},{"name":"qwen3:14b","model":"qwen3:14b"}]}"#))
        for model in ["gpt-oss:120b-cloud", "remote"] {
            let provider = Self.provider(server, model: model)
            #expect(await provider.refresh() == .notOnThisMac, "\(model)")
            #expect(provider.availability() == .unavailable(.notSetUp), "\(model)")
            #expect(throws: LanguageError.unavailable(.notSetUp)) { _ = try provider.generator() }
            #expect(throws: LanguageError.unavailable(.notSetUp)) {
                _ = try provider.chatSession(instructions: "i", toolbox: nil)
            }
        }
        #expect(LocalServerProbe.isCloudName("gpt-oss:cloud") && LocalServerProbe.isCloudName("x:480B-CLOUD"))
        #expect(!LocalServerProbe.isCloudName("cloudy:latest"))
        // An empty remote host is a model on this Mac.
        server.route("/api/tags", .json(#"{"models":[{"name":"qwen3:14b","remote_host":""}]}"#))
        #expect(await Self.provider(server).refresh().isReady)
    }

    /// An empty or foreign address, or an empty model, is not set up: no client is made and nothing is ever sent,
    /// even where the address points at a listening server.
    @Test func aProviderThatIsNotSetUpNeverSendsARequest() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let cases: [(String, String)] = [
            ("", "qwen3:14b"), ("   ", "qwen3:14b"), (server.address, ""), (server.address, "  "),
            ("https://127.0.0.1:\(server.port)", "qwen3:14b"), ("\(server.address)/api", "qwen3:14b"),
            ("http://user@127.0.0.1:\(server.port)", "qwen3:14b"), ("http://192.168.1.5:\(server.port)", "qwen3:14b"),
            ("http://example.com:\(server.port)", "qwen3:14b"),
        ]
        for (address, model) in cases {
            let provider = LocalServerProvider(address: address, model: model, polls: true,
                                               missingInterval: .milliseconds(20), readyInterval: .milliseconds(20))
            #expect(provider.status == .notSetUp, "\(address) \(model)")
            #expect(await provider.refresh() == .notSetUp)
            #expect(provider.availability() == .unavailable(.notSetUp))
            #expect(throws: LanguageError.unavailable(.notSetUp)) { _ = try provider.generator() }
            #expect(throws: LanguageError.unavailable(.notSetUp)) {
                _ = try provider.chatSession(instructions: "i", toolbox: nil)
            }
        }
        let foreign = LocalServerProvider(address: "http://192.168.1.5:11434", model: "m", polls: false)
        #expect(foreign.endpoint == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.requests.isEmpty)
    }

    /// The handler fires when the model becomes ready or stops being ready, and not when only its context changed.
    @Test func theAvailabilityHandlerFiresOnReadinessOnly() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = Self.provider(server)
        let calls = CallCount()
        provider.setOnAvailabilityChange(calls.handler)
        #expect(await provider.refresh().isReady)
        #expect(calls.count == 1)
        #expect(await provider.refresh().isReady)
        #expect(calls.count == 1, "nothing changed")
        server.route("/props", .json(#"{"default_generation_settings":{"n_ctx":16384}}"#))
        #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 16_384))
        #expect(calls.count == 1, "only the context changed")
        server.route("/v1/models", .json(SSE.models(["llama3.2:latest"])))
        #expect(await provider.refresh() == .modelNotDownloaded)
        #expect(calls.count == 2)
        server.stop()
        #expect(await provider.refresh() == .serverNotRunning)
        #expect(calls.count == 3)
        #expect(await provider.refresh() == .serverNotRunning)
        #expect(calls.count == 3)
    }

    /// A call that finds the server gone makes the provider look again at once, without waiting for a poll.
    @Test func aRefusedCallMakesTheProviderLookAgainAtOnce() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = Self.provider(server)
        let calls = CallCount()
        provider.setOnAvailabilityChange(calls.handler)
        #expect(await provider.refresh().isReady)
        let generator = try provider.generator()
        server.stop()
        try await Task.sleep(for: .milliseconds(50))
        await #expect(throws: LanguageError.unavailable(.serverNotRunning)) {
            _ = try await generator.generate(GenerationRequest(purpose: .notes, instructions: "i", prompt: "p"),
                                             guard: .standard)
        }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while provider.status.isReady, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(provider.status == .serverNotRunning)
        #expect(provider.availability() == .unavailable(.serverNotRunning))
        #expect(calls.count == 2)
    }

    /// A chat answer that fails the same way does the same.
    @Test func aRefusedChatAnswerMakesTheProviderLookAgain() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = Self.provider(server)
        #expect(await provider.refresh().isReady)
        let session = try provider.chatSession(instructions: "i", toolbox: nil)
        server.route("/v1/models", .json(SSE.models(["other"])))
        server.route("/v1/chat/completions", .json(#"{"error":"model 'qwen3:14b' not found"}"#, status: 404))
        let (_, error) = await collect(session.respond(to: "q", maxResponseTokens: nil))
        #expect(error as? LanguageError == .unavailable(.modelNotDownloaded))
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while provider.status.isReady, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(provider.status == .modelNotDownloaded)
    }

    /// Polling with short intervals notices a server coming up and going away.
    @Test func pollingFollowsTheServer() async throws {
        let port = try await closedPort()
        let provider = LocalServerProvider(address: "http://127.0.0.1:\(port)", model: "qwen3", polls: true,
                                           missingInterval: .milliseconds(50), readyInterval: .milliseconds(50))
        let calls = CallCount()
        provider.setOnAvailabilityChange(calls.handler)
        try await Task.sleep(for: .milliseconds(200))
        #expect(provider.status == .serverNotRunning)
        let server = try await ScriptedServer(port: port)
        server.route("/v1/models", .json(SSE.models(["qwen3:latest"])))
        let clock = ContinuousClock()
        var deadline = clock.now + .seconds(5)
        while !provider.status.isReady, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(provider.status == .ready(model: "qwen3:latest", serverContext: 4_096))
        server.stop()
        deadline = clock.now + .seconds(5)
        while provider.status.isReady, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(provider.status == .serverNotRunning)
        #expect(calls.count == 2)
    }

    @Test func theLogNamesCarryNoAddressOrModel() {
        #expect(LocalServerProvider.logName(.ready(model: "secret-model", serverContext: 8_192)) == "ready context 8192")
        for status in [LocalServerStatus.notSetUp, .serverNotRunning, .modelNotDownloaded, .notOnThisMac,
                       .ready(model: "secret-model", serverContext: 1)] {
            #expect(!LocalServerProvider.logName(status).contains("secret"))
        }
    }

    // MARK: Confirming Ollama's context (review fixes)

    /// Not Ollama's list, a model missing from it, or a list that cannot be read: an answer confirms nothing.
    @Test func confirmingChangesNothingWhenOllamaSaysNothingUseful() async throws {
        let request = GenerationRequest(purpose: .notes, instructions: "i", prompt: "p")
        for loaded in [#"{"models":[{"name":"llama3.2:latest","context_length":2048}]}"#, #"{"models":[]}"#] {
            let server = try await ScriptedServer()
            Self.ollama(server, loaded: nil)
            server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
            let provider = Self.provider(server)
            #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 4_096))
            server.route("/api/ps", .json(loaded))
            #expect(try await provider.generator().generate(request, guard: .standard).text == "ok")
            #expect(provider.status == .ready(model: "qwen3:14b", serverContext: 4_096))
        }
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: nil)
        server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
        let provider = Self.provider(server)
        #expect(await provider.refresh().isReady)
        server.route("/api/ps", .json(#"{"error":"boom"}"#, status: 500))
        #expect(try await provider.generator().generate(request, guard: .standard).text == "ok")
        #expect(provider.status == .ready(model: "qwen3:14b", serverContext: 4_096))
    }

    /// The check runs once per call, after the answer that counts: not after a failed answer, and not after an
    /// all-thinking answer that was asked again.
    @Test func confirmingAsksOllamaOnceAfterTheFinalAnswer() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: 4_096)
        server.route("/v1/chat/completions",
                     .sse([SSE.reasoning("thinking"), SSE.finish("length"), SSE.done]),
                     .sse(SSE.answer(["ok"])),
                     .json(#"{"error":"boom"}"#, status: 500))
        let provider = Self.provider(server)
        #expect(await provider.refresh().isReady)
        let looked = server.requests(to: "/api/ps").count
        let request = GenerationRequest(purpose: .notes, instructions: "i", prompt: "p")
        #expect(try await provider.generator().generate(request, guard: .standard).text == "ok")
        #expect(server.requests(to: "/v1/chat/completions").count == 2)
        #expect(server.requests(to: "/api/ps").count == looked + 1)
        await #expect(throws: LanguageError.other(code: LocalErrors.Code.httpBase + 500)) {
            _ = try await provider.generator().generate(request, guard: .standard)
        }
        #expect(server.requests(to: "/api/ps").count == looked + 1)
    }

    /// The cloud check fails closed: Ollama's model list that does not answer is not a model on this Mac yet.
    @Test func ollamasModelListThatDoesNotAnswerFailsClosed() async throws {
        for tags in [ScriptedServer.Reply.json(#"{"error":"nope"}"#, status: 404), .html("<html></html>"),
                     .json(#"{"data":[]}"#), .sse([], hold: true)] {
            let server = try await ScriptedServer()
            Self.ollama(server, loaded: nil)
            server.route("/api/tags", tags)
            let client = try client(for: server)
            let finding = await LocalServerProbe.run(client: client, model: "qwen3:14b")
            #expect(finding.status == .serverNotRunning)
            #expect(finding.failure == .timedOut)
            #expect(finding.isOllama)
            server.stop()
        }
        // When it answers, as before.
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: 8_192)
        let finding = await LocalServerProbe.run(client: try client(for: server), model: "qwen3:14b")
        #expect(finding == .init(status: .ready(model: "qwen3:14b", serverContext: 4_096), failure: nil, isOllama: true))
        let known = await LocalServerProbe.run(client: try client(for: server), model: "qwen3:14b", ollamaContext: 12_000)
        #expect(known.status == .ready(model: "qwen3:14b", serverContext: 12_000))
        // A server that is not Ollama is never Ollama.
        let llama = try await ScriptedServer()
        llama.route("/v1/models", .json(SSE.models(["m"])))
        llama.route("/props", .json(#"{"default_generation_settings":{"n_ctx":8192}}"#))
        let other = await LocalServerProbe.run(client: try client(for: llama), model: "m", ollamaContext: 12_000)
        #expect(other == .init(status: .ready(model: "m", serverContext: 8_192), failure: nil, isOllama: false))
    }

    // MARK: Looks and the handler (review fixes)

    /// The first look can end before the handler is set: that change is told as soon as the handler arrives, once.
    @Test func aChangeBeforeTheHandlerIsToldWhenItArrives() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = Self.provider(server)
        #expect(await provider.refresh().isReady)
        let first = CallCount()
        provider.setOnAvailabilityChange(first.handler)
        #expect(first.count == 1)
        let second = CallCount()
        provider.setOnAvailabilityChange(second.handler)
        #expect(second.count == 0, "told once only")
        #expect(first.count == 1)
        // A context-only change is no announcement, so nothing is missed either.
        let quiet = Self.provider(server)
        server.route("/props", .json(#"{"default_generation_settings":{"n_ctx":8192}}"#))
        let late = CallCount()
        #expect(await quiet.refresh().isReady)
        quiet.setOnAvailabilityChange(late.handler)
        #expect(late.count == 1)
        server.route("/props", .json(#"{"default_generation_settings":{"n_ctx":16384}}"#))
        #expect(await quiet.refresh() == .ready(model: "qwen3:14b", serverContext: 16_384))
        #expect(late.count == 1)
    }

    /// Two looks at once: the one started later decides; the earlier one's late result is dropped.
    @Test func ofTwoLooksTheLaterOneDecides() async throws {
        let server = try await ScriptedServer()
        // The first look's request hangs until the client's 2 s limit; the second is answered at once.
        server.route("/v1/models", .sse([], hold: true), .json(SSE.models(["qwen3:14b"])))
        let provider = Self.provider(server)
        let calls = CallCount()
        provider.setOnAvailabilityChange(calls.handler)
        let early = Task { await provider.refresh() }
        #expect(await server.wait { $0.requests(to: "/v1/models").count == 1 })
        #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 4_096))
        #expect(calls.count == 1)
        let earlyResult = await early.value
        #expect(earlyResult == .ready(model: "qwen3:14b", serverContext: 4_096), "the dropped look returns the current status")
        #expect(provider.status.isReady)
        #expect(calls.count == 1)
    }

    /// A look whose request was cancelled found nothing out and changes nothing.
    @Test func aCancelledLookChangesNothing() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])), .sse([], hold: true))
        let provider = Self.provider(server)
        let calls = CallCount()
        provider.setOnAvailabilityChange(calls.handler)
        #expect(await provider.refresh().isReady)
        let look = Task { await provider.refresh() }
        #expect(await server.wait { $0.requests(to: "/v1/models").count == 2 })
        look.cancel()
        #expect(await look.value == .ready(model: "qwen3:14b", serverContext: 4_096))
        #expect(provider.status.isReady)
        #expect(calls.count == 1)
    }

    /// A call that finds the server gone restarts the poll: it looks at once and then at the missing interval, not
    /// after the ready interval it was sleeping.
    @Test func aRefusedCallRestartsThePoll() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let port = server.port
        let provider = LocalServerProvider(address: server.address, model: "qwen3:14b", polls: true,
                                           missingInterval: .milliseconds(50), readyInterval: .seconds(600))
        let clock = ContinuousClock()
        var deadline = clock.now + .seconds(5)
        while !provider.status.isReady, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(provider.status.isReady)
        let generator = try provider.generator()
        server.stop()
        try await Task.sleep(for: .milliseconds(50))
        await #expect(throws: LanguageError.unavailable(.serverNotRunning)) {
            _ = try await generator.generate(GenerationRequest(purpose: .notes, instructions: "i", prompt: "p"),
                                             guard: .standard)
        }
        deadline = clock.now + .seconds(3)
        while provider.status.isReady, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(provider.status == .serverNotRunning)
        // The server comes back: the restarted poll finds it within the missing interval, long before 600 s.
        let back = try await ScriptedServer(port: port)
        back.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        deadline = clock.now + .seconds(5)
        while !provider.status.isReady, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(provider.status.isReady)
        back.stop()
    }

    /// A stream cut off mid-answer (the server stopped, `endedEarly`) makes the provider look again at once; an
    /// ordinary server error does not.
    @Test func aStreamCutOffMidAnswerMakesTheProviderLookAgain() async throws {
        let server = try await ScriptedServer()
        // The first look finds the model; the look the failure starts finds the server gone.
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])), .html("<html>gone</html>"))
        server.route("/v1/chat/completions", .json(#"{"error":"boom"}"#, status: 500),
                     .sse([SSE.content("Half an ans")], cutOff: true))
        let provider = Self.provider(server)
        let calls = CallCount()
        provider.setOnAvailabilityChange(calls.handler)
        #expect(await provider.refresh().isReady)
        let generator = try provider.generator()
        let request = GenerationRequest(purpose: .notes, instructions: "i", prompt: "p")
        await #expect(throws: LanguageError.other(code: LocalErrors.Code.httpBase + 500)) {
            _ = try await generator.generate(request, guard: .standard)
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.requests(to: "/v1/models").count == 1, "a server error is no reason to look again")
        #expect(provider.status.isReady)
        await #expect(throws: LanguageError.other(code: LocalErrors.Code.endedEarly)) {
            _ = try await generator.generate(request, guard: .standard)
        }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while provider.status.isReady, clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(provider.status == .serverNotRunning)
        #expect(calls.count == 2)
    }
}
