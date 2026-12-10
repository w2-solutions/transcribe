import Foundation
import Synchronization

/// The only code in Transcribe that talks to a model server, and it can only talk to this Mac (`model-providers.md`
/// "Local servers are Mac only"):
/// - every URL is built from a `LoopbackEndpoint`, whose host is always a loopback address literal, so no name is
///   ever looked up;
/// - the session uses no proxy (an empty proxy dictionary, so the system's proxy and PAC settings are not read),
///   follows no redirect (a server on the port cannot send the transcript on to another address), and keeps no
///   cookies, cache or credentials;
/// - when a request finishes, the address it actually connected to is checked, and a client that ever reached
///   anything but loopback refuses every later request (`strayed`).
///
/// It cannot tell what the server does with the text: a proxy on localhost can pass it to a cloud API. Settings says
/// so.
final class LoopbackHTTPClient: Sendable {
    /// A failure before or outside the server's own answer.
    enum Failure: Error, Sendable, Equatable {
        /// Nothing is listening, or the connection dropped.
        case notRunning
        case timedOut
        case cancelled
        /// The body ran past the limit, a redirect was refused, or the answer was not HTTP.
        case invalidResponse(status: Int)
        /// macOS refused the connection before it was made (App Transport Security).
        case blockedBySystem
        /// A request of this client once connected to a non-loopback address; it sends nothing more.
        case strayed
        case other(code: Int)
    }

    let endpoint: LoopbackEndpoint
    private let session: URLSession
    private let watcher: ConnectionWatcher

    /// `idleTimeout`: how long a request may wait for its next bytes. A server loads the model on the first request,
    /// which can take a minute for a large one, and a long prompt is read before the first token is written.
    init(endpoint: LoopbackEndpoint, idleTimeout: TimeInterval = 300) {
        self.endpoint = endpoint
        let config = URLSessionConfiguration.ephemeral
        // Every kind of proxy is turned off by name: an empty dictionary alone is not documented to mean "none".
        config.connectionProxyDictionary = [
            "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0, "FTPEnable": 0,
            "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0,
        ]
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = idleTimeout
        // A summary of a long recording is many requests, each well under this.
        config.timeoutIntervalForResource = 3_600
        config.waitsForConnectivity = false
        config.allowsCellularAccess = false
        let watcher = ConnectionWatcher()
        self.watcher = watcher
        session = URLSession(configuration: config, delegate: watcher, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// Whether a request of this client ever connected to something other than this Mac.
    var strayed: Bool { watcher.strayed }

    /// A small JSON answer, such as the model list.
    func get(_ path: String, timeout: TimeInterval = 2, limit: Int = 1_048_576) async throws(Failure) -> (status: Int, body: Data) {
        var request = URLRequest(url: endpoint.url(path: path))
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await send(request, limit: limit)
    }

    /// A small JSON answer to a JSON body.
    func post(_ path: String, body: Data, timeout: TimeInterval = 2, limit: Int = 1_048_576) async throws(Failure) -> (status: Int, body: Data) {
        var request = URLRequest(url: endpoint.url(path: path))
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await send(request, limit: limit)
    }

    private func send(_ request: URLRequest, limit: Int) async throws(Failure) -> (status: Int, body: Data) {
        guard !watcher.strayed else { throw .strayed }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse(status: 0) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else {
                    bytes.task.cancel()
                    throw Failure.invalidResponse(status: http.statusCode)
                }
                data.append(byte)
            }
            return (http.statusCode, data)
        } catch {
            throw Self.failure(error)
        }
    }

    /// The lines of a streamed answer to a JSON body. A status other than 200 ends with `.server`, carrying the
    /// body's first bytes for the caller to classify (never to keep). Ending the stream early, or cancelling the
    /// task that reads it, closes the connection, which stops the server's generation.
    func lines(_ path: String, body: Data) -> AsyncThrowingStream<String, any Error> {
        var streaming = URLRequest(url: endpoint.url(path: path))
        streaming.httpMethod = "POST"
        streaming.httpBody = body
        streaming.setValue("application/json", forHTTPHeaderField: "Content-Type")
        streaming.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let request = streaming
        let session = session
        let watcher = watcher
        return AsyncThrowingStream(bufferingPolicy: .unbounded) { continuation in
            let task = Task {
                do {
                    guard !watcher.strayed else { throw Failure.strayed }
                    try Task.checkCancellation()
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse(status: 0) }
                    guard http.statusCode == 200 else {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count >= 16_384 { bytes.task.cancel(); break }
                        }
                        throw ServerError(status: http.statusCode, body: data)
                    }
                    for try await line in bytes.lines {
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch {
                    if let error = error as? ServerError {
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish(throwing: Self.failure(error))
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The server answered with an HTTP error. `body` is read once to classify the failure and then dropped.
    struct ServerError: Error, Sendable {
        let status: Int
        let body: Data
    }

    static func failure(_ error: any Error) -> Failure {
        if let failure = error as? Failure { return failure }
        if error is CancellationError { return .cancelled }
        guard let error = error as? URLError else { return .other(code: (error as NSError).code) }
        switch error.code {
        case .cancelled: return .cancelled
        case .timedOut: return .timedOut
        case .appTransportSecurityRequiresSecureConnection: return .blockedBySystem
        case .cannotConnectToHost, .networkConnectionLost, .cannotFindHost, .notConnectedToInternet,
             .secureConnectionFailed:
            return .notRunning
        case .httpTooManyRedirects, .redirectToNonExistentLocation, .badServerResponse, .cannotParseResponse:
            return .invalidResponse(status: 0)
        default: return .other(code: error.code.rawValue)
        }
    }
}

/// Refuses every redirect, and checks where each finished request really connected.
private final class ConnectionWatcher: NSObject, URLSessionTaskDelegate, Sendable {
    private let hasStrayed = Mutex(false)

    var strayed: Bool { hasStrayed.withLock { $0 } }

    /// Never follows a redirect: the 3xx itself comes back as the response, and the caller treats it as a failure.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        for transaction in metrics.transactionMetrics {
            guard let address = transaction.remoteAddress else { continue }
            if !LoopbackEndpoint.isLoopback(remoteAddress: address) {
                hasStrayed.withLock { $0 = true }
            }
        }
    }
}
