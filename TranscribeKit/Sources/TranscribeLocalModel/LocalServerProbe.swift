import Foundation

/// What a model server on this Mac can do right now (`model-providers.md` "The model list": the live status of a
/// row).
public enum LocalServerStatus: Sendable, Equatable {
    /// No address or model name, or an address that is not on this Mac.
    case notSetUp
    /// Nothing answers at the address, or what answers is not a model server.
    case serverNotRunning
    /// The server is running and does not list the model.
    case modelNotDownloaded
    /// The server lists the model, but it does not run on this Mac: Ollama passes its "cloud" models on to
    /// ollama.com. Transcribe never uses one as a model on this Mac.
    case notOnThisMac
    /// The server lists the model. `serverContext` is how many tokens it holds for a request, as far as it says.
    case ready(model: String, serverContext: Int)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

/// Looks at a server: is it there, does it have the model, and how large is the context it gives a request. All
/// of it by plain GETs to the loopback address; no prompt is sent and no model is loaded by looking.
enum LocalServerProbe {
    /// What a look found, with the reason nothing answered (a number for the log, never text).
    struct Finding: Sendable, Equatable {
        var status: LocalServerStatus
        var failure: LoopbackHTTPClient.Failure?
        /// The server is Ollama (it answered Ollama's own status page).
        var isOllama = false
    }

    /// - Parameter ollamaContext: the context Ollama was seen to hold straight after one of Transcribe's own
    ///   answers (`LocalServerProvider.confirmContext`); nil until then.
    static func run(client: LoopbackHTTPClient, model: String, ollamaContext: Int? = nil) async -> Finding {
        guard !client.strayed else { return Finding(status: .serverNotRunning, failure: .strayed) }
        let names: [String]
        do {
            let answer = try await client.get("/v1/models")
            guard answer.status == 200, let listed = OpenAIWire.modelNames(in: answer.body) else {
                return Finding(status: .serverNotRunning, failure: .invalidResponse(status: answer.status))
            }
            names = listed
        } catch {
            return Finding(status: .serverNotRunning, failure: error)
        }
        guard let listed = match(model, in: names) else { return Finding(status: .modelNotDownloaded) }
        guard !isCloudName(listed) else { return Finding(status: .notOnThisMac) }
        let facts = await serverFacts(client: client, model: listed)
        // Ollama did not say where the model runs: not ready this time, rather than risk a model it passes on.
        guard !facts.unverified else {
            return Finding(status: .serverNotRunning, failure: .timedOut, isOllama: facts.isOllama)
        }
        guard !facts.runsElsewhere else { return Finding(status: .notOnThisMac, isOllama: facts.isOllama) }
        let context = (facts.isOllama ? ollamaContext : facts.context) ?? LocalModelProfile.cautiousContext
        return Finding(status: .ready(model: listed, serverContext: context), isOllama: facts.isOllama)
    }

    /// Ollama's names for models it runs on ollama.com (`qwen3-coder:480b-cloud`, `gpt-oss:cloud`).
    static func isCloudName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered.hasSuffix(":cloud") || lowered.hasSuffix("-cloud")
    }

    /// The server's own name for the model the user typed: the same name, or with Ollama's default tag (`qwen3` is
    /// `qwen3:latest`), compared without case.
    static func match(_ typed: String, in names: [String]) -> String? {
        let wanted = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return nil }
        if let exact = names.first(where: { $0.lowercased() == wanted }) { return exact }
        if !wanted.contains(":") { return names.first { $0.lowercased() == wanted + ":latest" } }
        return nil
    }

    /// What a server says about a model beyond listing it.
    struct Facts: Sendable, Equatable {
        /// How many tokens the server holds for one request to this model; nil when it does not say (the caller
        /// then assumes `LocalModelProfile.cautiousContext`).
        var context: Int?
        /// The server passes this model's requests to another machine.
        var runsElsewhere = false
        var isOllama = false
        /// Ollama's model list could not be read, so where the model runs is not known.
        var unverified = false
    }

    /// The OpenAI-compatible API has no field for the context, so each server's own status page is asked. A page
    /// another server does not have answers 404 at once.
    static func serverFacts(client: LoopbackHTTPClient, model: String) async -> Facts {
        // Ollama. Its list of loaded models gives each one's context, but that is the context of whoever loaded
        // it last: a request through the OpenAI-compatible API cannot choose one, so Ollama reloads the model with
        // its default for it (measured on 0.14.2: loaded at 8,192 by another client, back at 4,096 after one
        // request of ours), and a prompt longer than that loses its start without a word. So the context is not
        // read here: it is the cautious default until the provider has seen what one of its own answers got.
        // Ollama's model list says which models it passes on to ollama.com; one that cannot be read leaves that
        // unknown.
        if let answer = try? await client.get("/api/ps", timeout: 1), answer.status == 200,
           isOllamaList(answer.body) {
            var facts = Facts(isOllama: true)
            if let tags = try? await client.get("/api/tags", timeout: 2), tags.status == 200,
               isOllamaList(tags.body) {
                facts.runsElsewhere = ollamaRunsElsewhere(in: tags.body, model: model)
            } else {
                facts.unverified = true
            }
            return facts
        }
        // llama.cpp: one model per server, its context in the server's properties.
        if let answer = try? await client.get("/props", timeout: 1), answer.status == 200,
           let context = llamaCppContext(in: answer.body) {
            return Facts(context: context)
        }
        // LM Studio: its own model lists say which models are loaded and with what context.
        for path in ["/api/v1/models", "/api/v0/models"] {
            if let answer = try? await client.get(path, timeout: 1), answer.status == 200,
               let context = lmStudioContext(in: answer.body, model: model) {
                return Facts(context: context)
            }
        }
        return Facts()
    }

    static func isOllamaList(_ body: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["models"] != nil
    }

    /// Whether Ollama's model list marks the model as one it runs on another host.
    static func ollamaRunsElsewhere(in body: Data, model: String) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let models = object["models"] as? [[String: Any]] else { return false }
        let entry = models.first { ($0["name"] as? String)?.lowercased() == model.lowercased()
            || ($0["model"] as? String)?.lowercased() == model.lowercased() }
        guard let host = entry?["remote_host"] as? String else { return false }
        return !host.isEmpty
    }

    static func ollamaContext(in body: Data, model: String) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let models = object["models"] as? [[String: Any]] else { return nil }
        let entry = models.first { ($0["name"] as? String)?.lowercased() == model.lowercased()
            || ($0["model"] as? String)?.lowercased() == model.lowercased() }
        return positive(entry?["context_length"])
    }

    static func llamaCppContext(in body: Data) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let settings = object["default_generation_settings"] as? [String: Any] else { return nil }
        return positive(settings["n_ctx"])
    }

    /// LM Studio's list in either of its forms: `models` with `key` and `loaded_instances[].config.context_length`
    /// (`/api/v1/models`), or `data` with `id` and `loaded_context_length` (`/api/v0/models`). Only a loaded model's
    /// context is what a request gets; the model's maximum is not.
    static func lmStudioContext(in body: Data, model: String) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        let models = (object["models"] as? [[String: Any]]) ?? (object["data"] as? [[String: Any]]) ?? []
        let wanted = model.lowercased()
        guard let entry = models.first(where: { ($0["key"] as? String)?.lowercased() == wanted
            || ($0["id"] as? String)?.lowercased() == wanted }) else { return nil }
        if let instances = entry["loaded_instances"] as? [[String: Any]] {
            let contexts = instances.compactMap { positive(($0["config"] as? [String: Any])?["context_length"]) }
            // Several loaded copies: the smallest is the safe one to assume.
            if let smallest = contexts.min() { return smallest }
        }
        return positive(entry["loaded_context_length"])
    }

    private static func positive(_ value: Any?) -> Int? {
        guard let number = value as? Int, number > 0 else { return nil }
        return number
    }
}
