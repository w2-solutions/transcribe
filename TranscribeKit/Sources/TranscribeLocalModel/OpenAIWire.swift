import Foundation
import TranscribeCore

/// The OpenAI-compatible wire format that Ollama, LM Studio, `mlx_lm.server` and llama.cpp all serve
/// (`model-providers.md`): the body of `POST /v1/chat/completions` (with tools and their results, blueprint §6), the
/// lines of its streamed answer, and the list from `GET /v1/models`. Pure: no connection is opened here.
enum OpenAIWire {
    /// One message of a chat. Fields that are nil are left out, except an assistant message that only calls tools,
    /// which sends `content: null` as OpenAI's format has it.
    struct Message: Sendable, Equatable, Encodable {
        enum Role: String, Sendable, Encodable { case system, user, assistant, tool }
        var role: Role
        var content: String?
        /// The tools an assistant message called.
        var toolCalls: [ToolCall]?
        /// Which call a tool message answers.
        var toolCallID: String?

        init(role: Role, content: String?, toolCalls: [ToolCall]? = nil, toolCallID: String? = nil) {
            self.role = role
            self.content = content
            self.toolCalls = toolCalls
            self.toolCallID = toolCallID
        }

        /// The model's turn that called tools, as it is sent back to the server with their results.
        static func calls(_ calls: [ToolCall]) -> Message { Message(role: .assistant, content: nil, toolCalls: calls) }

        /// A tool's answer to one call.
        static func result(_ text: String, for call: ToolCall) -> Message {
            Message(role: .tool, content: text, toolCallID: call.id)
        }

        enum CodingKeys: String, CodingKey {
            case role, content
            case toolCalls = "tool_calls"
            case toolCallID = "tool_call_id"
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(role, forKey: .role)
            if let content {
                try container.encode(content, forKey: .content)
            } else if toolCalls != nil {
                try container.encodeNil(forKey: .content)
            }
            try container.encodeIfPresent(toolCalls, forKey: .toolCalls)
            try container.encodeIfPresent(toolCallID, forKey: .toolCallID)
        }
    }

    /// A call of a tool, as the model asked for it. `arguments` is the JSON text of the arguments.
    struct ToolCall: Sendable, Equatable, Encodable {
        struct Function: Sendable, Equatable, Encodable {
            var name: String
            var arguments: String
        }

        var id: String
        var type = "function"
        var function: Function

        init(id: String, name: String, arguments: String) {
            self.id = id
            function = Function(name: name, arguments: arguments)
        }

        var name: String { function.name }
        var arguments: String { function.arguments }
    }

    /// A tool offered to the model: `ChatToolSpec`'s, written as JSON Schema.
    struct Tool: Sendable, Equatable, Encodable {
        struct Function: Sendable, Equatable, Encodable {
            var name: String
            var description: String
            var parameters: Parameters
        }

        struct Parameters: Sendable, Equatable, Encodable {
            struct Property: Sendable, Equatable, Encodable {
                var type = "string"
                var description: String
            }

            var type = "object"
            var properties: [String: Property]
            var required: [String]
        }

        var type = "function"
        var function: Function

        init(_ spec: ChatToolSpec.Tool) {
            var properties: [String: Parameters.Property] = [:]
            for parameter in spec.parameters { properties[parameter.name] = .init(description: parameter.description) }
            function = Function(name: spec.name, description: spec.description,
                                parameters: Parameters(properties: properties, required: spec.parameters.map(\.name)))
        }

        /// The chat's two tools.
        static let chatTools = ChatToolSpec.tools.map(Tool.init)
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

        /// The tools the model may call. `tool_choice: "auto"` goes with them, and neither is sent without tools.
        var tools: [Tool]?

        struct TemplateArguments: Sendable, Equatable, Encodable {
            var enableThinking = false
            enum CodingKeys: String, CodingKey { case enableThinking = "enable_thinking" }
        }

        enum CodingKeys: String, CodingKey {
            case model, messages, stream, temperature, seed, tools
            case streamOptions = "stream_options"
            case maxTokens = "max_tokens"
            case topP = "top_p"
            case reasoningEffort = "reasoning_effort"
            case chatTemplateArguments = "chat_template_kwargs"
            case toolChoice = "tool_choice"
        }

        /// Whether the request offers the model any tool.
        var offersTools: Bool { !(tools ?? []).isEmpty }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(model, forKey: .model)
            try container.encode(messages, forKey: .messages)
            try container.encode(stream, forKey: .stream)
            try container.encode(streamOptions, forKey: .streamOptions)
            try container.encodeIfPresent(maxTokens, forKey: .maxTokens)
            try container.encodeIfPresent(temperature, forKey: .temperature)
            try container.encodeIfPresent(topP, forKey: .topP)
            try container.encodeIfPresent(seed, forKey: .seed)
            try container.encodeIfPresent(reasoningEffort, forKey: .reasoningEffort)
            try container.encodeIfPresent(chatTemplateArguments, forKey: .chatTemplateArguments)
            if offersTools {
                try container.encode(tools, forKey: .tools)
                try container.encode("auto", forKey: .toolChoice)
            }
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
        /// The model called tools. Calls that arrive are counted whatever the finish says: some servers say `stop`.
        case toolCalls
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
        /// Part of a tool call, or a whole one: calls are put together by `index` (`ToolCallAssembler`). `id` and
        /// `name` come with a call's first part; the arguments' JSON text may come in pieces.
        case toolCall(index: Int, id: String?, name: String?, argumentsFragment: String)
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
                if let calls = delta["tool_calls"] as? [[String: Any]] {
                    for (position, call) in calls.enumerated() {
                        events.append(toolCall(call, position: position))
                    }
                }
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
        case "tool_calls", "function_call": .toolCalls
        default: .other
        }
    }

    /// One entry of a delta's `tool_calls`. A server that leaves out `index` gets the entry's place in the list. The
    /// arguments are JSON text; a server that sends them as an object has them written out as text.
    private static func toolCall(_ call: [String: Any], position: Int) -> Event {
        let function = call["function"] as? [String: Any]
        let arguments: String
        switch function?["arguments"] {
        case let text as String:
            arguments = text
        case let object? where JSONSerialization.isValidJSONObject(object):
            let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            arguments = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
        default:
            arguments = ""
        }
        let id = (call["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let name = (function?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return .toolCall(index: (call["index"] as? Int) ?? position, id: id, name: name, argumentsFragment: arguments)
    }

    /// Puts a round's tool calls together from their parts, in the order of their index. A call sent whole in one
    /// chunk is one part. A part with the id of the call at its index goes on with that call, whatever else it
    /// repeats (a server that sends the id and the name with every part). Otherwise a part with a new id, or a second
    /// name, at an index that already holds a call starts another call (a server that numbers every whole call 0). A
    /// call with no id gets a local one, `call_<round>_<n>`, so its result can name it.
    struct ToolCallAssembler: Sendable, Equatable {
        private struct Part: Sendable, Equatable {
            var index: Int
            var id: String?
            var name: String?
            var arguments = ""
        }

        private var parts: [Part] = []

        var isEmpty: Bool { parts.isEmpty }

        mutating func add(index: Int, id: String?, name: String?, argumentsFragment: String) {
            if let at = parts.lastIndex(where: { $0.index == index }) {
                let part = parts[at]
                let sameID = id != nil && id == part.id
                let newID = id != nil && part.id != nil && id != part.id
                let secondName = name != nil && part.name != nil
                if sameID || (!newID && !secondName) {
                    if parts[at].id == nil { parts[at].id = id }
                    if parts[at].name == nil { parts[at].name = name }
                    parts[at].arguments += argumentsFragment
                    return
                }
            }
            parts.append(Part(index: index, id: id, name: name, arguments: argumentsFragment))
        }

        /// The calls, in index order (the order they came for the same index). A call with no name is kept with an
        /// empty one, so the model is told there is no such tool.
        func calls(round: Int) -> [ToolCall] {
            let ordered = parts.enumerated().sorted { ($0.element.index, $0.offset) < ($1.element.index, $1.offset) }
            return ordered.enumerated().map { n, entry in
                ToolCall(id: entry.element.id ?? "call_\(round)_\(n)", name: entry.element.name ?? "",
                         arguments: entry.element.arguments)
            }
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
        /// A 400 that is none of the above: the server refused something in the request. `hadTools` says whether
        /// the request offered tools, which is the first thing a chat drops (D24).
        case badRequest(hadTools: Bool)
        case other(status: Int)
    }

    static func failure(status: Int, body: Data, hadTools: Bool = false) -> ServerFailure {
        let message = errorMessage(in: body)?.lowercased() ?? ""
        let failure = classify(status: status, message: message)
        if failure == .other(status: 400) { return .badRequest(hadTools: hadTools) }
        return failure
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

    /// The context `GET /v1/models` gives each model that says one, under any of the names servers use (`contextKeys`);
    /// the smallest when an entry has more than one. None is part of OpenAI's format, so many servers say nothing.
    static func modelContexts(in body: Data) -> [String: Int] {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let data = object["data"] as? [[String: Any]] else { return [:] }
        var contexts: [String: Int] = [:]
        for entry in data {
            guard let id = entry["id"] as? String else { continue }
            contexts[id] = contextKeys.compactMap { entry[$0] as? Int }.filter { $0 > 0 }.min()
        }
        return contexts
    }

    private static let contextKeys = ["context_length", "max_model_len", "context_window", "max_context_length"]
}
