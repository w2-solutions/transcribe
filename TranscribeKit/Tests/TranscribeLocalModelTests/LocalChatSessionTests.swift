import Foundation
import Testing
import TranscribeCore
@testable import TranscribeLocalModel

/// A chat over a transcript on a local server: the session holds the conversation and sends it all with each
/// question; an answer that fails or is stopped leaves nothing half done behind.
@Suite("Local chat session")
struct LocalChatSessionTests {
    static let profile = LocalModelProfile(model: "qwen3:14b", serverContext: 8_192)

    static func session(_ server: ScriptedServer, history: [ChatExchange] = [],
                        failures: FailureLog = FailureLog()) throws -> LocalChatSession {
        LocalChatSession(client: try client(for: server), profile: profile,
                         instructions: "Answer from this transcript: Priya booked the Harbourside Hall.",
                         history: history, onFailure: failures.record)
    }

    /// The messages a request sent, each with its string fields (a tool message's or a call's other fields are
    /// left out: `LocalChatToolLoopTests` reads those).
    static func messages(_ request: ScriptedServer.Request?) -> [[String: String]] {
        let all = (request?.json?["messages"] as? [[String: Any]]) ?? []
        return all.map { $0.compactMapValues { $0 as? String } }
    }

    @Test func theInstructionsAreTheSystemMessageAndHistoryComesFirst() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse(SSE.answer(["The ", "Harbourside Hall."])))
        let session = try Self.session(server, history: [ChatExchange(question: "Who spoke?", answer: "Priya.")])
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error == nil)
        #expect(snapshots.last == "The Harbourside Hall.")
        // Each snapshot is the whole answer so far.
        for (earlier, later) in zip(snapshots, snapshots.dropFirst()) { #expect(later.hasPrefix(earlier)) }
        let sent = Self.messages(server.requests.first)
        #expect(sent == [
            ["role": "system", "content": "Answer from this transcript: Priya booked the Harbourside Hall."],
            ["role": "user", "content": "Who spoke?"], ["role": "assistant", "content": "Priya."],
            ["role": "user", "content": "Which venue?"],
        ])
        let body = try #require(server.requests.first?.json)
        #expect(body["max_tokens"] as? Int == 200)
        // The server's own sampling for a chat.
        #expect(body["temperature"] == nil && body["top_p"] == nil && body["seed"] == nil)
        #expect(session.info.kind == .localServer)
        #expect(session.info.modelID == "qwen3:14b")
    }

    @Test func aFinishedAnswerIsKeptForTheNextQuestion() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions",
                     .sse(SSE.answer(["<think>hidden</think>", "The Harbourside Hall."])),
                     .sse(SSE.answer(["On the 14th of March."])))
        let session = try Self.session(server)
        let start = try await session.transcriptTokens()
        _ = await collect(session.respond(to: "Which venue?", maxResponseTokens: nil))
        let afterOne = try await session.transcriptTokens()
        #expect(afterOne > start)
        let (snapshots, _) = await collect(session.respond(to: "When?", maxResponseTokens: nil))
        #expect(snapshots.last == "On the 14th of March.")
        #expect(try await session.transcriptTokens() > afterOne)
        let second = Self.messages(server.requests.last)
        #expect(second.map { $0["role"] ?? "" } == ["system", "user", "assistant", "user"])
        // The kept answer is the visible one: no thinking goes back to the model.
        #expect(second[1] == ["role": "user", "content": "Which venue?"])
        #expect(second[2] == ["role": "assistant", "content": "The Harbourside Hall."])
        #expect(second[3] == ["role": "user", "content": "When?"])
        #expect(session.heldMessages.count == 5)
        #expect(session.heldMessages.last == .init(role: .assistant, content: "On the 14th of March."))
    }

    @Test func aFailedAnswerLeavesNoHalfExchange() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions",
                     .sse([SSE.content("Partly"), #"data: {"error":{"message":"server busy"}}"#]),
                     .sse([SSE.content("Cut")]))
        let failures = FailureLog()
        let session = try Self.session(server, failures: failures)
        let held = session.heldMessages
        let tokens = try await session.transcriptTokens()
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: nil))
        #expect(snapshots == ["Partly"])
        #expect(error as? LanguageError == .busy)
        #expect(session.heldMessages == held)
        let (_, ended) = await collect(session.respond(to: "Which venue?", maxResponseTokens: nil))
        #expect(ended as? LanguageError == .other(code: LocalErrors.Code.endedEarly))
        #expect(session.heldMessages == held)
        #expect(try await session.transcriptTokens() == tokens)
        #expect(failures.all == [.busy, .other(code: LocalErrors.Code.endedEarly)])
    }

    @Test func aStoppedAnswerLeavesNoHalfExchangeAndClosesTheConnection() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse([SSE.content("Thinking out loud")], hold: true))
        let failures = FailureLog()
        let session = try Self.session(server, failures: failures)
        let held = session.heldMessages
        let reader = Task { await collect(session.respond(to: "Which venue?", maxResponseTokens: nil)) }
        #expect(await server.wait { $0.streams.first?.sent == 1 })
        try await Task.sleep(for: .milliseconds(50))
        reader.cancel()
        _ = await reader.value
        #expect(await server.wait(.seconds(3)) { $0.streams.first?.clientClosed == true })
        try await Task.sleep(for: .milliseconds(100))
        #expect(session.heldMessages == held)
        // A stop is not a failure worth telling the provider about.
        #expect(failures.all.isEmpty)
    }

    @Test func countsTokensByTheEstimate() async throws {
        let server = try await ScriptedServer()
        let session = try Self.session(server, history: [ChatExchange(question: "Q", answer: "A")])
        #expect(try await session.countTokens("hello there") == LocalTokenEstimate.message("hello there"))
        let expected = LocalTokenEstimate.message("Answer from this transcript: Priya booked the Harbourside Hall.")
            + LocalTokenEstimate.message("Q") + LocalTokenEstimate.message("A")
        #expect(try await session.transcriptTokens() == expected)
        session.prewarm()
        try await Task.sleep(for: .milliseconds(50))
        #expect(server.requests.isEmpty, "prewarm sends nothing")
    }
}
