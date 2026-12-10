import Foundation
import Testing
import TranscribeCore
@testable import TranscribeLocalModel

/// One monitor per address: one loopback client shared by every model on it, a look again at once after a failed
/// call, Ollama's context kept per model, and `lookNow`. Scripted servers on ports the system chose only.
@Suite("Local server monitor")
struct LocalServerMonitorTests {
    static func monitor(_ server: ScriptedServer, _ kind: ServerKind,
                        pace: LocalServerMonitor.Pace = .usual, polls: Bool = false) throws -> LocalServerMonitor {
        LocalServerMonitor(endpoint: try #require(LoopbackEndpoint(server.address)), rule: .known(kind), pace: pace,
                           polls: polls)
    }

    static func ollama(_ server: ScriptedServer, contexts: [String: Int] = [:]) {
        server.route("/v1/models", .json(SSE.models(["qwen3:14b", "gemma3:12b"])))
        server.route("/api/tags", .json(#"{"models":[{"name":"qwen3:14b"},{"name":"gemma3:12b"}]}"#))
        server.route("/api/show", .json(#"{"capabilities":["completion"]}"#))
        let loaded = contexts.map { #"{"name":"\#($0.key)","model":"\#($0.key)","context_length":\#($0.value)}"# }
        server.route("/api/ps", .json(#"{"models":[\#(loaded.joined(separator: ","))]}"#))
        server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
    }

    /// Every model's provider on one address sends through the monitor's one client, and the hub never makes a second
    /// monitor for the same address written another way.
    @Test func oneClientPerAddress() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server)
        let monitor = try Self.monitor(server, .ollama)
        await monitor.look()
        let qwen = LocalModelProvider(monitor: monitor, model: "qwen3:14b")
        let gemma = LocalModelProvider(monitor: monitor, model: "gemma3:12b")
        #expect(qwen.client === monitor.client && gemma.client === monitor.client)
        #expect(qwen.status.isReady && gemma.status.isReady)
        // Both answer through it.
        let request = GenerationRequest(purpose: .notes, instructions: "i", prompt: "p")
        _ = try await qwen.generator().generate(request, guard: .standard)
        _ = try await gemma.generator().generate(request, guard: .standard)
        #expect(server.requests(to: "/v1/chat/completions").compactMap { $0.json?["model"] as? String }
                == ["qwen3:14b", "gemma3:12b"])

        try await Self.oneMonitorForOneAddress(port: server.port)
    }

    @MainActor
    static func oneMonitorForOneAddress(port: Int) async throws {
        let hub = LocalModelHub(usualPorts: [.init(port: port, kind: .ollama)], polls: false)
        try hub.addAddress("http://localhost:\(port)")
        try hub.addAddress("127.0.0.1:\(port)/v1")
        #expect(hub.monitorCount == 1)
        #expect(hub.memory.addresses.isEmpty, "already watched: nothing to remember")
        await hub.lookAll()
        let a = try #require(hub.provider(for: .local(.ollama, "qwen3:14b")) as? LocalModelProvider)
        let b = try #require(hub.provider(for: .local(.ollama, "gemma3:12b")) as? LocalModelProvider)
        #expect(a.client === b.client)
        #expect(hub.provider(for: .local(.ollama, "qwen3:14b")) === a, "one provider per model, kept")
    }

    /// A call that fails because the server went away makes the monitor look again at once, while it was set to wait
    /// 10 min; then it keeps the missing pace.
    @Test func aFailureLooksAgain() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])), .html("<html>gone</html>"),
                     .json(SSE.models(["qwen3:14b"])))
        server.route("/v1/chat/completions", .sse([SSE.content("Half")], cutOff: true))
        let pace = LocalServerMonitor.Pace(idle: .seconds(600), missing: .milliseconds(30), ready: .seconds(600),
                                           notOpenAI: .milliseconds(30))
        let monitor = try Self.monitor(server, .other, pace: pace, polls: true)
        let provider = LocalModelProvider(monitor: monitor, model: "qwen3:14b")
        #expect(await eventually { provider.status.isReady })
        await #expect(throws: LanguageError.other(code: LocalErrors.Code.endedEarly)) {
            _ = try await provider.generator().generate(GenerationRequest(purpose: .notes, instructions: "i", prompt: "p"),
                                                        guard: .standard)
        }
        // The look the failure started found the server gone, and the next one found it back.
        #expect(await server.wait { $0.requests(to: "/v1/models").count >= 3 })
        #expect(await eventually { provider.status.isReady })
        monitor.stop()
    }

    /// Ollama's context is learnt per model: an answer of one model changes that model's context only.
    @Test func theContextIsKeptPerModel() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, contexts: ["qwen3:14b": 16_384, "gemma3:12b": 8_192])
        let monitor = try Self.monitor(server, .ollama)
        await monitor.look()
        let qwen = LocalModelProvider(monitor: monitor, model: "qwen3:14b")
        let gemma = LocalModelProvider(monitor: monitor, model: "gemma3:12b")
        #expect(qwen.status == .ready(model: "qwen3:14b", serverContext: 4_096))
        _ = try await qwen.generator().generate(GenerationRequest(purpose: .notes, instructions: "i", prompt: "p"),
                                                guard: .standard)
        #expect(qwen.status == .ready(model: "qwen3:14b", serverContext: 16_384))
        #expect(gemma.status == .ready(model: "gemma3:12b", serverContext: 4_096), "untouched")
        #expect(monitor.ollamaContext(of: "qwen3:14b") == 16_384 && monitor.ollamaContext(of: "gemma3:12b") == nil)
        // A later look keeps it.
        await monitor.look()
        #expect(monitor.snapshot.facts(of: "qwen3:14b")?.context == 16_384)
        #expect(monitor.snapshot.facts(of: "gemma3:12b")?.context == nil)
        // Only Ollama is asked.
        let llama = try await ScriptedServer()
        llama.route("/v1/models", .json(SSE.models(["m"])))
        let other = try Self.monitor(llama, .llamacpp)
        #expect(await other.confirmContext(model: "m") == nil)
        #expect(llama.requests(to: "/api/ps").isEmpty)
    }

    /// `lookNow` looks at once, whether the monitor polls (the poll restarts) or not.
    @Test func lookNowLooksAtOnce() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let waiting = LocalServerMonitor.Pace(idle: .seconds(600), missing: .seconds(600), ready: .seconds(600),
                                              notOpenAI: .seconds(600))
        let polling = try Self.monitor(server, .other, pace: waiting, polls: true)
        #expect(await server.wait { $0.requests(to: "/v1/models").count == 1 })
        polling.lookNow()
        #expect(await server.wait { $0.requests(to: "/v1/models").count == 2 })
        polling.stop()
        polling.lookNow()
        #expect(await server.wait { $0.requests(to: "/v1/models").count == 3 }, "a stopped monitor still looks when asked")
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.requests(to: "/v1/models").count == 3, "and then waits")

        let quiet = try Self.monitor(server, .other)
        let calls = CallCount()
        quiet.addObserver(UUID(), calls.handler)
        #expect(!quiet.hasLooked)
        quiet.lookNow()
        #expect(await eventually { quiet.hasLooked })
        #expect(quiet.snapshot.models.map(\.name) == ["qwen3:14b"])
        #expect(calls.count == 1)
    }

    /// The kind of 8080 or a typed address is learnt from the first look that tells it, and never changes after that.
    @Test func theKindIsLearntOnce() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["model.gguf"])))
        server.route("/props", .json(#"{"default_generation_settings":{"n_ctx":8192}}"#))
        let monitor = LocalServerMonitor(endpoint: try #require(LoopbackEndpoint(server.address)), rule: .llamaCppOrMLX,
                                         polls: false)
        #expect(monitor.kind == nil)
        await monitor.look()
        #expect(monitor.kind == .llamacpp && monitor.rule == .known(.llamacpp))
        server.route("/props", .json(#"{"error":"gone"}"#, status: 404))
        await monitor.look()
        #expect(monitor.kind == .llamacpp && monitor.snapshot.kind == .llamacpp)
        #expect(monitor.snapshot.models.map(\.name) == ["model.gguf"])
        #expect(monitor.snapshot.offered.isEmpty)
    }
}
