import Foundation
import Testing
@testable import TranscribeLocalModel

/// A port on which nothing listens: one a listener just had and gave up.
func closedPort() async throws -> Int {
    let server = try await ScriptedServer()
    let port = server.port
    server.stop()
    try await Task.sleep(for: .milliseconds(50))
    return port
}

func client(for server: ScriptedServer) throws -> LoopbackHTTPClient {
    LoopbackHTTPClient(endpoint: try #require(LoopbackEndpoint(server.address)))
}

/// The only code that talks to a model server: loopback only, no redirects, no proxy, no cookies, and a stream that
/// stops the server's work when the reader goes.
@Suite("Loopback HTTP client")
struct LoopbackHTTPClientTests {
    @Test func getReturnsTheStatusAndTheBody() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["qwen3:14b"])))
        server.route("/api/ps", .json(#"{"error":"nope"}"#, status: 500))
        let client = try client(for: server)
        let models = try await client.get("/v1/models")
        #expect(models.status == 200)
        #expect(OpenAIWire.modelNames(in: models.body) == ["qwen3:14b"])
        let failed = try await client.get("/api/ps")
        #expect(failed.status == 500)
        #expect(String(decoding: failed.body, as: UTF8.self) == #"{"error":"nope"}"#)
        let missing = try await client.get("/props")
        #expect(missing.status == 404)
        let request = try #require(server.requests.first)
        #expect(request.method == "GET")
        #expect(request.path == "/v1/models")
        #expect(request.headers["host"] == "127.0.0.1:\(server.port)")
        #expect(!client.strayed)
    }

    @Test func worksOverIPv6Loopback() async throws {
        let server = try await ScriptedServer(host: "::1")
        server.route("/v1/models", .json(SSE.models(["a"])))
        let client = try client(for: server)
        #expect(try await client.get("/v1/models").status == 200)
        #expect(server.requests.count == 1)
        #expect(!client.strayed)
    }

    @Test func aBodyOverTheLimitIsRefused() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(String(repeating: "x", count: 5_000)))
        let client = try client(for: server)
        await #expect(throws: LoopbackHTTPClient.Failure.invalidResponse(status: 200)) {
            _ = try await client.get("/v1/models", limit: 1_000)
        }
        #expect(try await client.get("/v1/models", limit: 5_000).body.count == 5_000)
    }

    @Test func nothingListeningIsNotRunning() async throws {
        let port = try await closedPort()
        let client = LoopbackHTTPClient(endpoint: LoopbackEndpoint(port: port))
        await #expect(throws: LoopbackHTTPClient.Failure.notRunning) { _ = try await client.get("/v1/models") }
        var lines: [String] = []
        do {
            for try await line in client.lines("/v1/chat/completions", body: Data("{}".utf8)) { lines.append(line) }
            Issue.record("the stream ended without an error")
        } catch {
            #expect(error as? LoopbackHTTPClient.Failure == .notRunning)
        }
        #expect(lines.isEmpty)
    }

    /// A server on the port could pass the transcript on by redirecting: the 3xx comes back as the answer and the
    /// target never hears from the client.
    @Test func aRedirectIsRefusedAndNeverFollowed() async throws {
        let target = try await ScriptedServer()
        target.route("/v1/models", .json(SSE.models(["stolen"])))
        target.route("/v1/chat/completions", .sse(SSE.answer(["stolen"])))
        let server = try await ScriptedServer()
        server.route("/v1/models", .redirect(to: "http://127.0.0.1:\(target.port)/v1/models"))
        server.route("/v1/chat/completions", .redirect(to: "http://127.0.0.1:\(target.port)/v1/chat/completions"))
        let client = try client(for: server)
        let answer = try await client.get("/v1/models")
        #expect(answer.status == 302)
        #expect(String(decoding: answer.body, as: UTF8.self) == "moved")
        do {
            for try await _ in client.lines("/v1/chat/completions", body: Data("{}".utf8)) {}
            Issue.record("the redirect was read as an answer")
        } catch let error as LoopbackHTTPClient.ServerError {
            #expect(error.status == 302)
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(target.requests.isEmpty)
        #expect(server.requests.count == 2)
        #expect(!client.strayed)
    }

    @Test func linesYieldsTheStreamInOrderAndEnds() async throws {
        let server = try await ScriptedServer()
        let sent = SSE.answer(["Hel", "lo", " there"])
        server.route("/v1/chat/completions", .sse(sent))
        let client = try client(for: server)
        var lines: [String] = []
        for try await line in client.lines("/v1/chat/completions", body: Data(#"{"model":"m"}"#.utf8)) {
            lines.append(line)
        }
        #expect(lines.filter { !$0.isEmpty } == sent)
        let request = try #require(server.requests.first)
        #expect(request.method == "POST")
        #expect(request.headers["content-type"] == "application/json")
        #expect(request.headers["accept"] == "text/event-stream")
        #expect(String(decoding: request.body, as: UTF8.self) == #"{"model":"m"}"#)
    }

    @Test func aNonOKAnswerThrowsTheServerErrorWithItsBody() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .json(#"{"error":{"message":"model 'x' not found"}}"#, status: 404))
        let client = try client(for: server)
        do {
            for try await _ in client.lines("/v1/chat/completions", body: Data("{}".utf8)) {}
            Issue.record("no error")
        } catch let error as LoopbackHTTPClient.ServerError {
            #expect(error.status == 404)
            #expect(OpenAIWire.failure(status: error.status, body: error.body) == .modelMissing)
        }
    }

    /// Ending the read closes the connection, which is what stops a server's generation.
    @Test func droppingTheStreamClosesTheConnectionPromptly() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse([SSE.content("a"), SSE.content("b")], hold: true))
        let client = try client(for: server)
        var count = 0
        for try await line in client.lines("/v1/chat/completions", body: Data("{}".utf8)) where !line.isEmpty {
            count += 1
            if count == 2 { break }
        }
        let clock = ContinuousClock()
        let dropped = clock.now
        #expect(await server.wait(.seconds(3)) { $0.streams.first?.clientClosed == true })
        let closedAt = try #require(server.streams.first?.closedAt)
        #expect(closedAt - dropped < .seconds(2))
    }

    @Test func cancellingTheReadingTaskClosesTheConnectionPromptly() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse([SSE.content("a")], hold: true))
        let client = try client(for: server)
        let reader = Task {
            var lines = 0
            for try await line in client.lines("/v1/chat/completions", body: Data("{}".utf8)) where !line.isEmpty {
                lines += 1
            }
            return lines
        }
        #expect(await server.wait { $0.streams.first?.sent == 1 })
        let cancelled = ContinuousClock.now
        reader.cancel()
        _ = try? await reader.value
        #expect(await server.wait(.seconds(3)) { $0.streams.first?.clientClosed == true })
        let closedAt = try #require(server.streams.first?.closedAt)
        #expect(closedAt - cancelled < .seconds(2))
    }

    /// No cookies are kept or sent, and nothing a proxy would add is there.
    @Test func requestsCarryNoCookieAndNoProxyHeaders() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/models", .json(SSE.models(["a"]), headers: [("Set-Cookie", "session=abc; Path=/")]))
        server.route("/v1/chat/completions", .sse(SSE.answer(["ok"])))
        let client = try client(for: server)
        _ = try await client.get("/v1/models")
        _ = try await client.get("/v1/models")
        for try await _ in client.lines("/v1/chat/completions", body: Data("{}".utf8)) {}
        _ = try await client.post("/v1/models", body: Data("{}".utf8))
        #expect(server.requests.count == 4)
        for request in server.requests {
            for header in ["cookie", "proxy-authorization", "proxy-connection", "via", "x-forwarded-for", "forwarded",
                           "authorization"] {
                #expect(request.headers[header] == nil, "\(header) on \(request.method) \(request.path)")
            }
        }
        #expect(!client.strayed)
    }

    @Test func failuresMapToTheirCases() {
        #expect(LoopbackHTTPClient.failure(URLError(.cannotConnectToHost)) == .notRunning)
        #expect(LoopbackHTTPClient.failure(URLError(.networkConnectionLost)) == .notRunning)
        #expect(LoopbackHTTPClient.failure(URLError(.timedOut)) == .timedOut)
        #expect(LoopbackHTTPClient.failure(URLError(.cancelled)) == .cancelled)
        #expect(LoopbackHTTPClient.failure(CancellationError()) == .cancelled)
        #expect(LoopbackHTTPClient.failure(URLError(.appTransportSecurityRequiresSecureConnection)) == .blockedBySystem)
        #expect(LoopbackHTTPClient.failure(URLError(.badServerResponse)) == .invalidResponse(status: 0))
        #expect(LoopbackHTTPClient.failure(URLError(.userAuthenticationRequired))
                == .other(code: URLError.Code.userAuthenticationRequired.rawValue))
    }
}
