import Foundation
import TranscribeCore

/// A JSON value, for the content blocks of Anthropic's Messages API: an answer's blocks are kept as they came (a
/// thinking block's signature included) and sent back unchanged inside the same conversation, as the API requires.
public enum JSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            if n == n.rounded(), abs(n) < 1e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var int: Int? {
        if case .number(let n) = self { return Int(exactly: n.rounded()) }
        return nil
    }

    public var array: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// Parses JSON text; nil when it is not JSON.
    public static func parse(_ data: Data) -> JSONValue? { try? JSONDecoder().decode(JSONValue.self, from: data) }
    public static func parse(_ text: String) -> JSONValue? { parse(Data(text.utf8)) }
}

/// The parts of Anthropic's Messages API Transcribe uses (`claude-summaries.md`), as plain values: the request
/// body, one streamed event, and the model list. Anthropic has no Swift SDK, so these follow the published wire
/// format. Request and response bodies carry transcript text: never log them.
public enum ClaudeWire {
    public static let baseURL = URL(string: "https://api.anthropic.com")!
    /// The `anthropic-version` header.
    public static let apiVersion = "2023-06-01"

    /// One message of a conversation: its role and its content blocks.
    public struct Message: Sendable, Equatable {
        public enum Role: String, Sendable { case user, assistant }
        public var role: Role
        public var content: [JSONValue]

        public init(role: Role, content: [JSONValue]) { self.role = role; self.content = content }

        /// A message of one text block.
        public static func text(_ role: Role, _ text: String) -> Message {
            Message(role: role, content: [.object(["type": .string("text"), "text": .string(text)])])
        }

        var json: JSONValue { .object(["role": .string(role.rawValue), "content": .array(content)]) }

        /// The text of its text blocks, joined.
        public var text: String {
            content.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined()
        }
    }

    /// How hard the model thinks (`output_config.effort`): short jobs ask for little.
    public enum Effort: String, Sendable { case low, medium, high }

    /// The body of `POST /v1/messages`, always streamed.
    public static func requestBody(model: String, system: String?, messages: [Message], maxTokens: Int,
                                   effort: Effort?, tools: [ChatToolSpec.Tool]? = nil, toolChoiceNone: Bool = false)
    -> Data {
        var body: [String: JSONValue] = [
            "model": .string(model),
            "max_tokens": .number(Double(maxTokens)),
            "stream": .bool(true),
            "messages": .array(messages.map(\.json)),
        ]
        if let system, !system.isEmpty { body["system"] = .string(system) }
        if let effort { body["output_config"] = .object(["effort": .string(effort.rawValue)]) }
        if let tools, !tools.isEmpty {
            body["tools"] = .array(tools.map(toolJSON))
            if toolChoiceNone { body["tool_choice"] = .object(["type": .string("none")]) }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(JSONValue.object(body))) ?? Data()
    }

    /// A tool as the API takes it: every argument a required string.
    static func toolJSON(_ tool: ChatToolSpec.Tool) -> JSONValue {
        var properties: [String: JSONValue] = [:]
        for p in tool.parameters {
            properties[p.name] = .object(["type": .string("string"), "description": .string(p.description)])
        }
        return .object([
            "name": .string(tool.name),
            "description": .string(tool.description),
            "input_schema": .object([
                "type": .string("object"),
                "properties": .object(properties),
                "required": .array(tool.parameters.map { .string($0.name) }),
                "additionalProperties": .bool(false),
            ]),
        ])
    }

    // MARK: The stream

    /// One server-sent event of a streamed answer, as far as Transcribe reads it.
    public enum Event: Sendable, Equatable {
        /// A content block starts at `index` (its first form, such as `{"type":"tool_use","id":…,"name":…}`).
        case blockStart(index: Int, block: JSONValue)
        case textDelta(index: Int, text: String)
        /// Part of a tool call's arguments, as JSON text.
        case inputDelta(index: Int, json: String)
        case thinkingDelta(index: Int, text: String)
        case signatureDelta(index: Int, signature: String)
        case blockStop(index: Int)
        /// The answer's stop reason ("end_turn", "max_tokens", "tool_use", "refusal", …).
        case stop(reason: String?)
        case done
        /// An error during the stream (its `error.type`, such as "overloaded_error").
        case error(type: String)
        /// Anything else ("ping", "message_start", a future event).
        case other
    }

    /// Reads one `data:` line of the stream; nil for any other line (an `event:` line, a comment).
    public static func event(fromLine line: Substring) -> Event? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).drop(while: { $0 == " " })
        guard let json = JSONValue.parse(String(payload)), let type = json["type"]?.string else { return .other }
        let index = json["index"]?.int ?? 0
        switch type {
        case "content_block_start":
            return .blockStart(index: index, block: json["content_block"] ?? .null)
        case "content_block_delta":
            let delta = json["delta"]
            switch delta?["type"]?.string {
            case "text_delta": return .textDelta(index: index, text: delta?["text"]?.string ?? "")
            case "input_json_delta": return .inputDelta(index: index, json: delta?["partial_json"]?.string ?? "")
            case "thinking_delta": return .thinkingDelta(index: index, text: delta?["thinking"]?.string ?? "")
            case "signature_delta": return .signatureDelta(index: index, signature: delta?["signature"]?.string ?? "")
            default: return .other
            }
        case "content_block_stop": return .blockStop(index: index)
        case "message_delta": return .stop(reason: json["delta"]?["stop_reason"]?.string)
        case "message_stop": return .done
        case "error": return .error(type: json["error"]?["type"]?.string ?? "api_error")
        default: return .other
        }
    }

    /// Builds an answer's content blocks from its events, so an assistant turn can be sent back as it came.
    public struct BlockBuilder: Sendable {
        private var blocks: [Int: [String: JSONValue]] = [:]
        private var inputs: [Int: String] = [:]
        private var order: [Int] = []
        public private(set) var stopReason: String?

        public init() {}

        /// Takes one event. Returns the answer's text so far when the event added text.
        @discardableResult
        public mutating func take(_ event: Event) -> String? {
            switch event {
            case .blockStart(let index, let block):
                if case .object(var o) = block {
                    // A tool call's input arrives as deltas; its start carries an empty object.
                    if o["type"]?.string == "tool_use" { o["input"] = nil; inputs[index] = "" }
                    blocks[index] = o
                    if !order.contains(index) { order.append(index) }
                }
            case .textDelta(let index, let text):
                append(index, "text", text, type: "text")
                return self.text
            case .inputDelta(let index, let json):
                inputs[index, default: ""] += json
            case .thinkingDelta(let index, let text):
                append(index, "thinking", text, type: "thinking")
            case .signatureDelta(let index, let signature):
                append(index, "signature", signature, type: "thinking")
            case .stop(let reason):
                if let reason { stopReason = reason }
            case .blockStop, .done, .error, .other:
                break
            }
            return nil
        }

        private mutating func append(_ index: Int, _ field: String, _ text: String, type: String) {
            var o = blocks[index] ?? ["type": .string(type)]
            o[field] = .string((o[field]?.string ?? "") + text)
            blocks[index] = o
            if !order.contains(index) { order.append(index) }
        }

        /// The text blocks' text, in order.
        public var text: String {
            order.compactMap { i in blocks[i].flatMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil } }
                .joined()
        }

        /// The blocks as the API sent them, a tool call's input parsed (`{}` when it was empty or not JSON).
        public var content: [JSONValue] {
            order.compactMap { i in
                guard var o = blocks[i] else { return nil }
                if let input = inputs[i] {
                    let parsed = input.isEmpty ? nil : JSONValue.parse(input)
                    if case .object? = parsed { o["input"] = parsed } else { o["input"] = .object([:]) }
                }
                return .object(o)
            }
        }

        /// The tool calls: id, name and the input as JSON text ("" when it was not a JSON object).
        public var toolCalls: [(id: String, name: String, input: JSONValue?)] {
            content.compactMap { block in
                guard block["type"]?.string == "tool_use", let id = block["id"]?.string,
                      let name = block["name"]?.string else { return nil }
                let raw = order.first { blocks[$0]?["id"]?.string == id }.flatMap { inputs[$0] } ?? ""
                let parsed = raw.isEmpty ? JSONValue.object([:]) : JSONValue.parse(raw)
                if case .object? = parsed { return (id, name, parsed) }
                return (id, name, nil)
            }
        }
    }

    // MARK: Models

    /// `GET /v1/models`: the ids and context sizes of the models the key can use.
    public struct ModelInfo: Sendable, Equatable {
        public var id: String
        public var maxInputTokens: Int?
    }

    public static func models(from data: Data) -> (models: [ModelInfo], hasMore: Bool, lastID: String?)? {
        guard let json = JSONValue.parse(data), let list = json["data"]?.array else { return nil }
        let models = list.compactMap { m -> ModelInfo? in
            guard let id = m["id"]?.string else { return nil }
            return ModelInfo(id: id, maxInputTokens: m["max_input_tokens"]?.int)
        }
        if case .bool(let more)? = json["has_more"] { return (models, more, json["last_id"]?.string) }
        return (models, false, json["last_id"]?.string)
    }

    /// The models Add Model offers from Anthropic's list: Claude's Opus, Sonnet, Haiku and Fable models of
    /// generation 5 or later, with no date in the id, newest first as the list gives them. Older ones take other
    /// request fields (thinking budgets, no effort), and the Mythos models are for verified organisations only.
    public static func offerable(_ id: String) -> Bool {
        let parts = id.split(separator: "-")
        guard parts.count >= 3, parts.count <= 4, parts[0] == "claude",
              ["opus", "sonnet", "haiku", "fable"].contains(String(parts[1])),
              let major = Int(parts[2]), major >= 5,
              parts.count == 3 || (parts[3].count <= 2 && Int(parts[3]) != nil) else { return false }
        return true
    }

    // MARK: Errors

    /// An error answer's `error.type` and whether its message speaks of the credit balance. The message itself is
    /// never kept.
    public static func errorFacts(_ data: Data) -> (type: String?, credit: Bool) {
        guard let json = JSONValue.parse(data) else { return (nil, false) }
        let message = json["error"]?["message"]?.string?.lowercased() ?? ""
        return (json["error"]?["type"]?.string, message.contains("credit balance"))
    }
}
