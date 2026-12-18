import Foundation
import Testing
import TranscribeCore
@testable import TranscribeClaudeAPI

/// The request body, the stream, the model list and the error map follow Anthropic's published wire format.
@Suite("Claude wire format")
struct ClaudeWireTests {
    @Test func theRequestBodyHasTheModelLimitStreamEffortAndMessages() throws {
        let data = ClaudeWire.requestBody(model: "claude-opus-5-5", system: "Write notes.",
                                          messages: [.text(.user, "Priya: hello.")], maxTokens: 4_321, effort: .medium)
        let body = try #require(JSONValue.parse(data))
        #expect(body["model"]?.string == "claude-opus-5-5")
        #expect(body["max_tokens"]?.int == 4_321)
        #expect(body["stream"] == .bool(true))
        #expect(body["system"]?.string == "Write notes.")
        #expect(body["output_config"]?["effort"]?.string == "medium")
        let messages = try #require(body["messages"]?.array)
        #expect(messages.count == 1)
        #expect(messages[0]["role"]?.string == "user")
        #expect(messages[0]["content"]?.array?.first?["text"]?.string == "Priya: hello.")
        // No sampling fields and no thinking field: Claude's current models refuse them or choose for themselves.
        #expect(body["temperature"] == nil && body["top_p"] == nil && body["thinking"] == nil)
        #expect(body["tools"] == nil && body["tool_choice"] == nil)
    }

    @Test func anEmptySystemIsLeftOut() throws {
        let body = try #require(JSONValue.parse(ClaudeWire.requestBody(
            model: "m", system: "", messages: [.text(.user, "p")], maxTokens: 10, effort: nil)))
        #expect(body["system"] == nil)
        #expect(body["output_config"] == nil)
    }

    @Test func toolsAreRequiredStringArgumentsAndNoneIsTheOnlyForcedChoice() throws {
        let body = try #require(JSONValue.parse(ClaudeWire.requestBody(
            model: "m", system: nil, messages: [.text(.user, "p")], maxTokens: 10, effort: .low,
            tools: ChatToolSpec.tools, toolChoiceNone: true)))
        let tools = try #require(body["tools"]?.array)
        #expect(tools.map { $0["name"]?.string } == [ChatToolSpec.Search.name, ChatToolSpec.Read.name])
        let read = tools[1]["input_schema"]
        #expect(read?["required"]?.array == [.string("from"), .string("to")])
        #expect(read?["properties"]?["from"]?["type"]?.string == "string")
        #expect(read?["additionalProperties"] == .bool(false))
        // `any` and `tool` are refused by Claude's current models; only `none` is ever sent.
        #expect(body["tool_choice"]?["type"]?.string == "none")
        let auto = try #require(JSONValue.parse(ClaudeWire.requestBody(
            model: "m", system: nil, messages: [.text(.user, "p")], maxTokens: 10, effort: .low,
            tools: ChatToolSpec.tools)))
        #expect(auto["tool_choice"] == nil)
    }

    @Test func eventsAreReadFromDataLinesOnly() {
        #expect(ClaudeWire.event(fromLine: "event: content_block_delta") == nil)
        #expect(ClaudeWire.event(fromLine: "") == nil)
        #expect(ClaudeWire.event(fromLine: "data: not json") == .other)
        #expect(ClaudeWire.event(fromLine: #"data: {"type":"ping"}"#) == .other)
        #expect(ClaudeWire.event(fromLine: #"data: {"type":"content_block_delta","index":2,"delta":{"type":"text_delta","text":"Hi"}}"#)
                == .textDelta(index: 2, text: "Hi"))
        #expect(ClaudeWire.event(fromLine: #"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#)
                == .stop(reason: "refusal"))
        #expect(ClaudeWire.event(fromLine: #"data: {"type":"message_stop"}"#) == .done)
        #expect(ClaudeWire.event(fromLine: #"data: {"type":"error","error":{"type":"overloaded_error","message":"x"}}"#)
                == .error(type: "overloaded_error"))
    }

    /// An answer's blocks come back as sent: thinking with its signature, text, and a tool call with its input parsed.
    @Test func theBuilderKeepsEveryBlockInOrder() throws {
        var builder = ClaudeWire.BlockBuilder()
        let lines = ClaudeSSE.start + ClaudeSSE.thinking(0, signature: "sig==")
            + ClaudeSSE.text(1, ["Let me ", "look."])
            + ClaudeSSE.toolUse(2, id: "toolu_1", name: "searchTranscript", input: [#"{"que"#, #"ry":"budget"}"#])
            + ClaudeSSE.end("tool_use")
        var snapshots: [String] = []
        for line in lines {
            if let event = ClaudeWire.event(fromLine: Substring(line)), let text = builder.take(event) {
                snapshots.append(text)
            }
        }
        #expect(snapshots == ["Let me ", "Let me look."])
        #expect(builder.text == "Let me look.")
        #expect(builder.stopReason == "tool_use")
        let content = builder.content
        #expect(content.count == 3)
        #expect(content[0]["type"]?.string == "thinking")
        #expect(content[0]["signature"]?.string == "sig==")
        #expect(content[0]["thinking"]?.string == "")
        #expect(content[1] == .object(["type": .string("text"), "text": .string("Let me look.")]))
        #expect(content[2]["input"] == .object(["query": .string("budget")]))
        let calls = builder.toolCalls
        #expect(calls.count == 1)
        #expect(calls.first?.id == "toolu_1")
        #expect(calls.first?.name == "searchTranscript")
        #expect(calls.first?.input == .object(["query": .string("budget")]))
    }

    @Test func aToolCallWithBrokenInputIsSentBackAsAnEmptyObject() {
        var builder = ClaudeWire.BlockBuilder()
        for line in ClaudeSSE.toolUse(0, id: "t", name: "readTranscript", input: ["{\"from\":"]) {
            if let event = ClaudeWire.event(fromLine: Substring(line)) { builder.take(event) }
        }
        #expect(builder.content.first?["input"] == .object([:]))
        #expect(builder.toolCalls.first?.input == nil)
    }

    @Test func theModelListPagesAndKeepsContextSizes() throws {
        let page = try #require(ClaudeWire.models(from: Data(#"""
            {"data":[{"id":"claude-opus-5-5","max_input_tokens":1000000},{"id":"claude-haiku-5-5"}],
             "has_more":true,"last_id":"claude-haiku-5-5"}
            """#.utf8)))
        #expect(page.models == [ClaudeWire.ModelInfo(id: "claude-opus-5-5", maxInputTokens: 1_000_000),
                                ClaudeWire.ModelInfo(id: "claude-haiku-5-5", maxInputTokens: nil)])
        #expect(page.hasMore)
        #expect(page.lastID == "claude-haiku-5-5")
        #expect(ClaudeWire.models(from: Data("{}".utf8)) == nil)
    }

    @Test func onlyCurrentUndatedOpusSonnetHaikuAndFableAreOffered() {
        for id in ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5", "claude-fable-5-2", "claude-opus-5",
                   "claude-sonnet-6"] {
            #expect(ClaudeWire.offerable(id), "\(id)")
        }
        for id in ["claude-opus-4-8", "claude-haiku-4-5", "claude-mythos-5-2", "claude-opus-5-5-20260401",
                   "claude-sonnet-4-5-20250929", "gpt-5", "claude-opus", ""] {
            #expect(!ClaudeWire.offerable(id), "\(id)")
        }
    }

    @Test func errorAnswersMapToLanguageErrorsWithoutTheirText() {
        let now = Date(timeIntervalSince1970: 1_000)
        func map(_ status: Int, _ body: String = "{}", retry: TimeInterval? = nil) -> LanguageError {
            ClaudeErrors.map(ClaudeResponseHead(status: status, retryAfter: retry), body: Data(body.utf8), now: now,
                             contextSize: 200_000)
        }
        #expect(map(401) == .unavailable(.keyRejected))
        #expect(map(403) == .unavailable(.keyRejected))
        let credit = #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}"#
        #expect(map(400, credit) == .unavailable(.outOfCredit))
        #expect(map(402) == .unavailable(.outOfCredit))
        #expect(map(400) == .other(code: 29_400))
        #expect(map(404) == .unavailable(.modelNotDownloaded))
        #expect(map(413) == .contextExceeded(limit: 200_000, used: 0))
        #expect(map(429, retry: 12) == .rateLimited(until: now.addingTimeInterval(12)))
        #expect(map(429) == .rateLimited(until: now.addingTimeInterval(60)))
        #expect(map(529) == .rateLimited(until: now.addingTimeInterval(30)))
        #expect(map(504) == .timeout)
        #expect(map(500) == .other(code: 29_500))
        #expect(ClaudeErrors.map(streamError: "billing_error") == .unavailable(.outOfCredit))
        #expect(ClaudeErrors.map(streamError: "authentication_error") == .unavailable(.keyRejected))
        #expect(ClaudeErrors.map(streamError: "something_new") == .other(code: ClaudeErrors.Code.streamError))
        #expect(ClaudeErrors.map(URLError(.timedOut)) == .timeout)
        #expect(ClaudeErrors.map(CancellationError()) == .cancelled)
    }

    @Test func theTokenEstimateErrsHigh() {
        #expect(ClaudeTokenEstimate.tokens("") == 0)
        #expect(ClaudeTokenEstimate.tokens("abcdef") == 2)
        #expect(ClaudeTokenEstimate.tokens("abcdefg") == 3)
        // Other scripts: two characters a token.
        #expect(ClaudeTokenEstimate.tokens("日本語です") == 3)
        #expect(ClaudeTokenEstimate.message("abc") == 1 + ClaudeTokenEstimate.perMessage)
    }

    @Test func theModelProfileCapsTheContext() {
        #expect(ClaudeModelProfile(model: "m", maxInputTokens: 1_000_000).contextSize == 200_000)
        #expect(ClaudeModelProfile(model: "m", maxInputTokens: 150_000).contextSize == 150_000)
        #expect(ClaudeModelProfile(model: "m").contextSize == 200_000)
        let info = ClaudeModelProfile(model: "claude-opus-5-5").info
        #expect(info.kind == .remoteAPI && info.modelID == "claude-opus-5-5")
        #expect(!info.supportsGuidedGeneration && info.supportsTools)
    }
}
