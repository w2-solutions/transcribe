import Foundation
import Testing
import TranscribeCore
@testable import TranscribeLocalModel

/// The real `LocalModelSource`: rows from the usual addresses and the typed ones, keyed by the remembered kind, so one
/// failed look never makes a second row; typed addresses; and an address that is not on this Mac, refused. Every
/// "usual" port here is a scripted server's (injected), never the real 11434, 1234 or 8080. The hubs do not poll:
/// each look is `lookAll()`.
@Suite("Local model hub") @MainActor
struct LocalModelHubTests {
    static func ollama(_ server: ScriptedServer, _ names: [String]) {
        server.route("/v1/models", .json(SSE.models(names)))
        server.route("/api/tags", .json(#"{"models":[\#(names.map { #"{"name":"\#($0)"}"# }.joined(separator: ","))]}"#))
        server.route("/api/show", .json(#"{"capabilities":["completion"]}"#))
    }

    /// Waits on the main actor until `condition` holds, for at most 5 s.
    static func until(_ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// Collects what the hub asks the app to save.
    final class Saved {
        var memories: [LocalModelHub.Memory] = []
    }

    static func hub(_ usual: [LocalModelHub.UsualPort], memory: LocalModelHub.Memory = .init(),
                    known: [ModelKey] = [], saved: Saved = Saved()) -> LocalModelHub {
        LocalModelHub(memory: memory, known: known, usualPorts: usual, polls: false) { saved.memories.append($0) }
    }

    /// 8080's kind is told once (llama.cpp by `/props`) and remembered: a later look whose `/props` fails, a server
    /// that answers nothing, or a relaunch with the remembered kind, never makes an `mlx` row beside the llama.cpp one.
    @Test func theRememberedKindGivesNoSecondRow() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["model.gguf"])))
        server.route("/props", .json(#"{"default_generation_settings":{"n_ctx":8192}}"#))
        let saved = Saved()
        let hub = Self.hub([.init(port: server.port, kind: nil)], saved: saved)
        await hub.lookAll()
        let key = ModelKey.local(.llamacpp, "model.gguf")
        #expect(hub.rows == [LocalRow(key: key, status: .ready, displayName: "model.gguf", contextSize: 8_192)])
        let id = "http://127.0.0.1:\(server.port)"
        #expect(saved.memories.last?.kinds == [id: "llamacpp"])
        #expect(hub.serverKind(of: key) == .llamacpp)

        // `/props` gone (a 404 would read as `mlx_lm.server` to a first look): still the llama.cpp row, nothing offered.
        server.route("/props", .json(#"{"error":"gone"}"#, status: 404))
        await hub.lookAll()
        #expect(hub.rows.map(\.key) == [key] && hub.offered.isEmpty)
        // The server stops: the row stays, read "Server not running".
        server.stop()
        await hub.lookAll()
        #expect(hub.rows == [LocalRow(key: key, status: .notRunning, displayName: "model.gguf")])

        // A relaunch with what was saved: a server at that port without `/props` is still llama.cpp.
        let back = try await ScriptedServer()
        back.route("/v1/models", .json(SSE.models(["model.gguf"])))
        let id2 = "http://127.0.0.1:\(back.port)"
        let relaunched = Self.hub([.init(port: back.port, kind: nil)], memory: .init(kinds: [id2: "llamacpp"]),
                                  known: [key])
        #expect(relaunched.rows == [LocalRow(key: key, status: .preparing, displayName: "model.gguf")],
                "a known row is preparing (not 'server not running') until its server's first look ends")
        await relaunched.lookAll()
        #expect(relaunched.rows.map(\.key) == [key] && relaunched.rows.first?.status == .ready)
        #expect(relaunched.offered.isEmpty)
        #expect(back.requests(to: "/props").count == 1, "asked for the context only, not for the kind")

        // A relaunch with nothing answering: preparing until the look ends, then "Server not running".
        back.stop()
        let down = Self.hub([.init(port: back.port, kind: nil)], memory: .init(kinds: [id2: "llamacpp"]), known: [key])
        #expect(down.rows.first?.status == .preparing)
        await down.lookAll()
        #expect(down.rows == [LocalRow(key: key, status: .notRunning, displayName: "model.gguf")])
    }

    /// A look that could not tell the models (Ollama's `/api/tags` did not answer in time, or the server answered a
    /// server error) leaves the rows it had `preparing`: they are not ready, but never read as a server that isn't
    /// running, which would pass them over or open their app for nothing (D23).
    @Test func aLookThatCouldNotTellTheModelsKeepsTheRowsPreparing() async throws {
        let server = try await ScriptedServer()
        Self.ollama(server, ["qwen3:14b"])
        let hub = Self.hub([.init(port: server.port, kind: .ollama)])
        await hub.lookAll()
        let key = ModelKey.local(.ollama, "qwen3:14b")
        #expect(hub.rows.first?.status == .ready)
        server.route("/api/tags", .json(#"{"error":"boom"}"#, status: 500))
        await hub.lookAll()
        #expect(hub.rows == [LocalRow(key: key, status: .preparing, displayName: "qwen3:14b")])
        #expect(hub.provider(for: key)?.availability().isAvailable == false, "never used while it can't be told")
        server.route("/v1/models", .json(#"{"error":"loading"}"#, status: 503))
        await hub.lookAll()
        #expect(hub.rows.first?.status == .preparing)
        Self.ollama(server, ["qwen3:14b"])
        await hub.lookAll()
        #expect(hub.rows.first?.status == .ready)
    }

    /// A typed address removed and added again is served by its new monitor: a provider made on the old, stopped one
    /// would answer from that monitor's last look for good.
    @Test func anAddressAddedAgainGetsAFreshProvider() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .html("<html>not yet</html>"))
        let address = "http://localhost:\(server.port)"
        let key = ModelKey.local(.other, "foo")
        let id = "http://127.0.0.1:\(server.port)"
        // Its kind was learnt in an earlier run, so a job can ask for its model before the server lists it.
        let kinded = Self.hub([], memory: .init(addresses: [address], kinds: [id: "other"]))
        await kinded.lookAll()
        let old = try #require(kinded.provider(for: key) as? LocalModelProvider)
        #expect(old.availability() == .unavailable(.serverNotRunning))
        kinded.removeAddress(address)
        server.route("/v1/models", .json(SSE.models(["foo"])))
        try kinded.addAddress(address)
        await kinded.lookAll()
        #expect(kinded.rows.map(\.key) == [key] && kinded.rows.first?.status == .ready)
        let fresh = try #require(kinded.provider(for: key) as? LocalModelProvider)
        #expect(fresh !== old)
        #expect(fresh.availability() == .available)
        #expect(fresh.monitor !== old.monitor)
    }

    /// A typed address is watched from when it is added, saved, its kind learnt and remembered; its models are rows
    /// below those found before.
    @Test func aTypedAddressIsAdded() async throws {
        let usual = try await ScriptedServer()
        Self.ollama(usual, ["qwen3:14b"])
        let typed = try await ScriptedServer()
        typed.route("/v1/models", .json(SSE.models(["my-model"])))
        let saved = Saved()
        let hub = Self.hub([.init(port: usual.port, kind: .ollama)], saved: saved)
        var changes = 0
        hub.setOnChange { changes += 1 }
        await hub.lookAll()
        #expect(hub.rows.map(\.key) == [.local(.ollama, "qwen3:14b")])
        #expect(changes == 1)

        try hub.addAddress("http://localhost:\(typed.port)")
        #expect(hub.monitorCount == 2)
        #expect(saved.memories.last?.addresses == ["http://localhost:\(typed.port)"])
        await hub.lookAll()
        #expect(hub.rows.map(\.key) == [.local(.ollama, "qwen3:14b"), .local(.other, "my-model")])
        #expect(saved.memories.last?.kinds == ["http://127.0.0.1:\(typed.port)": "other"])
        #expect(hub.addressStatus("http://localhost:\(typed.port)") == .available)
        #expect(changes == 2)
        // Adding it again, written another way, adds nothing.
        try hub.addAddress("127.0.0.1:\(typed.port)")
        #expect(hub.monitorCount == 2 && hub.memory.addresses.count == 1)

        // A relaunch with what was saved watches it again.
        let relaunched = Self.hub([.init(port: usual.port, kind: .ollama)], memory: hub.memory)
        await relaunched.lookAll()
        #expect(relaunched.rows.map(\.key) == [.local(.ollama, "qwen3:14b"), .local(.other, "my-model")])

        // Removed: its rows go, its kind is kept.
        hub.removeAddress("http://localhost:\(typed.port)")
        #expect(hub.monitorCount == 1 && hub.memory.addresses.isEmpty)
        #expect(hub.memory.kinds["http://127.0.0.1:\(typed.port)"] == "other")
        #expect(hub.rows.map(\.key) == [.local(.ollama, "qwen3:14b")])
    }

    /// An address that is not this Mac's loopback is refused when typed and when read back from settings, reads
    /// `addressRefused`, and is never sent anything.
    @Test func aRefusedAddressReadsAddressRefused() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        let refused = ["http://192.168.1.5:\(server.port)", "http://example.com:\(server.port)",
                       "https://127.0.0.1:\(server.port)", "http://user@127.0.0.1:\(server.port)",
                       "\(server.address)/api", ""]
        let saved = Saved()
        let hub = Self.hub([], memory: .init(addresses: ["http://192.168.1.5:11434"]), saved: saved)
        #expect(hub.refusedAddresses == ["http://192.168.1.5:11434"])
        #expect(hub.addressStatus("http://192.168.1.5:11434") == .unavailable(.addressRefused))
        for address in refused {
            #expect(throws: LanguageError.unavailable(.addressRefused), "\(address)") { try hub.addAddress(address) }
            #expect(hub.addressStatus(address) == .unavailable(.addressRefused), "\(address)")
        }
        #expect(hub.monitorCount == 0 && saved.memories.isEmpty)
        await hub.lookAll()
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.requests.isEmpty)
        #expect(hub.rows.isEmpty)
        // Removing it from the list forgets it.
        hub.removeAddress("http://192.168.1.5:11434")
        #expect(hub.refusedAddresses.isEmpty && hub.memory.addresses.isEmpty)
    }

    /// Rows come in the order the models were found: a new model lands at the bottom, and a running server that no
    /// longer lists a model drops its row.
    @Test func rowsComeInTheOrderTheyWereFound() async throws {
        let ollama = try await ScriptedServer()
        Self.ollama(ollama, ["qwen3:14b"])
        let lm = try await ScriptedServer()
        lm.route("/v1/models", .json(SSE.models(["qwen/qwen3-8b"])))
        lm.route("/api/v0/models", .json(#"{"data":[{"id":"qwen/qwen3-8b","type":"llm","state":"not-loaded"}]}"#))
        let hub = Self.hub([.init(port: ollama.port, kind: .ollama), .init(port: lm.port, kind: .lmstudio)])
        await hub.lookAll()
        #expect(hub.rows.map(\.key) == [.local(.ollama, "qwen3:14b"), .local(.lmstudio, "qwen/qwen3-8b")])
        #expect(hub.rows[1].status == .notLoaded)
        #expect(hub.provider(for: .local(.lmstudio, "qwen/qwen3-8b"))?.availability() == .unavailable(.notLoaded))
        Self.ollama(ollama, ["gemma3:12b", "qwen3:14b"])
        await hub.lookAll()
        #expect(hub.rows.map(\.key) == [.local(.ollama, "qwen3:14b"), .local(.lmstudio, "qwen/qwen3-8b"),
                                        .local(.ollama, "gemma3:12b")])
        Self.ollama(ollama, ["gemma3:12b"])
        await hub.lookAll()
        #expect(hub.rows.map(\.key) == [.local(.lmstudio, "qwen/qwen3-8b"), .local(.ollama, "gemma3:12b")])
        #expect(hub.provider(for: .local(.ollama, "qwen3:14b"))?.availability() == .unavailable(.modelNotDownloaded))
        // Cloud models are never rows; their provider says why.
        Self.ollama(ollama, ["gemma3:12b", "gpt-oss:120b-cloud"])
        await hub.lookAll()
        #expect(!hub.rows.contains { $0.key == .local(.ollama, "gpt-oss:120b-cloud") })
        #expect(hub.provider(for: .local(.ollama, "gpt-oss:120b-cloud"))?.availability() == .unavailable(.notOnThisMac))
    }

    /// The context an offered model's entry lists goes into its row once the user chose it.
    @Test func anOfferedModelsListedContextReachesItsRow() async throws {
        let mlx = try await ScriptedServer()
        mlx.route("/v1/models", .json(#"{"data":[{"id":"qwen","context_length":1048576}]}"#))
        let hub = Self.hub([.init(port: mlx.port, kind: nil)])
        await hub.lookAll()
        hub.chosenOffered = [.local(.mlx, "qwen")]
        #expect(hub.rows.map(\.contextSize) == [1_048_576])
    }

    /// `mlx_lm.server`'s models are offered until the user chooses one; two addresses with one key: the first ready one
    /// serves it.
    @Test func offeredModelsAndTwoServersOfOneKind() async throws {
        let mlx = try await ScriptedServer()
        mlx.route("/v1/models", .json(SSE.models(["mlx-community/Qwen3-8B-4bit"])))
        let hub = Self.hub([.init(port: mlx.port, kind: nil)])
        await hub.lookAll()
        let key = ModelKey.local(.mlx, "mlx-community/Qwen3-8B-4bit")
        #expect(hub.rows.isEmpty && hub.offered == [key])
        #expect(hub.serverKind(of: key) == .mlx)
        hub.chosenOffered = [key]
        #expect(hub.rows.map(\.key) == [key] && hub.rows.first?.status == .ready && hub.offered.isEmpty)
        #expect(hub.provider(for: key)?.availability() == .available)

        // Two Ollama servers (the usual one and a typed one) list the same model: one row, served by the ready one.
        let first = try await ScriptedServer()
        Self.ollama(first, ["qwen3:14b"])
        first.route("/api/tags", .json(#"{"error":"boom"}"#, status: 500))
        let second = try await ScriptedServer()
        Self.ollama(second, ["qwen3:14b"])
        second.route("/api/ps", .json(#"{"models":[]}"#))
        let both = Self.hub([.init(port: first.port, kind: .ollama)], memory: .init(addresses: [second.address]))
        await both.lookAll()
        #expect(both.rows.map(\.key) == [.local(.ollama, "qwen3:14b")] && both.rows.first?.status == .ready)
        let provider = try #require(both.provider(for: .local(.ollama, "qwen3:14b")) as? LocalModelProvider)
        #expect(provider.monitor.endpoint.port == second.port)
    }

    /// `lookNow` looks at the addresses of that kind, and at those whose kind is not known yet.
    @Test func lookNowLooksAtThatKind() async throws {
        let ollama = try await ScriptedServer()
        Self.ollama(ollama, ["qwen3:14b"])
        let lm = try await ScriptedServer()
        lm.route("/v1/models", .json(SSE.models([])))
        let unknown = try await ScriptedServer()
        let hub = Self.hub([.init(port: ollama.port, kind: .ollama), .init(port: lm.port, kind: .lmstudio),
                            .init(port: unknown.port, kind: nil)])
        hub.lookNow(.ollama)
        #expect(await ollama.wait { $0.requests(to: "/v1/models").count == 1 })
        #expect(await unknown.wait { $0.requests(to: "/v1/models").count == 1 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(lm.requests.isEmpty)
        #expect(await Self.until { hub.rows.map(\.key) == [.local(.ollama, "qwen3:14b")] })
    }
}
