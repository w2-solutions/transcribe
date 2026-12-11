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

/// Waits until `condition` holds, checking every 10 ms, for at most `timeout`.
func eventually(_ timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// One model on a monitored server (`LocalModelProvider`, rewritten from milestone 1's `LocalServerProvider`): its
/// status from the monitor's last look, the model matched to the server's name, the context each server's own page
/// gives, Ollama's cloud models never used, and a failed call that makes the monitor look again at once.
@Suite("Local model provider")
struct LocalModelProviderTests {
    /// A provider of `model` on a monitor of `server` that does not poll; the server's kind is given (`other` by
    /// default: no status page asked).
    static func provider(_ server: ScriptedServer, model: String = "qwen3:14b",
                         kind: ServerKind = .other) throws -> LocalModelProvider {
        let monitor = LocalServerMonitor(endpoint: try #require(LoopbackEndpoint(server.address)), rule: .known(kind),
                                         polls: false)
        return LocalModelProvider(monitor: monitor, model: model)
    }

    static let fast = LocalServerMonitor.Pace(idle: .milliseconds(50), missing: .milliseconds(50),
                                              ready: .milliseconds(50), notOpenAI: .milliseconds(50))

    /// Ollama's pages: the model list, its loaded models (with the context given), its tags, and `/api/show`.
    static func ollama(_ server: ScriptedServer, loaded context: Int?) {
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let loaded = context.map { #"{"models":[{"name":"qwen3:14b","model":"qwen3:14b","context_length":\#($0)}]}"# }
        server.route("/api/ps", .json(loaded ?? #"{"models":[]}"#))
        server.route("/api/tags", .json(#"{"models":[{"name":"qwen3:14b","model":"qwen3:14b","digest":"d1"}]}"#))
        server.route("/api/show", .json(#"{"capabilities":["completion","tools"]}"#))
    }

    /// A chat offers the tools unless the server says the model takes none, the server is `mlx_lm.server`, or a
    /// request with tools was refused (blueprint §6).
    @Test func chatsOfferToolsAsTheServerSays() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: nil)
        let ollama = try Self.provider(server, kind: .ollama)
        #expect(await ollama.refresh().isReady)
        #expect(try ollama.chatSession(instructions: "i", toolbox: nil).info.supportsTools)
        server.route("/api/tags", .json(#"{"models":[{"name":"qwen3:14b","model":"qwen3:14b","digest":"d2"}]}"#))
        server.route("/api/show", .json(#"{"capabilities":["completion"]}"#))
        #expect(await ollama.refresh().isReady)
        #expect(!(try ollama.chatSession(instructions: "i", toolbox: nil).info.supportsTools))

        // `mlx_lm.server` offers its models; one of them gets no tools.
        let mlx = try Self.provider(server, kind: .mlx)
        #expect(await mlx.refresh().isReady)
        #expect(!(try mlx.chatSession(instructions: "i", toolbox: nil).info.supportsTools))

        // A server that says nothing about tools gets them.
        let other = try Self.provider(server)
        #expect(await other.refresh().isReady)
        #expect(try other.chatSession(instructions: "i", toolbox: nil).info.supportsTools)
    }

    @Test func nothingListeningIsServerNotRunning() async throws {
        let port = try await closedPort()
        let monitor = LocalServerMonitor(endpoint: LoopbackEndpoint(port: port), rule: .known(.ollama), polls: false)
        let provider = LocalModelProvider(monitor: monitor, model: "qwen3")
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
        let provider = try Self.provider(server)
        #expect(await provider.refresh() == .serverNotRunning)
        #expect(provider.monitor.snapshot.state == .notOpenAI)
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"]), status: 500))
        #expect(await provider.refresh() == .serverNotRunning)
        // A redirect is not a model list either, and is not followed.
        server.route("/v1/models", .redirect(to: "http://127.0.0.1:1/v1/models"))
        #expect(await provider.refresh() == .serverNotRunning)
    }

    @Test func aServerWithoutTheModelIsModelNotDownloaded() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["llama3.2:latest", "qwen3:8b"])))
        let provider = try Self.provider(server)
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
            let provider = try Self.provider(server, model: typed)
            #expect(await provider.refresh() == .ready(model: listed, serverContext: LocalModelProfile.cautiousContext),
                    "\(typed)")
            #expect(try provider.generator().info.modelID == listed, "\(typed)")
        }
        for typed in ["qwen", "qwen3:4b", "llama3.2:1b"] {
            #expect(await (try Self.provider(server, model: typed)).refresh() == .modelNotDownloaded, "\(typed)")
        }
        #expect(ServerSnapshot.match("qwen3", in: ["qwen3:latest"]) == "qwen3:latest")
        #expect(ServerSnapshot.match("qwen3:latest", in: ["qwen3"]) == nil)
        #expect(ServerSnapshot.match("", in: ["qwen3"]) == nil)
    }

    /// A typed server that says its context in `/v1/models` is budgeted with it, up to the largest
    /// used, whether its models are added by themselves (`other`) or only offered (a `/health` like
    /// `mlx_lm.server`'s). One that says none keeps the cautious context.
    @Test func aTypedServersListedContextIsUsed() async throws {
        let cases: [(health: String?, entry: String, listed: Int, used: Int)] = [
            (#"{"status":"ok"}"#, #","context_length":1048576,"max_model_len":1048576"#, 1_048_576, 32_768),
            (nil, #","context_length":1048576"#, 1_048_576, 32_768),
            (#"{"status":"ok"}"#, #","max_model_len":8192"#, 8_192, 8_192),
            (nil, #","context_length":16384,"max_model_len":8192"#, 8_192, 8_192),
            (nil, #","context_window":16384"#, 16_384, 16_384),
            (#"{"status":"ok"}"#, #","max_context_length":12000"#, 12_000, 12_000),
            (#"{"status":"ok"}"#, "", 4_096, 4_096),
            (nil, #","context_length":0,"max_model_len":"big""#, 4_096, 4_096),
        ]
        for (health, entry, listed, used) in cases {
            let server = try await ScriptedServer()
            server.route("/v1/models", .json(#"{"object":"list","data":[{"id":"qwen"\#(entry)}]}"#))
            if let health { server.route("/health", .json(health)) }
            let monitor = LocalServerMonitor(endpoint: try #require(LoopbackEndpoint(server.address)), rule: .typed,
                                             polls: false)
            let provider = LocalModelProvider(monitor: monitor, model: "qwen")
            #expect(await provider.refresh() == .ready(model: "qwen", serverContext: listed), "\(entry)")
            #expect(monitor.kind == (health == nil ? .other : .mlx))
            #expect(try provider.generator().info.contextSize
                    == LocalModelProfile(model: "qwen", serverContext: used).contextSize(thinks: false), "\(entry)")
            server.stop()
        }
    }

    @Test func aReadyServerGivesAGeneratorWithTheCautiousContext() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = try Self.provider(server)
        #expect(provider.status == .serverNotRunning, "before the first look")
        #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 4_096))
        #expect(provider.availability() == .available)
        #expect(provider.status.isReady)
        #expect(provider.kind == .localServer)
        #expect(provider.supports(languageCode: "en") && provider.supports(languageCode: "ja"))
        let info = try provider.generator().info
        #expect(info == LanguageModelInfo(kind: .localServer, modelID: "qwen3:14b",
                                          contextSize: LocalModelProfile(model: "x").contextSize(thinks: false),
                                          supportsGuidedGeneration: false, supportsTools: true))
        #expect(info.contextSize == 3_892)
        #expect(try provider.chatSession(instructions: "i", toolbox: nil).info == info)
        // Looking sends only GETs: no prompt, no model loaded.
        #expect(server.requests.allSatisfy { $0.method == "GET" })
        #expect(server.requests(to: "/v1/chat/completions").isEmpty)
    }

    /// Ollama's loaded context is whoever loaded the model last, so looking never reads it: it is the cautious
    /// context until one of Transcribe's own answers shows what the model holds.
    @Test func ollamasContextIsLearntFromAnAnswerNotFromLooking() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: 16_384)
        server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
        let provider = try Self.provider(server, kind: .ollama)
        let calls = CallCount()
        provider.setOnAvailabilityChange(calls.handler)
        #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 4_096))
        #expect(calls.count == 1)
        #expect(server.requests(to: "/api/ps").isEmpty, "a look never reads Ollama's loaded context")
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
        let provider = try Self.provider(server, kind: .ollama)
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
        let other = try Self.provider(llama, kind: .llamacpp)
        #expect(await other.refresh().isReady)
        _ = try await other.generator().generate(request, guard: .standard)
        #expect(llama.requests(to: "/api/ps").isEmpty)
    }

    /// When Ollama's model list cannot be read, where the model runs is unknown: not ready this time.
    @Test func anUnreadableOllamaModelListIsNotReady() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: nil)
        server.route("/api/tags", .json(#"{"error":"boom"}"#, status: 500))
        let provider = try Self.provider(server, kind: .ollama)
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
        #expect(await (try Self.provider(llama, model: "model.gguf", kind: .llamacpp)).refresh()
                == .ready(model: "model.gguf", serverContext: 8_192))

        let lmV1 = try await ScriptedServer()
        lmV1.route("/v1/models", .json(SSE.models(["qwen3-14b"])))
        lmV1.route("/api/v1/models", .json(#"{"models":[{"key":"qwen3-14b","type":"llm","loaded_instances":[{"config":{"context_length":12000}},{"config":{"context_length":9000}}]},{"key":"other","loaded_instances":[{"config":{"context_length":2048}}]}]}"#))
        #expect(await (try Self.provider(lmV1, model: "qwen3-14b", kind: .lmstudio)).refresh()
                == .ready(model: "qwen3-14b", serverContext: 9_000))

        let lmV0 = try await ScriptedServer()
        lmV0.route("/v1/models", .json(SSE.models(["qwen3-14b"])))
        lmV0.route("/api/v0/models", .json(#"{"object":"list","data":[{"id":"qwen3-14b","type":"llm","state":"loaded","loaded_context_length":6000,"max_context_length":40960}]}"#))
        #expect(await (try Self.provider(lmV0, model: "qwen3-14b", kind: .lmstudio)).refresh()
                == .ready(model: "qwen3-14b", serverContext: 6_000))
    }

    /// LM Studio lists a model it has not loaded: not ready, with its own reason (D21).
    @Test func aModelLMStudioHasNotLoadedIsNotLoaded() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3-14b"])))
        server.route("/api/v0/models", .json(#"{"object":"list","data":[{"id":"qwen3-14b","type":"llm","state":"not-loaded","max_context_length":40960}]}"#))
        let provider = try Self.provider(server, model: "qwen3-14b", kind: .lmstudio)
        #expect(await provider.refresh() == .notLoaded)
        #expect(provider.availability() == .unavailable(.notLoaded))
        #expect(throws: LanguageError.unavailable(.notLoaded)) { _ = try provider.generator() }
        // A server that answers a request for it with "not loaded" reads the same.
        #expect(LocalErrors.map(OpenAIWire.failure(status: 400, body: Data(#"{"error":{"message":"Model qwen3-14b is not loaded"}}"#.utf8)),
                                contextSize: 4_096) == .unavailable(.notLoaded))
    }

    /// Ollama passes its cloud models on to ollama.com: never used as a model on this Mac, and said so in its own
    /// words, apart from an address that is not on this Mac.
    @Test func aCloudModelIsNotOnThisMac() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["gpt-oss:120b-cloud", "remote:latest", "qwen3:14b"])))
        server.route("/api/ps", .json(#"{"models":[]}"#))
        server.route("/api/tags", .json(#"{"models":[{"name":"remote:latest","model":"remote:latest","remote_host":"https://ollama.com:443"},{"name":"qwen3:14b","model":"qwen3:14b"}]}"#))
        server.route("/api/show", .json(#"{"capabilities":["completion"]}"#))
        for model in ["gpt-oss:120b-cloud", "remote"] {
            let provider = try Self.provider(server, model: model, kind: .ollama)
            #expect(await provider.refresh() == .notOnThisMac, "\(model)")
            #expect(provider.availability() == .unavailable(.notOnThisMac), "\(model)")
            #expect(throws: LanguageError.unavailable(.notOnThisMac)) { _ = try provider.generator() }
            #expect(throws: LanguageError.unavailable(.notOnThisMac)) {
                _ = try provider.chatSession(instructions: "i", toolbox: nil)
            }
        }
        #expect(ServerProbe.isCloudName("gpt-oss:cloud") && ServerProbe.isCloudName("x:480B-CLOUD"))
        #expect(!ServerProbe.isCloudName("cloudy:latest"))
        // An empty remote host is a model on this Mac.
        server.route("/api/tags", .json(#"{"models":[{"name":"qwen3:14b","remote_host":""}]}"#))
        #expect(await (try Self.provider(server, kind: .ollama)).refresh().isReady)
    }

    /// The handler fires when the model becomes ready or stops being ready, and not when only its context changed.
    @Test func theAvailabilityHandlerFiresOnReadinessOnly() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = try Self.provider(server, kind: .llamacpp)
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

    /// A call that finds the server gone makes the monitor look again at once, without waiting for a poll.
    @Test func aRefusedCallMakesTheProviderLookAgainAtOnce() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = try Self.provider(server)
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
        #expect(await eventually(.seconds(3)) { !provider.status.isReady })
        #expect(provider.status == .serverNotRunning)
        #expect(provider.availability() == .unavailable(.serverNotRunning))
        #expect(calls.count == 2)
    }

    /// A chat answer that fails the same way does the same.
    @Test func aRefusedChatAnswerMakesTheProviderLookAgain() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = try Self.provider(server)
        #expect(await provider.refresh().isReady)
        let session = try provider.chatSession(instructions: "i", toolbox: nil)
        server.route("/v1/models", .json(SSE.models(["other"])))
        server.route("/v1/chat/completions", .json(#"{"error":"model 'qwen3:14b' not found"}"#, status: 404))
        let (_, error) = await collect(session.respond(to: "q", maxResponseTokens: nil))
        #expect(error as? LanguageError == .unavailable(.modelNotDownloaded))
        #expect(await eventually(.seconds(3)) { !provider.status.isReady })
        #expect(provider.status == .modelNotDownloaded)
    }

    /// Polling with short intervals notices a server coming up and going away.
    @Test func pollingFollowsTheServer() async throws {
        let port = try await closedPort()
        let monitor = LocalServerMonitor(endpoint: LoopbackEndpoint(port: port), rule: .known(.other), pace: Self.fast)
        let provider = LocalModelProvider(monitor: monitor, model: "qwen3")
        let calls = CallCount()
        provider.setOnAvailabilityChange(calls.handler)
        try await Task.sleep(for: .milliseconds(200))
        #expect(provider.status == .serverNotRunning)
        let server = try await ScriptedServer(port: port)
        server.route("/v1/models", .json(SSE.models(["qwen3:latest"])))
        #expect(await eventually { provider.status.isReady })
        #expect(provider.status == .ready(model: "qwen3:latest", serverContext: 4_096))
        server.stop()
        #expect(await eventually { !provider.status.isReady })
        #expect(provider.status == .serverNotRunning)
        #expect(calls.count == 2)
        monitor.stop()
    }

    // MARK: Confirming Ollama's context

    /// Not Ollama's list, a model missing from it, or a list that cannot be read: an answer confirms nothing.
    @Test func confirmingChangesNothingWhenOllamaSaysNothingUseful() async throws {
        let request = GenerationRequest(purpose: .notes, instructions: "i", prompt: "p")
        for loaded in [#"{"models":[{"name":"llama3.2:latest","context_length":2048}]}"#, #"{"models":[]}"#] {
            let server = try await ScriptedServer()
            Self.ollama(server, loaded: nil)
            server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
            let provider = try Self.provider(server, kind: .ollama)
            #expect(await provider.refresh() == .ready(model: "qwen3:14b", serverContext: 4_096))
            server.route("/api/ps", .json(loaded))
            #expect(try await provider.generator().generate(request, guard: .standard).text == "ok")
            #expect(provider.status == .ready(model: "qwen3:14b", serverContext: 4_096))
        }
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: nil)
        server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
        let provider = try Self.provider(server, kind: .ollama)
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
        let provider = try Self.provider(server, kind: .ollama)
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

    /// The cloud check fails closed: Ollama's model list that does not answer adds no model.
    @Test func ollamasModelListThatDoesNotAnswerFailsClosed() async throws {
        for tags in [ScriptedServer.Reply.json(#"{"error":"nope"}"#, status: 404), .html("<html></html>"),
                     .json(#"{"data":[]}"#), .sse([], hold: true)] {
            let server = try await ScriptedServer()
            Self.ollama(server, loaded: nil)
            server.route("/api/tags", tags)
            let look = await ServerProbe.look(client: try client(for: server), rule: .known(.ollama))
            #expect(look.snapshot.state == .unverified)
            #expect(look.snapshot.failure == .timedOut)
            #expect(look.snapshot.kind == .ollama)
            #expect(look.snapshot.models.isEmpty)
            server.stop()
        }
        // When it answers, as before.
        let server = try await ScriptedServer()
        Self.ollama(server, loaded: 8_192)
        let look = await ServerProbe.look(client: try client(for: server), rule: .known(.ollama))
        #expect(look.snapshot.state == .running)
        #expect(look.snapshot.models == [ModelFacts(name: "qwen3:14b", context: nil, tools: true)])
        let known = await ServerProbe.look(client: try client(for: server), rule: .known(.ollama),
                                           ollamaContext: ["qwen3:14b": 12_000])
        #expect(known.snapshot.models.first?.context == 12_000)
    }

    // MARK: Looks and the handler

    /// The first look can end before the handler is set: that change is told as soon as the handler arrives, once.
    @Test func aChangeBeforeTheHandlerIsToldWhenItArrives() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let provider = try Self.provider(server)
        #expect(await provider.refresh().isReady)
        let first = CallCount()
        provider.setOnAvailabilityChange(first.handler)
        #expect(first.count == 1)
        let second = CallCount()
        provider.setOnAvailabilityChange(second.handler)
        #expect(second.count == 0, "told once only")
        #expect(first.count == 1)
        // A context-only change is no announcement, so nothing is missed either.
        let quiet = try Self.provider(server, kind: .llamacpp)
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
        let provider = try Self.provider(server)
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
        let provider = try Self.provider(server)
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

    /// A call that finds the server gone restarts the poll: it looks at once and then at the missing pace, not after
    /// the ready pace it was sleeping.
    @Test func aRefusedCallRestartsThePoll() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let port = server.port
        let pace = LocalServerMonitor.Pace(idle: .milliseconds(50), missing: .milliseconds(50), ready: .seconds(600),
                                           notOpenAI: .seconds(600))
        let monitor = LocalServerMonitor(endpoint: LoopbackEndpoint(port: port), rule: .known(.other), pace: pace)
        let provider = LocalModelProvider(monitor: monitor, model: "qwen3:14b")
        #expect(await eventually { provider.status.isReady })
        let generator = try provider.generator()
        server.stop()
        try await Task.sleep(for: .milliseconds(50))
        await #expect(throws: LanguageError.unavailable(.serverNotRunning)) {
            _ = try await generator.generate(GenerationRequest(purpose: .notes, instructions: "i", prompt: "p"),
                                             guard: .standard)
        }
        #expect(await eventually(.seconds(3)) { !provider.status.isReady })
        #expect(provider.status == .serverNotRunning)
        // The server comes back: the restarted poll finds it within the missing pace, long before 600 s.
        let back = try await ScriptedServer(port: port)
        back.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        #expect(await eventually { provider.status.isReady })
        back.stop()
        monitor.stop()
    }

    /// A stream cut off mid-answer (the server stopped, `endedEarly`) makes the monitor look again at once; an
    /// ordinary server error does not.
    @Test func aStreamCutOffMidAnswerMakesTheProviderLookAgain() async throws {
        let server = try await ScriptedServer()
        // The first look finds the model; the look the failure starts finds the server gone.
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])), .html("<html>gone</html>"))
        server.route("/v1/chat/completions", .json(#"{"error":"boom"}"#, status: 500),
                     .sse([SSE.content("Half an ans")], cutOff: true))
        let provider = try Self.provider(server)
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
        #expect(await eventually(.seconds(3)) { !provider.status.isReady })
        #expect(provider.status == .serverNotRunning)
        #expect(calls.count == 2)
    }

    /// The log names a state and a failure, never an address or a model.
    @Test func theLogNamesCarryNoAddressOrModel() {
        let states: [ServerSnapshot.State] = [.notRunning, .running, .unverified, .strayed, .notOpenAI]
        #expect(Set(states.map(LocalServerMonitor.logName)).count == states.count)
        let failures: [LoopbackHTTPClient.Failure?] = [nil, .notRunning, .timedOut, .cancelled,
                                                       .invalidResponse(status: 404), .blockedBySystem, .strayed,
                                                       .other(code: 7)]
        for failure in failures {
            let name = LocalServerMonitor.logName(failure)
            #expect(!name.contains("127.0.0.1") && !name.contains("qwen"), "\(name)")
        }
    }
}
