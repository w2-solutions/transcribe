import Foundation

/// The OpenAI-compatible wire format that Ollama, LM Studio, `mlx_lm.server` and llama.cpp all serve
/// (`model-providers.md`): the body of `POST /v1/chat/completions`, the lines of its streamed answer, and the list
/// from `GET /v1/models`. Pure: no connection is opened here.
enum OpenAIWire {
    struct Message: Sendable, Equatable, Encodable {
        enum Role: String, Sendable, Encodable { case system, user, assistant }
        var role: Role
        var content: String
    }

    /// A chat request. Always streamed, so a loop is caught while it is written and Stop takes effect at once.
    struct ChatRequest: Sendable, Equatable, Encodable {
        struct StreamOptions: Sendable, Equatable, Encodable {
            var includeUsage = true
            enum CodingKeys: String, CodingKey { case includeUsage = "include_usage" }
        }

        var model: String
        var messages: [Message]
        var stream = true
        var streamOptions = StreamOptions()
        /// The most tokens the server may write, thinking included.
        var maxTokens: Int?
        var temperature: Double?
        var topP: Double?
        var seed: Int?
        /// Asks a reasoning model not to think first (`none`): Ollama, LM Studio and llama.cpp read it.
        var reasoningEffort: String?
        /// The same request as the chat template's own switch, which `mlx_lm.server` and llama.cpp read.
        var chatTemplateArguments: TemplateArguments?

        struct TemplateArguments: Sendable, Equatable, Encodable {
            var enableThinking = false
            enum CodingKeys: String, CodingKey { case enableThinking = "enable_thinking" }
        }

        enum CodingKeys: String, CodingKey {
            case model, messages, stream, temperature, seed
            case streamOptions = "stream_options"
            case maxTokens = "max_tokens"
            case topP = "top_p"
            case reasoningEffort = "reasoning_effort"
            case chatTemplateArguments = "chat_template_kwargs"
        }

        func body() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(self)
        }
    }

    /// A seed the servers accept: OpenAI's field is a signed integer, and some servers read it as 32 bits.
    static func seed(_ seed: UInt64) -> Int { Int(seed % 2_147_483_647) }

    // MARK: The streamed answer

    /// Why the server said an answer ended.
    enum FinishReason: Sendable, Equatable {
        case stop
        /// The answer reached `max_tokens` (or the context) and was cut.
        case length
        case contentFilter
        case other
    }

    struct Usage: Sendable, Equatable {
        var promptTokens: Int
        var completionTokens: Int
    }

    /// One event of the stream.
    enum Event: Sendable, Equatable {
        /// More of the answer.
        case content(String)
        /// More of the model's reasoning, on servers that send it apart from the answer. Never shown or kept.
        case reasoning(count: Int)
        case finish(FinishReason)
        case usage(Usage)
        /// The server reported a failure in the stream. The message is read only to classify it and is not kept.
        case failure(ServerFailure)
        /// `data: [DONE]`.
        case done
    }

    /// Reads one line of the stream (`data: {…}`). Blank lines, comments (`: keep-alive`) and other fields (`event:`,
    /// `id:`) carry nothing and give no events. A `data:` line that is not JSON is ignored, as a newer server's
    /// unknown extension would be.
    static func events(fromLine line: String) -> [Event] {
        guard line.hasPrefix("data:") else {
            // A server that fails before streaming may answer with a bare JSON error instead of an event stream.
            if line.hasPrefix("{"), let failure = failure(in: Data(line.utf8)) { return [.failure(failure)] }
            return []
        }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return [.done] }
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return [] }
        if let failure = failure(in: object) { return [.failure(failure)] }
        var events: [Event] = []
        if let choice = (object["choices"] as? [[String: Any]])?.first {
            if let delta = choice["delta"] as? [String: Any] {
                for key in ["reasoning", "reasoning_content"] {
                    if let reasoning = delta[key] as? String, !reasoning.isEmpty {
                        events.append(.reasoning(count: reasoning.count))
                    }
                }
                if let content = delta["content"] as? String, !content.isEmpty { events.append(.content(content)) }
            }
            if let reason = choice["finish_reason"] as? String {
                events.append(.finish(finishReason(reason)))
            }
        }
        if let usage = object["usage"] as? [String: Any], let prompt = usage["prompt_tokens"] as? Int,
           let completion = usage["completion_tokens"] as? Int {
            events.append(.usage(Usage(promptTokens: prompt, completionTokens: completion)))
        }
        return events
    }

    private static func finishReason(_ raw: String) -> FinishReason {
        switch raw {
        case "stop": .stop
        case "length": .length
        case "content_filter": .contentFilter
        default: .other
        }
    }

    // MARK: Failures

    /// What a server's error means, read from its HTTP status and the words of its message. The message itself is
    /// never kept: an error can quote the prompt, and nothing a model or its server wrote may reach a log.
    enum ServerFailure: Sendable, Equatable {
        /// The server does not have this model (not downloaded, or a wrong name).
        case modelMissing
        /// The server has the model but has not loaded it, and will not load it for this request (LM Studio with
        /// loading on demand turned off).
        case modelNotLoaded
        /// The prompt and the answer do not fit the model's context.
        case contextExceeded
        /// The server is loading a model or has no free slot.
        case busy
        case rateLimited
        case other(status: Int)
    }

    static func failure(status: Int, body: Data) -> ServerFailure {
        let message = errorMessage(in: body)?.lowercased() ?? ""
        return classify(status: status, message: message)
    }

    private static func failure(in body: Data) -> ServerFailure? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        return failure(in: object)
    }

    private static func failure(in object: [String: Any]) -> ServerFailure? {
        guard let message = errorMessage(in: object) else { return nil }
        return classify(status: 0, message: message.lowercased())
    }

    /// `{"error": {"message": "…"}}` (OpenAI, LM Studio, llama.cpp) or `{"error": "…"}` (Ollama).
    private static func errorMessage(in body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        return errorMessage(in: object)
    }

    private static func errorMessage(in object: [String: Any]) -> String? {
        if let text = object["error"] as? String { return text }
        if let error = object["error"] as? [String: Any] {
            return (error["message"] as? String) ?? (error["type"] as? String) ?? ""
        }
        return nil
    }

    private static func classify(status: Int, message: String) -> ServerFailure {
        if message.contains("context") && (message.contains("exceed") || message.contains("length")
                                           || message.contains("too long") || message.contains("too large")) {
            return .contextExceeded
        }
        if message.contains("model") && message.contains("not loaded") { return .modelNotLoaded }
        if message.contains("model") && (message.contains("not found") || message.contains("no such")
                                         || message.contains("does not exist") || message.contains("pull")) {
            return .modelMissing
        }
        if message.contains("loading model") || message.contains("no slot") || message.contains("busy") { return .busy }
        switch status {
        case 404: return .modelMissing
        case 429: return .rateLimited
        case 503: return .busy
        default: return .other(status: status)
        }
    }

    // MARK: The model list

    /// The model names in the answer of `GET /v1/models`, in the server's order. Ollama answers `"data": null` when
    /// it has no model at all, which reads as an empty list. Nil when the body is not a model list (something else
    /// is listening on the port).
    static func modelNames(in body: Data) -> [String]? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              object.keys.contains("data") else { return nil }
        if object["data"] is NSNull { return [] }
        guard let data = object["data"] as? [[String: Any]] else { return nil }
        return data.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
    }
}
