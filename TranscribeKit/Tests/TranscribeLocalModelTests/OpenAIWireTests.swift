import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeLocalModel

/// The OpenAI-compatible wire format: the request body, the stream's lines, the errors and the model list.
@Suite("OpenAI wire format")
struct OpenAIWireTests {
    static func object(_ request: OpenAIWire.ChatRequest) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: request.body()) as? [String: Any])
    }

    @Test func theRequestBodyCarriesEverySetFieldAndOmitsTheRest() throws {
        var request = OpenAIWire.ChatRequest(model: "qwen3:14b", messages: [
            .init(role: .system, content: "Be brief."), .init(role: .user, content: "Hello"),
        ])
        request.maxTokens = 300
        request.temperature = 0.4
        request.topP = 0.9
        request.seed = 42
        request.reasoningEffort = "none"
        request.chatTemplateArguments = .init()
        let full = try Self.object(request)
        #expect(full["model"] as? String == "qwen3:14b")
        #expect(full["stream"] as? Bool == true)
        #expect((full["stream_options"] as? [String: Any])?["include_usage"] as? Bool == true)
        #expect(full["max_tokens"] as? Int == 300)
        #expect(full["temperature"] as? Double == 0.4)
        #expect(full["top_p"] as? Double == 0.9)
        #expect(full["seed"] as? Int == 42)
        #expect(full["reasoning_effort"] as? String == "none")
        #expect((full["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == false)
        let messages = try #require(full["messages"] as? [[String: String]])
        #expect(messages == [["role": "system", "content": "Be brief."], ["role": "user", "content": "Hello"]])

        let bare = try Self.object(OpenAIWire.ChatRequest(model: "m", messages: [.init(role: .user, content: "Hi")]))
        for key in ["max_tokens", "temperature", "top_p", "seed", "reasoning_effort", "chat_template_kwargs"] {
            #expect(bare[key] == nil, "\(key)")
        }
        #expect(bare["stream"] as? Bool == true)
        #expect((bare["stream_options"] as? [String: Any])?["include_usage"] as? Bool == true)
    }

    @Test func aSeedFitsInThirtyOneBits() {
        for seed: UInt64 in [0, 1, 0x2026_1203, UInt64(Int32.max), UInt64(UInt32.max), UInt64.max, UInt64.max - 1] {
            let wire = OpenAIWire.seed(seed)
            #expect((0..<(1 << 31)).contains(wire), "\(seed) → \(wire)")
        }
        #expect(OpenAIWire.seed(0x2026_1203) == 0x2026_1203)
        #expect(OpenAIWire.seed(1) != OpenAIWire.seed(2))
    }

    // MARK: Stream lines

    @Test func readsContentAndBothReasoningFields() {
        #expect(OpenAIWire.events(fromLine: SSE.content("Hello")) == [.content("Hello")])
        #expect(OpenAIWire.events(fromLine: SSE.reasoning("Let me think")) == [.reasoning(count: 12)])
        #expect(OpenAIWire.events(fromLine: SSE.reasoningContent("Hmm.")) == [.reasoning(count: 4)])
        // An empty content alongside reasoning gives no content event.
        #expect(OpenAIWire.events(fromLine: SSE.content("")) == [])
    }

    @Test func readsTheFinishTheUsageAndTheEnd() {
        #expect(OpenAIWire.events(fromLine: SSE.finish("stop")) == [.finish(.stop)])
        #expect(OpenAIWire.events(fromLine: SSE.finish("length")) == [.finish(.length)])
        #expect(OpenAIWire.events(fromLine: SSE.finish("content_filter")) == [.finish(.contentFilter)])
        #expect(OpenAIWire.events(fromLine: SSE.finish("tool_calls")) == [.finish(.toolCalls)])
        #expect(OpenAIWire.events(fromLine: SSE.finish("something_new")) == [.finish(.other)])
        #expect(OpenAIWire.events(fromLine: SSE.usage(prompt: 1_234, completion: 56))
                == [.usage(.init(promptTokens: 1_234, completionTokens: 56))])
        #expect(OpenAIWire.events(fromLine: "data: [DONE]") == [.done])
        #expect(OpenAIWire.events(fromLine: "data:[DONE]") == [.done])
        // llama.cpp sends the last piece, the finish and the usage in one chunk.
        let combined = #"data: {"choices":[{"index":0,"delta":{"content":"end"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}"#
        #expect(OpenAIWire.events(fromLine: combined)
                == [.content("end"), .finish(.stop), .usage(.init(promptTokens: 5, completionTokens: 2))])
    }

    @Test func linesThatCarryNothingGiveNoEvents() {
        for line in ["", ": keepalive 1/2", ":", "event: message", "id: 7", "retry: 1000", "data: not json",
                     "data: ", "garbage", "data: [1,2,3]", #"data: {"object":"chat.completion.chunk"}"#, "{oops"] {
            #expect(OpenAIWire.events(fromLine: line) == [], "\(line)")
        }
    }

    @Test func errorsInTheStreamAreClassifiedWithoutKeepingTheirText() {
        let object = #"data: {"error":{"message":"model 'x' not found"}}"#
        #expect(OpenAIWire.events(fromLine: object) == [.failure(.modelMissing)])
        let string = #"data: {"error":"model \"x\" not found, try pulling it first"}"#
        #expect(OpenAIWire.events(fromLine: string) == [.failure(.modelMissing)])
        // A server that fails before streaming may write a bare JSON line.
        #expect(OpenAIWire.events(fromLine: #"{"error":{"message":"model 'x' not found"}}"#) == [.failure(.modelMissing)])
        #expect(OpenAIWire.events(fromLine: #"{"error":"the request exceeds the available context size"}"#)
                == [.failure(.contextExceeded)])
        #expect(OpenAIWire.events(fromLine: #"data: {"error":{"message":"server busy, no slot available"}}"#)
                == [.failure(.busy)])
        #expect(OpenAIWire.events(fromLine: #"data: {"error":{"message":"something broke"}}"#)
                == [.failure(.other(status: 0))])
        #expect(OpenAIWire.events(fromLine: #"{"not":"an error"}"#) == [])
    }

    @Test func httpFailuresAreClassifiedByStatusAndMessage() {
        func failure(_ status: Int, _ body: String) -> OpenAIWire.ServerFailure {
            OpenAIWire.failure(status: status, body: Data(body.utf8))
        }
        #expect(failure(404, #"{"error":{"message":"not here"}}"#) == .modelMissing)
        #expect(failure(404, "") == .modelMissing)
        #expect(failure(400, #"{"error":{"message":"This model's maximum context length is 4096 tokens"}}"#)
                == .contextExceeded)
        #expect(failure(400, #"{"error":"prompt is too long for the context window"}"#) == .contextExceeded)
        #expect(failure(500, #"{"error":"the input exceeds the context size"}"#) == .contextExceeded)
        #expect(failure(429, #"{"error":"slow down"}"#) == .rateLimited)
        #expect(failure(503, "<html>loading</html>") == .busy)
        #expect(failure(503, #"{"error":{"message":"Loading model"}}"#) == .busy)
        #expect(failure(500, #"{"error":"boom"}"#) == .other(status: 500))
        #expect(failure(400, #"{"error":{"message":"unknown field reasoning_effort"}}"#) == .badRequest(hadTools: false))
        #expect(OpenAIWire.failure(status: 400, body: Data(#"{"error":"tools not supported"}"#.utf8), hadTools: true)
                == .badRequest(hadTools: true))
        // A 400 that says what it is about stays that.
        #expect(OpenAIWire.failure(status: 400, body: Data(#"{"error":"model 'x' not found"}"#.utf8), hadTools: true)
                == .modelMissing)
        #expect(failure(422, #"{"error":"odd"}"#) == .other(status: 422))
        #expect(failure(400, #"{"error":"model 'llama9' not found"}"#) == .modelMissing)
    }

    // MARK: Model list

    @Test func readsTheModelList() {
        #expect(OpenAIWire.modelNames(in: Data(SSE.models(["qwen3:14b", "llama3.2:latest"]).utf8))
                == ["qwen3:14b", "llama3.2:latest"])
        #expect(OpenAIWire.modelNames(in: Data(#"{"object":"list","data":[]}"#.utf8)) == [])
        // Ollama with no model at all.
        #expect(OpenAIWire.modelNames(in: Data(#"{"object":"list","data":null}"#.utf8)) == [])
        // Entries without a usable name are skipped.
        #expect(OpenAIWire.modelNames(in: Data(#"{"data":[{"id":""},{"object":"model"},{"id":"a"}]}"#.utf8)) == ["a"])
        // Not a model list: something else is listening on the port.
        for body in ["<html>hello</html>", "", "[]", #"{"models":[]}"#, #"{"data":"x"}"#, #"{"data":{"id":"a"}}"#] {
            #expect(OpenAIWire.modelNames(in: Data(body.utf8)) == nil, "\(body)")
        }
    }

    // MARK: Tools

    @Test func toolMessagesLeaveOutTheirNilFields() throws {
        let call = OpenAIWire.ToolCall(id: "call_1", name: "searchTranscript", arguments: #"{"query":"venue"}"#)
        var request = OpenAIWire.ChatRequest(model: "m", messages: [
            .init(role: .user, content: "Which venue?"), .calls([call]), .result("[1:05] Priya: the Hall.", for: call),
        ])
        request.tools = OpenAIWire.Tool.chatTools
        let messages = try #require(try Self.object(request)["messages"] as? [[String: Any]])
        #expect(messages.count == 3)
        #expect(Set(messages[0].keys) == ["role", "content"])
        // An assistant message that only calls tools sends `content: null`.
        #expect(Set(messages[1].keys) == ["role", "content", "tool_calls"])
        #expect(messages[1]["content"] is NSNull)
        #expect(messages[1]["role"] as? String == "assistant")
        let calls = try #require(messages[1]["tool_calls"] as? [[String: Any]])
        #expect(calls.count == 1)
        #expect(calls[0]["id"] as? String == "call_1")
        #expect(calls[0]["type"] as? String == "function")
        let function = try #require(calls[0]["function"] as? [String: Any])
        #expect(function["name"] as? String == "searchTranscript")
        #expect(function["arguments"] as? String == #"{"query":"venue"}"#)
        #expect(Set(messages[2].keys) == ["role", "content", "tool_call_id"])
        #expect(messages[2]["role"] as? String == "tool")
        #expect(messages[2]["tool_call_id"] as? String == "call_1")
        #expect(messages[2]["content"] as? String == "[1:05] Priya: the Hall.")
    }

    @Test func toolsGoWithToolChoiceAndNeitherWithoutThem() throws {
        var request = OpenAIWire.ChatRequest(model: "m", messages: [.init(role: .user, content: "Hi")])
        let bare = try Self.object(request)
        #expect(bare["tools"] == nil && bare["tool_choice"] == nil)
        request.tools = []
        let empty = try Self.object(request)
        #expect(empty["tools"] == nil && empty["tool_choice"] == nil)
        request.tools = OpenAIWire.Tool.chatTools
        let offered = try Self.object(request)
        #expect(offered["tool_choice"] as? String == "auto")
        let tools = try #require(offered["tools"] as? [[String: Any]])
        #expect(tools.count == 2)
        for (tool, spec) in zip(tools, ChatToolSpec.tools) {
            #expect(tool["type"] as? String == "function")
            let function = try #require(tool["function"] as? [String: Any])
            #expect(function["name"] as? String == spec.name)
            #expect(function["description"] as? String == spec.description)
            let parameters = try #require(function["parameters"] as? [String: Any])
            #expect(parameters["type"] as? String == "object")
            #expect(parameters["required"] as? [String] == spec.parameters.map(\.name))
            let properties = try #require(parameters["properties"] as? [String: [String: String]])
            #expect(properties == Dictionary(uniqueKeysWithValues: spec.parameters.map {
                ($0.name, ["type": "string", "description": $0.description])
            }))
        }
    }

    @Test func toolCallDeltasAreReadAndPutTogetherByIndex() {
        #expect(OpenAIWire.events(fromLine: SSE.toolCall(index: 1, id: "a", name: "readTranscript", args: #"{"fr"#))
                == [.toolCall(index: 1, id: "a", name: "readTranscript", argumentsFragment: #"{"fr"#)])
        // Arguments sent as an object are written out as JSON text; a missing index is the entry's place.
        let object = #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"function":{"name":"searchTranscript","arguments":{"query":"venue"}}}]},"finish_reason":null}]}"#
        #expect(OpenAIWire.events(fromLine: object)
                == [.toolCall(index: 0, id: nil, name: "searchTranscript", argumentsFragment: #"{"query":"venue"}"#)])

        var assembler = OpenAIWire.ToolCallAssembler()
        let lines = [
            SSE.toolCall(index: 0, id: "c0", name: "searchTranscript", args: ""),
            SSE.toolCall(index: 1, id: "c1", name: "readTranscript", args: #"{"from":"#),
            SSE.toolCall(index: 0, args: #"{"query":"#),
            SSE.toolCall(index: 1, args: #""1:05","to":"2:30"}"#),
            SSE.toolCall(index: 0, args: #""venue"}"#),
        ]
        for line in lines {
            for case .toolCall(let index, let id, let name, let fragment) in OpenAIWire.events(fromLine: line) {
                assembler.add(index: index, id: id, name: name, argumentsFragment: fragment)
            }
        }
        #expect(assembler.calls(round: 1) == [
            .init(id: "c0", name: "searchTranscript", arguments: #"{"query":"venue"}"#),
            .init(id: "c1", name: "readTranscript", arguments: #"{"from":"1:05","to":"2:30"}"#),
        ])
    }

    @Test func aWholeCallInOneChunkIsOneCall() {
        var assembler = OpenAIWire.ToolCallAssembler()
        assembler.add(index: 0, id: "x", name: "searchTranscript", argumentsFragment: #"{"query":"deposit"}"#)
        #expect(assembler.calls(round: 2) == [.init(id: "x", name: "searchTranscript",
                                                    arguments: #"{"query":"deposit"}"#)])
        // A server that numbers every whole call 0: a second id or a second name starts another call.
        assembler.add(index: 0, id: "y", name: "readTranscript", argumentsFragment: #"{"from":"1:00","to":"2:00"}"#)
        assembler.add(index: 0, id: nil, name: "searchTranscript", argumentsFragment: #"{"query":"form"}"#)
        #expect(assembler.calls(round: 2).map(\.name) == ["searchTranscript", "readTranscript", "searchTranscript"])
        #expect(assembler.calls(round: 2).map(\.arguments)
                == [#"{"query":"deposit"}"#, #"{"from":"1:00","to":"2:00"}"#, #"{"query":"form"}"#])
    }

    @Test func aCallWithNoIDGetsALocalOne() {
        var assembler = OpenAIWire.ToolCallAssembler()
        #expect(assembler.isEmpty)
        assembler.add(index: 0, id: nil, name: "searchTranscript", argumentsFragment: #"{"query":"a"}"#)
        assembler.add(index: 1, id: "server-id", name: "searchTranscript", argumentsFragment: #"{"query":"b"}"#)
        assembler.add(index: 2, id: nil, name: nil, argumentsFragment: "{}")
        let calls = assembler.calls(round: 3)
        #expect(calls.map(\.id) == ["call_3_0", "server-id", "call_3_2"])
        // A call with no name is kept, with an empty one: the model is told there is no such tool.
        #expect(calls[2].name == "")
    }

    /// A server that repeats the id and the name with every part of a call: the parts are one call, not one each.
    @Test func partsThatRepeatTheIDAndTheNameAreOneCall() {
        var assembler = OpenAIWire.ToolCallAssembler()
        for line in [SSE.toolCall(index: 0, id: "c1", name: "searchTranscript", args: #"{"query": "#),
                     SSE.toolCall(index: 0, id: "c1", name: "searchTranscript", args: #""budget"}"#),
                     SSE.toolCall(index: 1, id: "c2", name: "readTranscript", args: #"{"from":"1:00","#),
                     SSE.toolCall(index: 1, id: "c2", name: "readTranscript", args: #""to":"2:00"}"#)] {
            for case .toolCall(let index, let id, let name, let fragment) in OpenAIWire.events(fromLine: line) {
                assembler.add(index: index, id: id, name: name, argumentsFragment: fragment)
            }
        }
        #expect(assembler.calls(round: 1) == [
            .init(id: "c1", name: "searchTranscript", arguments: #"{"query": "budget"}"#),
            .init(id: "c2", name: "readTranscript", arguments: #"{"from":"1:00","to":"2:00"}"#),
        ])
    }

    /// Calls are counted from the stream, whatever its finish says: some servers finish a call with `stop`.
    @Test func callsCountUnderEitherFinish() async throws {
        for reason in ["tool_calls", "stop"] {
            let server = try await ScriptedServer()
            server.route("/v1/chat/completions", .sse([
                SSE.toolCall(index: 0, name: "searchTranscript", args: #"{"query":"#),
                SSE.toolCall(index: 0, args: #""venue"}"#),
                SSE.finish(reason), SSE.done,
            ]))
            let request = OpenAIWire.ChatRequest(model: "m", messages: [.init(role: .user, content: "Hi")])
            let calls = CallsBox()
            let ends = EndBox()
            let (snapshots, error) = await collect(LocalCompletion.snapshots(
                client: try client(for: server), request: request, contextSize: 4_000, round: 1,
                onCalls: calls.record, onEnd: ends.record))
            #expect(error == nil, "\(reason)")
            #expect(snapshots.isEmpty)
            #expect(calls.last == [.init(id: "call_1_0", name: "searchTranscript", arguments: #"{"query":"venue"}"#)])
            #expect(ends.last?.toolCalls == 1)
            #expect(ends.last?.finish == (reason == "stop" ? .stop : .toolCalls))
        }
    }

    @Test func aBadRequestWithToolsMapsToItsOwnCode() {
        #expect(LocalErrors.map(.badRequest(hadTools: true), contextSize: 1) == .other(code: LocalErrors.Code.badRequestWithTools))
        #expect(LocalErrors.map(.badRequest(hadTools: false), contextSize: 1)
                == .other(code: LocalErrors.Code.httpBase + 400))
    }
}

/// The calls `LocalCompletion.snapshots` reported.
final class CallsBox: Sendable {
    private let value = Mutex<[[OpenAIWire.ToolCall]]>([])
    var last: [OpenAIWire.ToolCall]? { value.withLock { $0.last } }
    var record: @Sendable ([OpenAIWire.ToolCall]) -> Void { { [self] calls in value.withLock { $0.append(calls) } } }
}
