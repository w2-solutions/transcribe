import Foundation
import Testing
import TranscribeCore
@testable import TranscribeLocalModel

/// Which models a look at each kind of server adds (D21), and how the kind of a server is told (D22). Every server is
/// a scripted one on a port the system chose, never the real 11434, 1234 or 8080.
@Suite("Local server probe: the model list")
struct LocalServerProbeListTests {
    static func look(_ server: ScriptedServer, _ rule: KindRule,
                     shown: [String: OllamaShow] = [:]) async throws -> ServerProbe.Look {
        await ServerProbe.look(client: try client(for: server), rule: rule, shown: shown)
    }

    /// Ollama with these models, each one able to write text unless named in `embeddings`.
    static func ollama(_ server: ScriptedServer, _ names: [String], tags: String? = nil) {
        server.route("/v1/models", .json(SSE.models(names)))
        let entries = names.map { #"{"name":"\#($0)","model":"\#($0)","digest":"d-\#($0)"}"# }
        server.route("/api/tags", .json(tags ?? #"{"models":[\#(entries.joined(separator: ","))]}"#))
        server.route("/api/show", .json(#"{"capabilities":["completion","tools"]}"#))
    }

    @Test func everyOllamaModelIsListed() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, ["qwen3:14b", "gemma3:12b", "llama3.2:latest"])
        let look = try await Self.look(server, .known(.ollama))
        #expect(look.snapshot.state == .running && look.snapshot.kind == .ollama)
        #expect(look.snapshot.models.map(\.name) == ["qwen3:14b", "gemma3:12b", "llama3.2:latest"], "in the server's order")
        #expect(look.snapshot.models.allSatisfy { $0.tools == true && $0.context == nil && $0.loaded == nil })
        #expect(look.snapshot.offered.isEmpty)
        // `/api/show` is a POST per model that reads the model's details; no prompt is sent.
        #expect(server.requests(to: "/api/show").count == 3)
        #expect(server.requests(to: "/api/show").allSatisfy { $0.json?["model"] != nil })
        #expect(server.requests(to: "/v1/chat/completions").isEmpty)
        // What `/api/show` said is kept: the next look asks again only for a model pulled again (a new digest).
        let again = try await Self.look(server, .known(.ollama), shown: look.shown)
        #expect(again.snapshot.models.count == 3)
        #expect(server.requests(to: "/api/show").count == 3)
        server.route("/api/tags", .json(#"{"models":[{"name":"qwen3:14b","digest":"new"},{"name":"gemma3:12b","digest":"d-gemma3:12b"},{"name":"llama3.2:latest","digest":"d-llama3.2:latest"}]}"#))
        _ = try await Self.look(server, .known(.ollama), shown: look.shown)
        #expect(server.requests(to: "/api/show").count == 4)
        // A model whose `/api/show` does not answer is left out of a look, unless an earlier answer is known.
        server.route("/api/show", .json(#"{"error":"boom"}"#, status: 500))
        let fresh = try await Self.look(server, .known(.ollama))
        #expect(fresh.snapshot.state == .running && fresh.snapshot.models.isEmpty)
        let kept = try await Self.look(server, .known(.ollama), shown: look.shown)
        #expect(kept.snapshot.models.count == 3)
        // An Ollama from before capabilities were listed: every model writes text, tools unknown.
        server.route("/api/show", .json(#"{"modelfile":"FROM x"}"#))
        let old = try await Self.look(server, .known(.ollama))
        #expect(old.snapshot.models.count == 3 && old.snapshot.models.allSatisfy { $0.tools == nil })
    }

    @Test func cloudAndRemoteHostModelsAreExcluded() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, ["gpt-oss:120b-cloud", "qwen3-coder:480b-cloud", "remote:latest", "qwen3:14b"],
                    tags: #"{"models":[{"name":"remote:latest","model":"remote:latest","remote_host":"https://ollama.com:443"},{"name":"qwen3:14b","model":"qwen3:14b","remote_host":""}]}"#)
        let look = try await Self.look(server, .known(.ollama))
        #expect(look.snapshot.models.map(\.name) == ["qwen3:14b"])
        #expect(look.snapshot.elsewhere == ["gpt-oss:120b-cloud", "qwen3-coder:480b-cloud", "remote:latest"])
        // Nothing is asked about a model that is never used.
        #expect(server.requests(to: "/api/show").count == 1)
    }

    @Test func anUnreadableTagsListAddsNothing() async throws {
        for tags in [ScriptedServer.Reply.json(#"{"error":"boom"}"#, status: 500), .html("<html></html>"),
                     .json(#"{"data":[]}"#)] {
            let server = try await ScriptedServer()
            Self.ollama(server, ["qwen3:14b"])
            server.route("/api/tags", tags)
            let look = try await Self.look(server, .known(.ollama))
            #expect(look.snapshot.state == .unverified)
            #expect(look.snapshot.models.isEmpty && look.snapshot.offered.isEmpty)
            #expect(server.requests(to: "/api/show").isEmpty)
        }
        // Ollama with no model at all answers `models: null`: running, with nothing to add.
        let empty = try await ScriptedServer()
        empty.route("/v1/models", .json(#"{"object":"list","data":null}"#))
        empty.route("/api/tags", .json(#"{"models":null}"#))
        let look = try await Self.look(empty, .known(.ollama))
        #expect(look.snapshot.state == .running && look.snapshot.models.isEmpty)
    }

    @Test func embeddingModelsAreExcluded() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, ["nomic-embed-text:latest", "qwen3:14b"])
        server.route("/api/show", .json(#"{"capabilities":["embedding"]}"#), .json(#"{"capabilities":["completion"]}"#))
        let look = try await Self.look(server, .known(.ollama))
        #expect(look.snapshot.models.map(\.name) == ["qwen3:14b"])
        #expect(look.snapshot.models.first?.tools == false)
        #expect(look.snapshot.cannotChat == ["nomic-embed-text:latest"])
        #expect(look.shown["nomic-embed-text:latest"]?.completes == false)

        // LM Studio's embedding models too.
        let lm = try await ScriptedServer()
        lm.route("/v1/models", .json(SSE.models(["text-embedding-nomic-embed-text-v1.5", "qwen/qwen3-8b", "google/gemma-3-12b"])))
        lm.route("/api/v0/models", .json(#"{"data":[{"id":"text-embedding-nomic-embed-text-v1.5","type":"embeddings","state":"loaded"},{"id":"qwen/qwen3-8b","type":"llm","state":"loaded","loaded_context_length":8192,"capabilities":["tool_use"]},{"id":"google/gemma-3-12b","type":"vlm","state":"loaded"}]}"#))
        let lmLook = try await Self.look(lm, .known(.lmstudio))
        #expect(lmLook.snapshot.models.map(\.name) == ["qwen/qwen3-8b", "google/gemma-3-12b"])
        #expect(lmLook.snapshot.models.first == ModelFacts(name: "qwen/qwen3-8b", context: 8_192, tools: true, loaded: true))
        #expect(lmLook.snapshot.cannotChat == ["text-embedding-nomic-embed-text-v1.5"])
    }

    @Test func lmStudioNotLoadedReadsNotLoaded() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen/qwen3-8b", "qwen/qwen3-14b", "undescribed"])))
        server.route("/api/v0/models", .json(#"{"data":[{"id":"qwen/qwen3-8b","type":"llm","state":"not-loaded","max_context_length":40960},{"id":"qwen/qwen3-14b","type":"llm","state":"loaded","loaded_context_length":12000}]}"#))
        let look = try await Self.look(server, .known(.lmstudio))
        #expect(look.snapshot.models == [ModelFacts(name: "qwen/qwen3-8b", context: nil, tools: nil, loaded: false),
                                         ModelFacts(name: "qwen/qwen3-14b", context: 12_000, tools: nil, loaded: true)],
                "a model neither page describes is left out")
        #expect(LocalModelStatus(look.snapshot, model: "qwen/qwen3-8b") == .notLoaded)
        // The newer page: no loaded instance is not loaded.
        server.clearRoute("/api/v0/models")
        server.route("/api/v1/models", .json(#"{"models":[{"key":"qwen/qwen3-8b","type":"llm","loaded_instances":[]},{"key":"qwen/qwen3-14b","type":"llm","loaded_instances":[{"config":{"context_length":9000}}],"capabilities":{"trained_for_tool_use":true}}]}"#))
        let newer = try await Self.look(server, .known(.lmstudio))
        #expect(newer.snapshot.models == [ModelFacts(name: "qwen/qwen3-8b", context: nil, tools: nil, loaded: false),
                                          ModelFacts(name: "qwen/qwen3-14b", context: 9_000, tools: true, loaded: true)])
        // Neither page: which models can chat is unknown, and the look adds nothing.
        server.clearRoute("/api/v1/models")
        let unknown = try await Self.look(server, .known(.lmstudio))
        #expect(unknown.snapshot.state == .unverified && unknown.snapshot.models.isEmpty)
    }

    @Test func port8080IsToldApartByProps() async throws {
        let llama = try await ScriptedServer()
        llama.route("/v1/models", .json(SSE.models(["model.gguf"])))
        llama.route("/props", .json(#"{"default_generation_settings":{"n_ctx":8192},"chat_template_caps":{"supports_tools":true},"total_slots":1}"#))
        let look = try await Self.look(llama, .llamaCppOrMLX)
        #expect(look.snapshot.kind == .llamacpp)
        #expect(look.snapshot.models == [ModelFacts(name: "model.gguf", context: 8_192, tools: true)])

        let mlx = try await ScriptedServer()
        mlx.route("/v1/models", .json(SSE.models(["mlx-community/Qwen3-8B-4bit"])))
        let other = try await Self.look(mlx, .llamaCppOrMLX)
        #expect(other.snapshot.kind == .mlx, "`/props` answered 404")

        // A `/props` that gets no answer tells nothing: the kind stays unknown and nothing is added.
        let slow = try await ScriptedServer()
        slow.route("/v1/models", .json(SSE.models(["model.gguf"])))
        slow.route("/props", .sse([], hold: true))
        let unknown = try await Self.look(slow, .llamaCppOrMLX)
        #expect(unknown.snapshot.kind == nil && unknown.snapshot.state == .unverified)
        #expect(unknown.snapshot.models.isEmpty && unknown.snapshot.offered.isEmpty)
        slow.stop()
    }

    @Test func mlxModelsAreOfferedNotAdded() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["mlx-community/Qwen3-8B-4bit", "mlx-community/gemma-3-12b-it-4bit"])))
        let look = try await Self.look(server, .known(.mlx))
        #expect(look.snapshot.state == .running && look.snapshot.kind == .mlx)
        #expect(look.snapshot.models.isEmpty)
        #expect(look.snapshot.offered == ["mlx-community/Qwen3-8B-4bit", "mlx-community/gemma-3-12b-it-4bit"])
        // Only the model list is asked, and Ollama's tag list (whether any of them runs elsewhere): nothing is loaded.
        #expect(Set(server.requests.map(\.path)) == ["/v1/models", "/api/tags"])
    }

    /// The kind of an address is remembered for good (D22), so an Ollama started later where another server was first
    /// seen is read as that kind. Its cloud models are refused all the same, also a copy under a plain name, which
    /// only `/api/tags`' `remote_host` tells; when that list gets no answer, the look adds nothing.
    @Test func cloudModelsAreRefusedWhateverTheRememberedKind() async throws {
        for kind in [ServerKind.other, .llamacpp, .mlx] {
            let server = try await ScriptedServer()
            server.route("/v1/models", .json(SSE.models(["big:latest", "mine:latest", "gpt-oss:20b-cloud"])))
            server.route("/api/tags", .json(#"{"models":[{"name":"big:latest","model":"big:latest","remote_host":"https://ollama.com:443"},{"name":"mine:latest","model":"mine:latest"}]}"#))
            let look = try await Self.look(server, .known(kind))
            #expect(look.snapshot.state == .running, "\(kind)")
            #expect((look.snapshot.models.map(\.name) + look.snapshot.offered) == ["mine:latest"], "\(kind)")
            #expect(look.snapshot.elsewhere == ["big:latest", "gpt-oss:20b-cloud"], "\(kind)")
            #expect(LocalModelStatus(look.snapshot, model: "big:latest") == .notOnThisMac, "\(kind)")
            // A server error, or no answer, on that list: where the models run is unknown, and nothing is added.
            server.route("/api/tags", .json(#"{"error":"boom"}"#, status: 500))
            let unknown = try await Self.look(server, .known(kind))
            #expect(unknown.snapshot.state == .unverified && unknown.snapshot.models.isEmpty
                    && unknown.snapshot.offered.isEmpty, "\(kind)")
            server.route("/api/tags", .sse([], hold: true))
            let silent = try await Self.look(server, .known(kind))
            #expect(silent.snapshot.state == .unverified && silent.snapshot.models.isEmpty, "\(kind)")
            server.stop()
        }
    }

    /// A server error is a model server that is busy (llama.cpp answers 503 to every page but its model list while its
    /// model loads) or briefly failing. It tells no kind, so nothing wrong is remembered for good (D22), and it is
    /// looked at again in 10 s, not at the 5-minute pace of something that is not a model server (D20).
    @Test func aServerErrorTellsNoKindAndIsLookedAtAgainSoon() async throws {
        let loading = try await ScriptedServer()
        loading.route("/v1/models", .json(SSE.models(["big.gguf"])))
        loading.route("/props", .json(#"{"error":{"code":503,"message":"Loading model"}}"#, status: 503))
        let look = try await Self.look(loading, .llamaCppOrMLX)
        #expect(look.snapshot.kind == nil && look.snapshot.state == .unverified)
        #expect(look.snapshot.models.isEmpty && look.snapshot.offered.isEmpty)
        let monitor = LocalServerMonitor(endpoint: try #require(LoopbackEndpoint(loading.address)), rule: .llamaCppOrMLX,
                                         polls: false)
        await monitor.look()
        #expect(monitor.kind == nil, "not remembered as mlx_lm.server")
        loading.route("/props", .json(#"{"default_generation_settings":{"n_ctx":8192}}"#))
        await monitor.look()
        #expect(monitor.kind == .llamacpp && monitor.snapshot.models.map(\.name) == ["big.gguf"])
        // A typed address: a server error on any page that tells the kind tells nothing.
        for path in ["/api/ps", "/props", "/api/v0/models", "/health"] {
            let typed = try await ScriptedServer()
            typed.route("/v1/models", .json(SSE.models(["m"])))
            typed.route(path, .json(#"{"error":"loading"}"#, status: 503))
            let typedLook = try await Self.look(typed, .typed)
            #expect(typedLook.snapshot.kind == nil && typedLook.snapshot.state == .unverified, "\(path)")
        }
        // On 8080, a page that is not there (404 or 405) still means `mlx_lm.server`.
        let mlx = try await ScriptedServer()
        mlx.route("/v1/models", .json(SSE.models(["mlx-community/Qwen3-8B-4bit"])))
        mlx.route("/props", .json(#"{"error":"no"}"#, status: 405))
        #expect(try await Self.look(mlx, .llamaCppOrMLX).snapshot.kind == .mlx)

        // A server error on the model list itself: looked at again at the missing pace, never the 5-minute one.
        let busy = try await ScriptedServer()
        busy.route("/v1/models", .json(#"{"error":{"message":"Loading model"}}"#, status: 503))
        let busyLook = try await Self.look(busy, .known(.llamacpp))
        #expect(busyLook.snapshot.state == .unverified && busyLook.snapshot.kind == .llamacpp)
        #expect(LocalServerMonitor.interval(after: busyLook.snapshot, answered: true, pace: .usual) == .seconds(10))
        let unknownBusy = try await Self.look(busy, .llamaCppOrMLX)
        #expect(unknownBusy.snapshot.state == .unverified && unknownBusy.snapshot.kind == nil)
    }

    /// `mlx_lm.server` at a typed address is told by its `/health`, so its models are offered, never added by
    /// themselves (D21: it lists every model in its cache).
    @Test func aTypedMLXServerIsOfferedNotAdded() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["mlx-community/Qwen3-8B-4bit", "mlx-community/whisper-large-v3"])))
        server.route("/health", .json(#"{"status": "ok"}"#))
        let look = try await Self.look(server, .typed)
        #expect(look.snapshot.kind == .mlx && look.snapshot.state == .running)
        #expect(look.snapshot.models.isEmpty)
        #expect(look.snapshot.offered == ["mlx-community/Qwen3-8B-4bit", "mlx-community/whisper-large-v3"])
        // Busy: it says so on the same page, and is still told apart.
        server.route("/health", .json(#"{"status": "unavailable"}"#, status: 503))
        #expect(try await Self.look(server, .typed).snapshot.kind == .mlx)
        // A health page of another shape is not `mlx_lm.server`.
        server.route("/health", .json(#"{"status":"ok","uptime":3}"#))
        #expect(try await Self.look(server, .typed).snapshot.kind == .other)
    }

    /// llama.cpp's context is what `/props` says a request gets, never what its model list says.
    @Test func llamaCppIgnoresAListedContext() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(#"{"data":[{"id":"model.gguf","context_length":1048576}]}"#))
        server.route("/props", .json(#"{"default_generation_settings":{"n_ctx":8192}}"#))
        #expect(try await Self.look(server, .known(.llamacpp)).snapshot.models.map(\.context) == [8_192])
    }

    /// Something that answers but is not an OpenAI-compatible server (a web app on 8080) is looked at every 5 min at a
    /// usual port; a typed address keeps the 10 s pace. Before anything has answered at a usual port, 30 s.
    @Test func aPortThatIsNotAModelServerIsPacedAtFiveMinutes() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .html("<html><body>My web app</body></html>"))
        let look = try await Self.look(server, .llamaCppOrMLX)
        #expect(look.snapshot.state == .notOpenAI && look.snapshot.kind == nil)
        #expect(Set(server.requests.map(\.path)) == ["/v1/models"], "nothing else is asked")
        let usual = LocalServerMonitor.Pace.usual
        #expect(LocalServerMonitor.interval(after: look.snapshot, answered: false, pace: usual) == .seconds(300))
        #expect(LocalServerMonitor.interval(after: look.snapshot, answered: false, pace: .typed) == .seconds(10))
        let nothing = ServerSnapshot(kind: nil, state: .notRunning)
        #expect(LocalServerMonitor.interval(after: nothing, answered: false, pace: usual) == .seconds(30))
        #expect(LocalServerMonitor.interval(after: nothing, answered: true, pace: usual) == .seconds(10))
        let ready = ServerSnapshot(kind: .ollama, state: .running, models: [ModelFacts(name: "m")])
        #expect(LocalServerMonitor.interval(after: ready, answered: true, pace: usual) == .seconds(60))
        let empty = ServerSnapshot(kind: .ollama, state: .running)
        #expect(LocalServerMonitor.interval(after: empty, answered: true, pace: usual) == .seconds(10))
        let unverified = ServerSnapshot(kind: .ollama, state: .unverified)
        #expect(LocalServerMonitor.interval(after: unverified, answered: true, pace: usual) == .seconds(10))

        // A monitor that met it looks once and then waits: no second request within the scaled-down 5 min.
        let pace = LocalServerMonitor.Pace(idle: .milliseconds(20), missing: .milliseconds(20),
                                           ready: .milliseconds(20), notOpenAI: .seconds(60))
        let monitor = LocalServerMonitor(endpoint: try #require(LoopbackEndpoint(server.address)), rule: .llamaCppOrMLX,
                                         pace: pace)
        #expect(await server.wait { $0.requests(to: "/v1/models").count == 2 })
        try await Task.sleep(for: .milliseconds(300))
        #expect(server.requests(to: "/v1/models").count == 2)
        monitor.stop()
    }

    /// A typed address's kind is told by each server's own page, otherwise it is `other`, whose models are all added.
    @Test func aTypedAddressIsToldByItsServersPages() async throws {
        let ollama = try await ScriptedServer()
        Self.ollama(ollama, ["qwen3:14b"])
        ollama.route("/api/ps", .json(#"{"models":[]}"#))
        #expect(try await Self.look(ollama, .typed).snapshot.kind == .ollama)

        let llama = try await ScriptedServer()
        llama.route("/v1/models", .json(SSE.models(["model.gguf"])))
        llama.route("/props", .json(#"{"default_generation_settings":{"n_ctx":4096}}"#))
        #expect(try await Self.look(llama, .typed).snapshot.kind == .llamacpp)

        let lm = try await ScriptedServer()
        lm.route("/v1/models", .json(SSE.models(["qwen/qwen3-8b"])))
        lm.route("/api/v0/models", .json(#"{"data":[{"id":"qwen/qwen3-8b","type":"llm","state":"loaded"}]}"#))
        let lmLook = try await Self.look(lm, .typed)
        #expect(lmLook.snapshot.kind == .lmstudio && lmLook.snapshot.models.map(\.name) == ["qwen/qwen3-8b"])

        let other = try await ScriptedServer()
        other.route("/v1/models", .json(SSE.models(["my-model", "big:cloud"])))
        let otherLook = try await Self.look(other, .typed)
        #expect(otherLook.snapshot.kind == .other)
        #expect(otherLook.snapshot.models.map(\.name) == ["my-model"])
        #expect(otherLook.snapshot.elsewhere == ["big:cloud"])
    }
}
