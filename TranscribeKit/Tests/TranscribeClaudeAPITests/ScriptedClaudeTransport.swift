import Foundation
import Synchronization
import TranscribeCore
@testable import TranscribeClaudeAPI

/// A `ClaudeTransport` that answers from a script, in order, and keeps every request it was sent. No network.
final class ScriptedClaudeTransport: ClaudeTransport {
    enum Answer: Sendable {
        /// A 200 stream of these lines.
        case stream([String])
        /// A status other than 200 with this body (for a stream or a plain request).
        case status(Int, String, retryAfter: TimeInterval? = nil)
        /// A 200 JSON body (for a plain request).
        case json(String)
        /// The connection failed.
        case failure(URLError.Code)
    }

    private let script: Mutex<[Answer]>
    private let sent = Mutex<[ClaudeRequest]>([])

    init(_ answers: [Answer] = []) { script = Mutex(answers) }

    func add(_ answers: Answer...) { script.withLock { $0 += answers } }

    var requests: [ClaudeRequest] { sent.withLock { $0 } }

    /// The JSON body of request `i`.
    func body(_ i: Int) -> JSONValue? { requests[safe: i]?.body.flatMap { JSONValue.parse($0) } }

    private func next(_ request: ClaudeRequest) -> Answer {
        sent.withLock { $0.append(request) }
        return script.withLock { $0.isEmpty ? .status(500, "{}") : $0.removeFirst() }
    }

    func send(_ request: ClaudeRequest) async throws -> (ClaudeResponseHead, Data) {
        switch next(request) {
        case .json(let text): return (ClaudeResponseHead(status: 200), Data(text.utf8))
        case .status(let code, let text, let retry): return (ClaudeResponseHead(status: code, retryAfter: retry), Data(text.utf8))
        case .stream(let lines): return (ClaudeResponseHead(status: 200), Data(lines.joined(separator: "\n").utf8))
        case .failure(let code): throw URLError(code)
        }
    }

    func stream(_ request: ClaudeRequest) async throws
    -> (head: ClaudeResponseHead, errorBody: Data?, lines: AsyncThrowingStream<String, any Error>) {
        switch next(request) {
        case .stream(let lines):
            return (ClaudeResponseHead(status: 200), nil, AsyncThrowingStream { c in
                for line in lines { c.yield(line) }
                c.finish()
            })
        case .status(let code, let text, let retry):
            return (ClaudeResponseHead(status: code, retryAfter: retry), Data(text.utf8),
                    AsyncThrowingStream { $0.finish() })
        case .json(let text):
            return (ClaudeResponseHead(status: 200), nil, AsyncThrowingStream { c in
                c.yield(text)
                c.finish()
            })
        case .failure(let code): throw URLError(code)
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Server-sent events as Anthropic streams them.
enum ClaudeSSE {
    static func data(_ json: String) -> String { "data: \(json)" }

    static func text(_ index: Int = 0, _ chunks: [String]) -> [String] {
        ["event: content_block_start",
         data(#"{"type":"content_block_start","index":\#(index),"content_block":{"type":"text","text":""}}"#)]
            + chunks.map { data(#"{"type":"content_block_delta","index":\#(index),"delta":{"type":"text_delta","text":\#(quoted($0))}}"#) }
            + [data(#"{"type":"content_block_stop","index":\#(index)}"#)]
    }

    static func thinking(_ index: Int = 0, signature: String) -> [String] {
        [data(#"{"type":"content_block_start","index":\#(index),"content_block":{"type":"thinking","thinking":"","signature":""}}"#),
         data(#"{"type":"content_block_delta","index":\#(index),"delta":{"type":"signature_delta","signature":\#(quoted(signature))}}"#),
         data(#"{"type":"content_block_stop","index":\#(index)}"#)]
    }

    static func toolUse(_ index: Int, id: String, name: String, input: [String]) -> [String] {
        [data(#"{"type":"content_block_start","index":\#(index),"content_block":{"type":"tool_use","id":\#(quoted(id)),"name":\#(quoted(name)),"input":{}}}"#)]
            + input.map { data(#"{"type":"content_block_delta","index":\#(index),"delta":{"type":"input_json_delta","partial_json":\#(quoted($0))}}"#) }
            + [data(#"{"type":"content_block_stop","index":\#(index)}"#)]
    }

    static func end(_ reason: String = "end_turn") -> [String] {
        [data(#"{"type":"message_delta","delta":{"stop_reason":\#(quoted(reason))},"usage":{"output_tokens":5}}"#),
         data(#"{"type":"message_stop"}"#)]
    }

    static let start = [data(#"{"type":"message_start","message":{"id":"msg_1","role":"assistant","content":[]}}"#)]

    /// A whole answer of text chunks.
    static func answer(_ chunks: [String], reason: String = "end_turn") -> [String] {
        start + text(0, chunks) + end(reason)
    }

    static func quoted(_ s: String) -> String {
        String(decoding: try! JSONEncoder().encode(s), as: UTF8.self)
    }
}

/// The errors a generator or session reported through its failure callback.
final class ClaudeFailureLog: Sendable {
    private let value = Mutex<[LanguageError]>([])
    private let successes = Mutex(0)
    var all: [LanguageError] { value.withLock { $0 } }
    var succeeded: Int { successes.withLock { $0 } }
    var record: @Sendable (LanguageError) -> Void { { [self] error in value.withLock { $0.append(error) } } }
    var success: @Sendable () -> Void { { [self] in successes.withLock { $0 += 1 } } }
}
