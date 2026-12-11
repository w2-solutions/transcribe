import Foundation
import TranscribeCore

// Looking at a model server on this Mac (`model-providers.md`, blueprint §5, D21, D22): which kind of server answers at
// an address, and which of its models Transcribe may use. All of it by plain requests to the loopback address
// (`LoopbackHTTPClient`): GETs, and Ollama's `/api/show`, which reads a model's details without loading it. No prompt
// is sent and no model is loaded by looking.

/// How a monitor knows the kind of server at its address (D22).
enum KindRule: Sendable, Equatable {
    /// Known: by its port (11434 Ollama, 1234 LM Studio) or remembered for the address once a look found it.
    case known(ServerKind)
    /// Port 8080 before its kind is known: llama.cpp when `/props` answers as llama.cpp does, otherwise `mlx_lm.server`.
    case llamaCppOrMLX
    /// An address the user typed, before its kind is known: told by each server's own status page, otherwise `other`.
    case typed

    var kind: ServerKind? {
        if case .known(let kind) = self { return kind }
        return nil
    }
}

/// What a server says about one of its models beyond listing it.
struct ModelFacts: Sendable, Equatable {
    /// The model as the server names it (`qwen3:14b`, `qwen/qwen3-8b`).
    var name: String
    /// Tokens the server holds for one request to it; nil when it does not say (`LocalModelProfile.cautiousContext`
    /// is assumed then).
    var context: Int?
    /// Whether the model takes tools, when the server says.
    var tools: Bool?
    /// LM Studio says whether the model is loaded; false reads `notLoaded` (D21). Nil: the server does not say.
    var loaded: Bool?
}

/// What one look at an address found.
struct ServerSnapshot: Sendable, Equatable {
    enum State: Sendable, Equatable {
        /// Nothing answers (or nothing was looked at yet).
        case notRunning
        /// A model server answered and its models are below.
        case running
        /// A model server answered, but what its models are could not be read this time (Ollama's `/api/tags`, LM
        /// Studio's model pages, or the request that tells the kind apart): the look adds nothing (D21).
        case unverified
        /// The client once reached a non-loopback address; it sends nothing more.
        case strayed
        /// Something answers that is not an OpenAI-compatible server (a web app on 8080): looked at rarely (D20).
        case notOpenAI
    }

    /// The kind of server, once known.
    var kind: ServerKind?
    var state: State
    /// The models added by themselves (D21), in the server's order.
    var models: [ModelFacts] = []
    /// Models listed but never added by themselves: `mlx_lm.server` lists every model in its cache (D21).
    var offered: [String] = []
    /// The context the model list gave an offered model, by name; none for one that said nothing.
    var offeredContext: [String: Int] = [:]
    /// Listed models that run on another machine (Ollama's cloud models): never used.
    var elsewhere: Set<String> = []
    /// Listed models that cannot chat (embedding models): never added.
    var cannotChat: Set<String> = []
    /// Why nothing (or not everything) was read, for the log: a case and a number, never text.
    var failure: LoopbackHTTPClient.Failure?

    static let notLooked = ServerSnapshot(kind: nil, state: .notRunning)

    /// The facts of a model the look added, matched as the server names it (see `match`).
    func facts(of model: String) -> ModelFacts? {
        guard let name = Self.match(model, in: models.map(\.name)) else { return nil }
        return models.first { $0.name == name }
    }

    /// The server's own name for a model: the same name, then the same without case, then (Ollama) the bare name
    /// with Ollama's default tag (`qwen3` is `qwen3:latest`).
    static func match(_ wanted: String, in names: [String]) -> String? {
        let trimmed = wanted.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if names.contains(trimmed) { return trimmed }
        let lowered = trimmed.lowercased()
        if let same = names.first(where: { $0.lowercased() == lowered }) { return same }
        if !lowered.contains(":") { return names.first { $0.lowercased() == lowered + ":latest" } }
        return nil
    }

    /// Whether a name is one of these (exactly, or as `match` reads it).
    static func contains(_ wanted: String, in names: some Collection<String>) -> Bool {
        match(wanted, in: Array(names)) != nil
    }
}

/// What Ollama's `/api/show` says a model can do, kept per model while the monitor lives (`/api/show` is asked once
/// per model and digest).
struct OllamaShow: Sendable, Equatable {
    /// `/api/tags`' digest of the model when it was asked; a model pulled again under the same name is asked again.
    var digest: String
    /// It writes text (`completion`). An embedding model does not.
    var completes: Bool
    /// It takes tools; nil when Ollama did not list capabilities at all (an older Ollama).
    var tools: Bool?
}

enum ServerProbe {
    /// One look: the snapshot, and what `/api/show` taught on the way (to keep).
    struct Look: Sendable {
        var snapshot: ServerSnapshot
        var shown: [String: OllamaShow] = [:]
    }

    /// Looks at the server at the client's address.
    /// - Parameters:
    ///   - rule: how its kind is known (D22).
    ///   - ollamaContext: the context Ollama was seen to give each model after one of Transcribe's own answers
    ///     (`LocalServerMonitor.confirmContext`); a look never reads Ollama's context (see `ollamaLook`).
    ///   - shown: what `/api/show` already said, per model.
    static func look(client: LoopbackHTTPClient, rule: KindRule, ollamaContext: [String: Int] = [:],
                     shown: [String: OllamaShow] = [:]) async -> Look {
        guard !client.strayed else { return Look(snapshot: ServerSnapshot(kind: rule.kind, state: .strayed, failure: .strayed)) }
        let names: [String]
        let listedContext: [String: Int]
        switch await fetch(client, "/v1/models") {
        case .failed(let failure):
            return Look(snapshot: ServerSnapshot(kind: rule.kind, state: failure == .strayed ? .strayed : .notRunning,
                                                 failure: failure))
        case .answered(let status, let body):
            // A server error is a model server that is busy (llama.cpp answers 503 while its model loads) or briefly
            // failing, not something that is not a model server: it is looked at again soon, and tells no kind.
            if isServerError(status) {
                return Look(snapshot: ServerSnapshot(kind: rule.kind, state: .unverified,
                                                     failure: .invalidResponse(status: status)))
            }
            guard status == 200, let listed = OpenAIWire.modelNames(in: body) else {
                return Look(snapshot: ServerSnapshot(kind: rule.kind, state: .notOpenAI,
                                                     failure: .invalidResponse(status: status)))
            }
            names = listed
            listedContext = OpenAIWire.modelContexts(in: body)
        }
        let kind: ServerKind
        switch rule {
        case .known(let known): kind = known
        case .llamaCppOrMLX:
            guard let told = await llamaCppOrMLX(client) else { return unverified(nil) }
            kind = told
        case .typed:
            guard let told = await typedKind(client) else { return unverified(nil) }
            kind = told
        }
        var look: Look
        switch kind {
        case .ollama: look = await ollamaLook(client, names: names, ollamaContext: ollamaContext, shown: shown)
        case .lmstudio: look = await lmStudioLook(client, names: names)
        case .llamacpp, .mlx, .other:
            // The kind of an address is remembered for good (D22), so an Ollama started later where another server was
            // first seen is read as that kind. Its cloud models are refused all the same: a copy of one under a plain
            // name (`ollama cp`) keeps its `remote_host` in `/api/tags`.
            guard let remote = await ollamaElsewhere(client) else { return unverified(kind) }
            let elsewhere = Set(names.filter { isCloudName($0) || ServerSnapshot.contains($0, in: remote) })
            let usable = names.filter { !elsewhere.contains($0) }
            switch kind {
            case .llamacpp: look = await llamaCppLook(client, names: usable)
            case .mlx:
                look = Look(snapshot: ServerSnapshot(kind: .mlx, state: .running, offered: usable,
                                                     offeredContext: listedContext))
            default:
                look = Look(snapshot: ServerSnapshot(
                    kind: .other, state: .running,
                    models: usable.map { ModelFacts(name: $0, context: listedContext[$0]) }))
            }
            look.snapshot.elsewhere.formUnion(elsewhere)
        }
        look.snapshot.kind = kind
        // A look whose task was cancelled (the poll restarted, the monitor going away) found nothing out.
        if Task.isCancelled { look.snapshot.failure = .cancelled }
        return look
    }

    private static func unverified(_ kind: ServerKind?) -> Look {
        Look(snapshot: ServerSnapshot(kind: kind, state: .unverified,
                                      failure: Task.isCancelled ? .cancelled : .timedOut))
    }

    // MARK: Kinds (D22)

    /// On 8080: llama.cpp answers `/props` with its settings; a server that has no such page (404 or 405), or answers
    /// it with something else, is `mlx_lm.server`. An answer that tells nothing, none at all or a server error (llama.cpp
    /// answers 503 to every page but its model list while its model loads), leaves the kind unknown (nil): it is never
    /// guessed, since it is remembered for good once known.
    static func llamaCppOrMLX(_ client: LoopbackHTTPClient) async -> ServerKind? {
        switch await fetch(client, "/props", timeout: 1) {
        case .failed: return nil
        case .answered(let status, let body):
            if status == 200 { return isLlamaCppProps(body) ? .llamacpp : .mlx }
            return status == 404 || status == 405 ? .mlx : nil
        }
    }

    /// A typed address: Ollama answers `/api/ps` with its loaded models, llama.cpp `/props`, LM Studio its own model
    /// pages, and `mlx_lm.server` its `/health` with a `status`; a server that answers none of them is `other`. A
    /// request that got no answer, or a server error, leaves the kind unknown.
    static func typedKind(_ client: LoopbackHTTPClient) async -> ServerKind? {
        switch await fetch(client, "/api/ps", timeout: 1) {
        case .failed: return nil
        case .answered(let status, let body) where status == 200 && isOllamaList(body): return .ollama
        case .answered(let status, _) where isServerError(status): return nil
        case .answered: break
        }
        switch await fetch(client, "/props", timeout: 1) {
        case .failed: return nil
        case .answered(let status, let body) where status == 200 && isLlamaCppProps(body): return .llamacpp
        case .answered(let status, _) where isServerError(status): return nil
        case .answered: break
        }
        for path in ["/api/v0/models", "/api/v1/models"] {
            switch await fetch(client, path, timeout: 1) {
            case .failed: return nil
            case .answered(let status, let body) where status == 200 && lmStudioModels(in: body) != nil: return .lmstudio
            case .answered(let status, _) where isServerError(status): return nil
            case .answered: continue
            }
        }
        // `mlx_lm.server` lists every model in its cache (D21): read as `other`, each would be added by itself.
        switch await fetch(client, "/health", timeout: 1) {
        case .failed: return nil
        case .answered(_, let body) where isMLXHealth(body): return .mlx
        case .answered(let status, _) where isServerError(status): return nil
        case .answered: return .other
        }
    }

    /// `mlx_lm.server`'s `/health`: `{"status": "ok"}`, or `"unavailable"` with a 503. (llama.cpp's reads the same, but
    /// llama.cpp is told by `/props` first.)
    static func isMLXHealth(_ body: Data) -> Bool {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return false }
        return object.count == 1 && object["status"] is String
    }

    static func isServerError(_ status: Int) -> Bool { (500...599).contains(status) }

    // MARK: Ollama

    /// Every model `/v1/models` lists, except those Ollama runs on ollama.com (a name ending `:cloud` or `-cloud`, or a
    /// `remote_host` entry in `/api/tags`) and those that cannot chat (`/api/show` without `completion`). When
    /// `/api/tags` cannot be read, where the models run is unknown and the look adds nothing (`unverified`). A model
    /// whose `/api/show` gets no answer is left out of this look, unless an earlier answer is known.
    ///
    /// The context is never read here: Ollama's list of loaded models gives the context of whoever loaded the model
    /// last, and a request through the OpenAI-compatible API cannot choose one, so Ollama reloads the model with its
    /// default for it (measured on 0.14.2: loaded at 8,192 by another client, back at 4,096 after one request of
    /// ours), and a prompt longer than that loses its start without a word. It is the cautious default until the
    /// monitor has seen what one of Transcribe's own answers got (`ollamaContext`).
    static func ollamaLook(_ client: LoopbackHTTPClient, names: [String], ollamaContext: [String: Int],
                           shown: [String: OllamaShow]) async -> Look {
        guard case .answered(200, let body) = await fetch(client, "/api/tags"), let tags = ollamaTags(in: body) else {
            return unverified(.ollama)
        }
        var look = Look(snapshot: ServerSnapshot(kind: .ollama, state: .running))
        for name in names {
            let tag = tags.first { $0.name.lowercased() == name.lowercased() || $0.model.lowercased() == name.lowercased() }
            if isCloudName(name) || !(tag?.remoteHost ?? "").isEmpty {
                look.snapshot.elsewhere.insert(name)
                continue
            }
            let digest = tag?.digest ?? ""
            var show = shown[name].flatMap { $0.digest == digest ? $0 : nil }
            if show == nil {
                show = await ollamaShow(client, model: name, digest: digest)
                if let show { look.shown[name] = show } else { show = shown[name] }
            }
            guard let show else { continue }
            guard show.completes else {
                look.snapshot.cannotChat.insert(name)
                continue
            }
            look.snapshot.models.append(ModelFacts(name: name, context: ollamaContext[name], tools: show.tools))
        }
        return look
    }

    /// For a server not known as Ollama: the names its `/api/tags` gives a `remote_host` (an Ollama there runs them on
    /// ollama.com), both `name` and `model`; empty when it is not Ollama's list (a 404 from any other server). Nil when
    /// it got no answer, or a server error: where the models run is unknown then, and the look adds nothing.
    static func ollamaElsewhere(_ client: LoopbackHTTPClient) async -> Set<String>? {
        switch await fetch(client, "/api/tags", timeout: 1) {
        case .failed: return nil
        case .answered(let status, _) where isServerError(status): return nil
        case .answered(let status, let body):
            guard status == 200, let tags = ollamaTags(in: body) else { return [] }
            return Set(tags.filter { !($0.remoteHost ?? "").isEmpty }.flatMap { [$0.name, $0.model] }.filter { !$0.isEmpty })
        }
    }

    /// `/api/show` for one model; nil when it got no readable answer. Its answer holds the model's template, licence
    /// and parameters, so it may be larger than the usual 1 MB limit.
    static func ollamaShow(_ client: LoopbackHTTPClient, model: String, digest: String) async -> OllamaShow? {
        guard let request = try? JSONSerialization.data(withJSONObject: ["model": model, "name": model]),
              let answer = try? await client.post("/api/show", body: request, timeout: 2, limit: 4_194_304),
              answer.status == 200,
              let object = (try? JSONSerialization.jsonObject(with: answer.body)) as? [String: Any] else { return nil }
        guard let capabilities = object["capabilities"] as? [String] else {
            // An Ollama from before capabilities were listed: it could not tell, so the model counts as one that
            // writes text, with tools unknown.
            return OllamaShow(digest: digest, completes: true, tools: nil)
        }
        return OllamaShow(digest: digest, completes: capabilities.contains("completion"),
                          tools: capabilities.contains("tools"))
    }

    struct OllamaTag: Sendable, Equatable {
        var name: String
        var model: String
        var digest: String?
        var remoteHost: String?
    }

    /// `/api/tags`' entries; nil when the body is not Ollama's model list.
    static func ollamaTags(in body: Data) -> [OllamaTag]? {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return nil }
        if object["models"] is NSNull { return [] }
        guard let models = object["models"] as? [[String: Any]] else { return nil }
        return models.map { entry in
            OllamaTag(name: entry["name"] as? String ?? "", model: entry["model"] as? String ?? "",
                      digest: entry["digest"] as? String, remoteHost: entry["remote_host"] as? String)
        }
    }

    /// Ollama's names for models it runs on ollama.com (`qwen3-coder:480b-cloud`, `gpt-oss:cloud`).
    static func isCloudName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered.hasSuffix(":cloud") || lowered.hasSuffix("-cloud")
    }

    static func isOllamaList(_ body: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["models"] != nil
    }

    /// The context Ollama's list of loaded models (`/api/ps`) gives a model.
    static func ollamaContext(in body: Data, model: String) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let models = object["models"] as? [[String: Any]] else { return nil }
        let entry = models.first { ($0["name"] as? String)?.lowercased() == model.lowercased()
            || ($0["model"] as? String)?.lowercased() == model.lowercased() }
        return positive(entry?["context_length"])
    }

    // MARK: LM Studio

    /// LM Studio's model, as its own pages describe it.
    struct LMStudioModel: Sendable, Equatable {
        /// `llm`, `vlm`, `embeddings`; nil when the page does not say.
        var type: String?
        var loaded: Bool?
        var context: Int?
        var tools: Bool?
    }

    /// The models `/v1/models` lists whose `type` is `llm` or `vlm` (D21). A model LM Studio has not loaded reads
    /// `notLoaded`, and its context is unknown (only a loaded model's context is what a request gets; the model's
    /// maximum is not). LM Studio's pages are `/api/v0/models` and, on newer versions, `/api/v1/models`; when neither can
    /// be read, which models can chat is unknown and the look adds nothing. A listed model neither page describes is
    /// left out.
    static func lmStudioLook(_ client: LoopbackHTTPClient, names: [String]) async -> Look {
        var described: [String: LMStudioModel]?
        for path in ["/api/v0/models", "/api/v1/models"] {
            if case .answered(200, let body) = await fetch(client, path, timeout: 1),
               let models = lmStudioModels(in: body) {
                described = models
                break
            }
        }
        guard let described else { return unverified(.lmstudio) }
        var snapshot = ServerSnapshot(kind: .lmstudio, state: .running)
        for name in names {
            guard let model = described[name.lowercased()] else { continue }
            if let type = model.type?.lowercased(), type != "llm", type != "vlm" {
                snapshot.cannotChat.insert(name)
                continue
            }
            snapshot.models.append(ModelFacts(name: name, context: model.loaded == false ? nil : model.context,
                                              tools: model.tools, loaded: model.loaded))
        }
        return Look(snapshot: snapshot)
    }

    /// LM Studio's model page in either of its forms, keyed by the lowercased id: `data` with `id`, `type`, `state`,
    /// `loaded_context_length` and `capabilities` (a list naming `tool_use`) on `/api/v0/models`, or `models` with
    /// `key`, `type`, `loaded_instances[].config.context_length` and `capabilities.trained_for_tool_use` on
    /// `/api/v1/models`. Nil when the body is neither.
    static func lmStudioModels(in body: Data) -> [String: LMStudioModel]? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        if let data = object["data"] as? [[String: Any]] {
            var out: [String: LMStudioModel] = [:]
            for entry in data {
                guard let id = entry["id"] as? String else { continue }
                let state = (entry["state"] as? String)?.lowercased()
                let tools = (entry["capabilities"] as? [String]).map { $0.contains("tool_use") }
                out[id.lowercased()] = LMStudioModel(
                    type: entry["type"] as? String, loaded: state.map { $0 == "loaded" },
                    context: positive(entry["loaded_context_length"]), tools: tools)
            }
            return out
        }
        if let models = object["models"] as? [[String: Any]] {
            var out: [String: LMStudioModel] = [:]
            for entry in models {
                guard let key = entry["key"] as? String else { continue }
                let instances = entry["loaded_instances"] as? [[String: Any]]
                // Several loaded copies: the smallest context is the safe one to assume.
                let context = instances?.compactMap { positive(($0["config"] as? [String: Any])?["context_length"]) }.min()
                let tools = (entry["capabilities"] as? [String: Any])?["trained_for_tool_use"] as? Bool
                out[key.lowercased()] = LMStudioModel(type: entry["type"] as? String,
                                                      loaded: instances.map { !$0.isEmpty }, context: context,
                                                      tools: tools)
            }
            return out
        }
        return nil
    }

    // MARK: llama.cpp

    /// Every model llama.cpp lists, with the context and tool support its `/props` gives (one model per server; a
    /// `/props` that cannot be read leaves both unknown).
    static func llamaCppLook(_ client: LoopbackHTTPClient, names: [String]) async -> Look {
        var context: Int?
        var tools: Bool?
        if case .answered(200, let body) = await fetch(client, "/props", timeout: 1),
           let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            context = llamaCppContext(in: body)
            tools = (object["chat_template_caps"] as? [String: Any])?["supports_tools"] as? Bool
        }
        let models = names.filter { !isCloudName($0) }.map { ModelFacts(name: $0, context: context, tools: tools) }
        return Look(snapshot: ServerSnapshot(kind: .llamacpp, state: .running, models: models,
                                             elsewhere: Set(names.filter(isCloudName))))
    }

    /// llama.cpp's `/props`: a JSON object with its generation settings or its slots.
    static func isLlamaCppProps(_ body: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return false }
        return object["default_generation_settings"] != nil || object["total_slots"] != nil || object["n_ctx"] != nil
    }

    static func llamaCppContext(in body: Data) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        return positive((object["default_generation_settings"] as? [String: Any])?["n_ctx"]) ?? positive(object["n_ctx"])
    }

    // MARK: Requests

    enum Answer: Sendable, Equatable {
        case answered(status: Int, body: Data)
        case failed(LoopbackHTTPClient.Failure)
    }

    /// One GET: the server's answer whatever its status, or why there was none.
    static func fetch(_ client: LoopbackHTTPClient, _ path: String, timeout: TimeInterval = 2) async -> Answer {
        do {
            let answer = try await client.get(path, timeout: timeout)
            return .answered(status: answer.status, body: answer.body)
        } catch {
            return .failed(error)
        }
    }

    private static func positive(_ value: Any?) -> Int? {
        guard let number = value as? Int, number > 0 else { return nil }
        return number
    }
}
