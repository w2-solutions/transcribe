import Foundation
import Network
import Synchronization

/// A small HTTP/1.1 server for the tests, on this Mac's loopback with a port the system chooses (tests run in
/// parallel, so never a fixed one). Every request is recorded; each path answers from a script: plain JSON (or any
/// body) with a status, a redirect, or a streamed answer (server-sent events, chunked) sent a line at a time with a
/// small delay, which can be held open until the client goes away or cut off without its last chunk. Every answer
/// says `Connection: close`, so each request has its own connection. A path with no script answers 404.
final class ScriptedServer: @unchecked Sendable {
    struct Request: Sendable {
        var method: String
        var path: String
        /// Header names in lower case.
        var headers: [String: String]
        var body: Data

        var json: [String: Any]? { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] }
    }

    enum Reply: Sendable {
        /// A whole body with a status.
        case body(status: Int, contentType: String, body: String, headers: [(String, String)])
        /// A streamed answer: each line is sent as its own chunk followed by a blank line (`data: …\n\n`).
        case stream(Stream)

        static func json(_ body: String, status: Int = 200, headers: [(String, String)] = []) -> Reply {
            .body(status: status, contentType: "application/json", body: body, headers: headers)
        }

        static func html(_ body: String, status: Int = 200) -> Reply {
            .body(status: status, contentType: "text/html", body: body, headers: [])
        }

        static func redirect(to location: String) -> Reply {
            .body(status: 302, contentType: "text/plain", body: "moved", headers: [("Location", location)])
        }

        static func sse(_ lines: [String], delay: Duration = .milliseconds(5), hold: Bool = false,
                        cutOff: Bool = false) -> Reply {
            .stream(Stream(lines: lines, delay: delay, hold: hold, cutOff: cutOff))
        }
    }

    struct Stream: Sendable {
        var lines: [String]
        var delay: Duration
        /// After the last line, keep the connection open (sending nothing) until the client closes it.
        var hold: Bool
        /// After the last line, close the connection without the chunked body's last chunk.
        var cutOff: Bool
    }

    /// What happened to one streamed answer.
    struct StreamLog: Sendable {
        var path: String
        var sent = 0
        var total: Int
        /// The client closed the connection before the server was done with it.
        var clientClosed = false
        var closedAt: ContinuousClock.Instant?
    }

    /// Replies for requests whose JSON body matches a predicate, tried before the path's plain replies.
    struct Condition: Sendable {
        var matches: @Sendable ([String: Any]) -> Bool
        var replies: [Reply]
    }

    private struct State {
        var routes: [String: [Reply]] = [:]
        var conditions: [String: [Condition]] = [:]
        var requests: [Request] = []
        var streams: [StreamLog] = []
        var connections: [NWConnection] = []
    }

    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "scripted-server")
    private var listener: NWListener?
    /// The port the system chose.
    private(set) var port: Int = 0
    let host: String

    /// `host` is `127.0.0.1` or `::1`. `port` nil lets the system choose.
    init(host: String = "127.0.0.1", port: Int? = nil) async throws {
        self.host = host
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let nwPort = port.flatMap { NWEndpoint.Port(rawValue: UInt16($0)) } ?? .any
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: nwPort)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        let ready: Int = try await withCheckedThrowingContinuation { continuation in
            let resumed = Mutex(false)
            listener.stateUpdateHandler = { state in
                let value: Result<Int, any Error>?
                switch state {
                case .ready: value = .success(Int(listener.port?.rawValue ?? 0))
                case .failed(let error): value = .failure(error)
                case .cancelled: value = .failure(CancellationError())
                default: value = nil
                }
                guard let value, resumed.withLock({ was in defer { was = true }; return !was }) else { return }
                continuation.resume(with: value)
            }
            listener.start(queue: queue)
        }
        self.port = ready
    }

    deinit { listener?.cancel() }

    /// The address a provider is given.
    var address: String { host == "::1" ? "http://[::1]:\(port)" : "http://127.0.0.1:\(port)" }

    /// Stops listening and closes every open connection: the port then refuses connections.
    func stop() {
        listener?.cancel()
        let open = state.withLock { s in defer { s.connections = [] }; return s.connections }
        for connection in open { connection.cancel() }
    }

    // MARK: Script

    /// Replies for a path, used in order; the last one repeats.
    func route(_ path: String, _ replies: Reply...) {
        state.withLock { $0.routes[path] = replies }
    }

    func route(_ path: String, replies: [Reply]) {
        state.withLock { $0.routes[path] = replies }
    }

    /// Replies for requests to a path whose JSON body `matches`, used in order (the last one repeats). Conditions
    /// are tried in the order they were added, before the path's plain replies; a body that is not a JSON object
    /// matches none.
    func route(_ path: String, when matches: @escaping @Sendable ([String: Any]) -> Bool, _ replies: Reply...) {
        state.withLock { $0.conditions[path, default: []].append(Condition(matches: matches, replies: replies)) }
    }

    func clearRoute(_ path: String) {
        state.withLock {
            $0.routes.removeValue(forKey: path)
            $0.conditions.removeValue(forKey: path)
        }
    }

    var requests: [Request] { state.withLock { $0.requests } }

    func requests(to path: String) -> [Request] { requests.filter { $0.path == path } }

    var streams: [StreamLog] { state.withLock { $0.streams } }

    /// Waits until `condition` holds, checking every 10 ms, for at most `timeout`.
    func wait(_ timeout: Duration = .seconds(5), until condition: @Sendable (ScriptedServer) -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition(self) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition(self)
    }

    private func reply(for path: String, body: [String: Any]?) -> Reply? {
        state.withLock { s in
            if let body, let conditions = s.conditions[path],
               let at = conditions.firstIndex(where: { $0.matches(body) && !$0.replies.isEmpty }) {
                let first = conditions[at].replies[0]
                if conditions[at].replies.count > 1 { s.conditions[path]?[at].replies.removeFirst() }
                return first
            }
            guard var replies = s.routes[path], let first = replies.first else { return nil }
            if replies.count > 1 {
                replies.removeFirst()
                s.routes[path] = replies
            }
            return first
        }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        state.withLock { $0.connections.append(connection) }
        connection.start(queue: queue)
        Task { await self.serve(connection) }
    }

    private func serve(_ connection: NWConnection) async {
        defer { connection.cancel() }
        guard let request = await readRequest(connection) else { return }
        state.withLock { $0.requests.append(request) }
        let path = request.path.split(separator: "?").first.map(String.init) ?? request.path
        switch reply(for: path, body: request.json) {
        case nil:
            await send(connection, Self.head(status: 404, headers: [("Content-Type", "application/json"),
                                                                    ("Content-Length", "21")])
                       + Data(#"{"error":"not found"}"#.utf8))
        case .body(let status, let contentType, let body, let extra):
            let bytes = Data(body.utf8)
            await send(connection, Self.head(status: status, headers: [("Content-Type", contentType),
                                                                       ("Content-Length", "\(bytes.count)")] + extra)
                       + bytes)
        case .stream(let stream):
            await serveStream(stream, path: path, on: connection)
        }
    }

    private func serveStream(_ stream: Stream, path: String, on connection: NWConnection) async {
        let index = state.withLock { s in
            s.streams.append(StreamLog(path: path, total: stream.lines.count))
            return s.streams.count - 1
        }
        // The client sends nothing more, so a read ends only when it closes the connection.
        let closed = Mutex(false)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, isComplete, error in
            guard isComplete || error != nil else { return }
            closed.withLock { $0 = true }
            self?.state.withLock { s in
                if s.streams[index].closedAt == nil {
                    s.streams[index].clientClosed = true
                    s.streams[index].closedAt = .now
                }
            }
        }
        guard await send(connection, Self.head(status: 200, headers: [("Content-Type", "text/event-stream"),
                                                                       ("Transfer-Encoding", "chunked")])) else { return }
        for line in stream.lines {
            if closed.withLock({ $0 }) { return }
            try? await Task.sleep(for: stream.delay)
            if closed.withLock({ $0 }) { return }
            guard await send(connection, Self.chunk(line + "\n\n")) else { return }
            state.withLock { $0.streams[index].sent += 1 }
        }
        if stream.cutOff { return }
        if stream.hold {
            // Until the client goes, or 30 s as a backstop.
            for _ in 0..<3_000 where !closed.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
            return
        }
        await send(connection, Data("0\r\n\r\n".utf8))
        // Give the client a moment to read the end before the connection closes.
        try? await Task.sleep(for: .milliseconds(20))
    }

    private func readRequest(_ connection: NWConnection) async -> Request? {
        var buffer = Data()
        let separator = Data("\r\n\r\n".utf8)
        while true {
            if let end = buffer.range(of: separator) {
                guard let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { return nil }
                var lines = head.components(separatedBy: "\r\n")
                let first = lines.removeFirst().split(separator: " ")
                guard first.count >= 2 else { return nil }
                var headers: [String: String] = [:]
                for line in lines {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    headers[line[..<colon].lowercased()] = line[line.index(after: colon)...]
                        .trimmingCharacters(in: .whitespaces)
                }
                let length = Int(headers["content-length"] ?? "0") ?? 0
                var body = Data(buffer[end.upperBound...])
                while body.count < length {
                    guard let more = await receive(connection) else { return nil }
                    body.append(more)
                }
                return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: body)
            }
            guard let more = await receive(connection) else { return nil }
            buffer.append(more)
        }
    }

    private func receive(_ connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else {
                    _ = isComplete
                    _ = error
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    @discardableResult
    private func send(_ connection: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }

    private static func head(status: Int, headers: [(String, String)]) -> Data {
        let reason = switch status {
        case 200: "OK"
        case 302: "Found"
        case 400: "Bad Request"
        case 404: "Not Found"
        case 429: "Too Many Requests"
        case 500: "Internal Server Error"
        case 503: "Service Unavailable"
        default: "Status"
        }
        var text = "HTTP/1.1 \(status) \(reason)\r\n"
        for (name, value) in headers + [("Connection", "close")] { text += "\(name): \(value)\r\n" }
        return Data((text + "\r\n").utf8)
    }

    private static func chunk(_ text: String) -> Data {
        let bytes = Data(text.utf8)
        return Data((String(bytes.count, radix: 16) + "\r\n").utf8) + bytes + Data("\r\n".utf8)
    }
}

/// The lines of an OpenAI-compatible stream, as the servers write them.
enum SSE {
    static func data(_ object: [String: Any]) -> String {
        let json = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return "data: " + String(decoding: json, as: UTF8.self)
    }

    static func content(_ text: String) -> String {
        data(["id": "c", "object": "chat.completion.chunk",
              "choices": [["index": 0, "delta": ["role": "assistant", "content": text], "finish_reason": NSNull()]]])
    }

    /// Ollama's separate reasoning field.
    static func reasoning(_ text: String) -> String {
        data(["choices": [["index": 0, "delta": ["role": "assistant", "content": "", "reasoning": text],
                           "finish_reason": NSNull()]]])
    }

    /// LM Studio's and llama.cpp's separate reasoning field.
    static func reasoningContent(_ text: String) -> String {
        data(["choices": [["index": 0, "delta": ["reasoning_content": text], "finish_reason": NSNull()]]])
    }

    static func finish(_ reason: String = "stop") -> String {
        data(["choices": [["index": 0, "delta": [String: Any](), "finish_reason": reason]]])
    }

    static func usage(prompt: Int, completion: Int) -> String {
        data(["choices": [Any](), "usage": ["prompt_tokens": prompt, "completion_tokens": completion,
                                            "total_tokens": prompt + completion]])
    }

    static let done = "data: [DONE]"

    /// A part of a tool call, as a delta's `tool_calls` entry. A whole call has its id, name and all of its
    /// arguments; a later part of one has only more `args`. A nil `index` leaves the field out.
    static func toolCall(index: Int? = 0, id: String? = nil, name: String? = nil, args: String = "") -> String {
        var function: [String: Any] = ["arguments": args]
        if let name { function["name"] = name }
        var call: [String: Any] = ["function": function]
        if let index { call["index"] = index }
        if let id { call["id"] = id; call["type"] = "function" }
        return data(["choices": [["index": 0, "delta": ["role": "assistant", "tool_calls": [call]],
                                  "finish_reason": NSNull()]]])
    }

    /// A round that only calls tools: each call whole in its own chunk, then the `tool_calls` finish.
    static func calls(_ calls: [(name: String, args: String)], finish reason: String = "tool_calls") -> [String] {
        calls.enumerated().map { toolCall(index: $0.offset, id: "call_\($0.offset)", name: $0.element.name,
                                          args: $0.element.args) }
            + [finish(reason), usage(prompt: 10, completion: 5), done]
    }

    /// A whole answer: its text in pieces, the finish, the usage and `[DONE]`.
    static func answer(_ pieces: [String], finish reason: String = "stop") -> [String] {
        pieces.map(content) + [finish(reason), usage(prompt: 10, completion: pieces.count), done]
    }

    /// A model list as `GET /v1/models` answers it.
    static func models(_ names: [String]) -> String {
        let data = names.map { ["id": $0, "object": "model", "owned_by": "library"] }
        let json = try! JSONSerialization.data(withJSONObject: ["object": "list", "data": data], options: [.sortedKeys])
        return String(decoding: json, as: UTF8.self)
    }
}
