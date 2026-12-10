import Foundation
import Testing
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
        #expect(OpenAIWire.events(fromLine: SSE.finish("tool_calls")) == [.finish(.other)])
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
        #expect(failure(400, #"{"error":{"message":"unknown field reasoning_effort"}}"#) == .other(status: 400))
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
}
