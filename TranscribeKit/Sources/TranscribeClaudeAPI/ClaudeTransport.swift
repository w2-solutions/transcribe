import Foundation
import TranscribeCore

/// One request to Anthropic's API. The key travels only in the `x-api-key` header, never in a URL or a log.
public struct ClaudeRequest: Sendable {
    public enum Method: String, Sendable { case get = "GET", post = "POST" }
    public var method: Method
    /// "/v1/messages", "/v1/models?limit=100".
    public var path: String
    public var body: Data?
    public var apiKey: String

    public init(method: Method, path: String, body: Data? = nil, apiKey: String) {
        self.method = method; self.path = path; self.body = body; self.apiKey = apiKey
    }
}

/// What came back before the body: the status and the headers Transcribe reads.
public struct ClaudeResponseHead: Sendable, Equatable {
    public var status: Int
    /// `retry-after`, in seconds, when the answer gave one.
    public var retryAfter: TimeInterval?

    public init(status: Int, retryAfter: TimeInterval? = nil) { self.status = status; self.retryAfter = retryAfter }
}

/// The only way Transcribe reaches api.anthropic.com. The real one is `URLSessionClaudeTransport`; tests script one.
public protocol ClaudeTransport: Sendable {
    /// A small JSON answer.
    func send(_ request: ClaudeRequest) async throws -> (ClaudeResponseHead, Data)
    /// A streamed answer, line by line. A status other than 200 comes with the whole body in `errorBody` and no
    /// lines.
    func stream(_ request: ClaudeRequest) async throws
    -> (head: ClaudeResponseHead, errorBody: Data?, lines: AsyncThrowingStream<String, any Error>)
}

/// URLSession to Anthropic: an ephemeral session with no cookies, cache or stored credentials, HTTPS only (the
/// base URL is fixed), on any network the system allows (a summary by hand may run on mobile data, as Download Now
/// does).
public final class URLSessionClaudeTransport: ClaudeTransport {
    private let session: URLSession

    public init(idleTimeout: TimeInterval = 120) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = idleTimeout
        config.timeoutIntervalForResource = 1_800
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    deinit { session.invalidateAndCancel() }

    func urlRequest(_ r: ClaudeRequest) -> URLRequest {
        var request = URLRequest(url: URL(string: r.path, relativeTo: ClaudeWire.baseURL)!)
        request.httpMethod = r.method.rawValue
        request.httpBody = r.body
        request.setValue(r.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(ClaudeWire.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("application/json", forHTTPHeaderField: "accept")
        return request
    }

    static func head(_ response: URLResponse) -> ClaudeResponseHead {
        let http = response as? HTTPURLResponse
        let retry = (http?.value(forHTTPHeaderField: "retry-after")).flatMap(TimeInterval.init)
        return ClaudeResponseHead(status: http?.statusCode ?? 0, retryAfter: retry)
    }

    public func send(_ request: ClaudeRequest) async throws -> (ClaudeResponseHead, Data) {
        let (data, response) = try await session.data(for: urlRequest(request))
        return (Self.head(response), data)
    }

    public func stream(_ request: ClaudeRequest) async throws
    -> (head: ClaudeResponseHead, errorBody: Data?, lines: AsyncThrowingStream<String, any Error>) {
        let (bytes, response) = try await session.bytes(for: urlRequest(request))
        let head = Self.head(response)
        guard head.status == 200 else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 65_536 { break }
            }
            return (head, body, AsyncThrowingStream { $0.finish() })
        }
        let lines = AsyncThrowingStream<String, any Error> { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (head, nil, lines)
    }
}

/// Maps what Anthropic answers to `LanguageError` (`summaries-engine.md` "`LanguageError` carries no text"): only a
/// case and a number leave this module, never a message from the API.
public enum ClaudeErrors {
    /// Codes of `.other(code:)` made here: an HTTP status is `httpBase + status`.
    public enum Code {
        public static let httpBase = 29_000
        /// The stream ended without `message_stop`.
        public static let endedEarly = 29_901
        /// An error event inside the stream that names no known type.
        public static let streamError = 29_902
    }

    /// An answer that was not 200.
    public static func map(_ head: ClaudeResponseHead, body: Data?, now: Date = Date(),
                           contextSize: Int) -> LanguageError {
        let facts: (type: String?, credit: Bool) = body.map { ClaudeWire.errorFacts($0) } ?? (type: nil, credit: false)
        switch head.status {
        case 401, 403: return .unavailable(.keyRejected)
        case 400 where facts.credit, 402: return .unavailable(.outOfCredit)
        case 404: return .unavailable(.modelNotDownloaded)
        case 413: return .contextExceeded(limit: contextSize, used: 0)
        case 429: return .rateLimited(until: now.addingTimeInterval(head.retryAfter ?? 60))
        case 529: return .rateLimited(until: now.addingTimeInterval(head.retryAfter ?? 30))
        case 408, 504: return .timeout
        default:
            if facts.type == "request_too_large" { return .contextExceeded(limit: contextSize, used: 0) }
            return .other(code: Code.httpBase + head.status)
        }
    }

    /// An `error` event inside a stream.
    public static func map(streamError type: String, now: Date = Date()) -> LanguageError {
        switch type {
        case "overloaded_error", "rate_limit_error": .rateLimited(until: now.addingTimeInterval(30))
        case "authentication_error", "permission_error": .unavailable(.keyRejected)
        case "billing_error": .unavailable(.outOfCredit)
        case "timeout_error": .timeout
        default: .other(code: Code.streamError)
        }
    }

    /// Anything a call can throw on the way (URLSession, cancellation).
    public static func map(_ error: any Error) -> LanguageError {
        if let error = error as? LanguageError { return error }
        if error is CancellationError { return .cancelled }
        if let url = error as? URLError {
            switch url.code {
            case .cancelled: return .cancelled
            case .timedOut: return .timeout
            default: return .other(code: url.code.rawValue)
            }
        }
        return LanguageError(error)
    }
}

/// Streams one answer: its text snapshots, ending with the whole answer's blocks. Throws only `LanguageError`.
enum ClaudeCall {
    /// What a finished call made.
    struct Answer: Sendable {
        var builder: ClaudeWire.BlockBuilder
        var text: String { builder.text }
    }

    /// Runs the request, giving each text snapshot (the whole text so far) to `yield`, and returns the answer once
    /// the stream ends. A refusal throws `.refusal`.
    static func run(_ request: ClaudeRequest, transport: any ClaudeTransport, contextSize: Int,
                    yield: @Sendable (String) -> Void) async throws -> Answer {
        do {
            try Task.checkCancellation()
            let (head, errorBody, lines) = try await transport.stream(request)
            guard head.status == 200 else {
                throw ClaudeErrors.map(head, body: errorBody, contextSize: contextSize)
            }
            var builder = ClaudeWire.BlockBuilder()
            var finished = false
            for try await line in lines {
                guard let event = ClaudeWire.event(fromLine: Substring(line)) else { continue }
                if case .error(let type) = event { throw ClaudeErrors.map(streamError: type) }
                if case .done = event { finished = true }
                if let text = builder.take(event) { yield(text) }
            }
            try Task.checkCancellation()
            if builder.stopReason == "refusal" { throw LanguageError.refusal }
            guard finished else { throw LanguageError.other(code: ClaudeErrors.Code.endedEarly) }
            return Answer(builder: builder)
        } catch {
            throw ClaudeErrors.map(error)
        }
    }
}
