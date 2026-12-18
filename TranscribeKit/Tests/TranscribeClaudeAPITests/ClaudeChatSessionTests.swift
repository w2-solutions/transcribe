import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeClaudeAPI

/// A toolbox that answers from a script and counts its calls.
final class ScriptedToolbox: ChatToolbox {
    private let calls = Mutex<[String]>([])
    var log: [String] { calls.withLock { $0 } }
    func searchTranscript(query: String) async -> String {
        calls.withLock { $0.append("search \(query)") }
        return "[12:05] Priya: The budget is ten thousand."
    }
    func readTranscript(from: String, to: String) async -> String {
        calls.withLock { $0.append("read \(from)-\(to)") }
        return "[1:00] Sam: Hello."
    }
    func reserve(_ tokens: Int) -> Bool { true }
}

/// A chat over one transcript: the conversation is held here and sent whole, only ever growing, with each finished
/// turn kept exactly as Claude sent it.
@Suite("Claude chat session")
struct ClaudeChatSessionTests {
    static func session(_ transport: ScriptedClaudeTransport, toolbox: (any ChatToolbox)? = nil,
                        history: [ChatExchange] = [], log: ClaudeFailureLog = ClaudeFailureLog()) -> ClaudeChatSession {
        ClaudeChatSession(profile: ClaudeModelProfile(model: "claude-opus-5-5"), transport: transport,
                          apiKey: ClaudeGeneratorTests.key, instructions: "Answer from the transcript.",
                          toolbox: toolbox, history: history, onFailure: log.record, onSuccess: log.success)
    }

    static func collect(_ stream: AsyncThrowingStream<String, any Error>) async throws -> [String] {
        var all: [String] = []
        for try await s in stream { all.append(s) }
        return all
    }

    @Test func aPlainAnswerIsKeptWithItsThinkingForTheNextQuestion() async throws {
        let transport = ScriptedClaudeTransport([
            .stream(ClaudeSSE.start + ClaudeSSE.thinking(0, signature: "abc") + ClaudeSSE.text(1, ["Ten ", "thousand."])
                    + ClaudeSSE.end()),
            .stream(ClaudeSSE.answer(["Priya."])),
        ])
        let session = Self.session(transport, history: [ChatExchange(question: "Who came?", answer: "Priya and Sam.")])
        let first = try await Self.collect(session.respond(to: "What is the budget?", maxResponseTokens: 200))
        #expect(first.last == "Ten thousand.")
        _ = try await Self.collect(session.respond(to: "Who said it?", maxResponseTokens: 200))

        let firstSent = try #require(transport.body(0)?["messages"]?.array)
        #expect(firstSent.count == 3)
        // The second request repeats the first exactly, then the answer as sent (thinking and signature included).
        let secondSent = try #require(transport.body(1)?["messages"]?.array)
        #expect(Array(secondSent.prefix(3)) == firstSent)
        #expect(secondSent.count == 5)
        let answer = try #require(secondSent[3]["content"]?.array)
        #expect(answer.first?["type"]?.string == "thinking")
        #expect(answer.first?["signature"]?.string == "abc")
        #expect(answer.last?["text"]?.string == "Ten thousand.")
        #expect(secondSent[4]["content"]?.array?.first?["text"]?.string == "Who said it?")
        #expect(session.heldMessages.count == 6)
        // No toolbox, no tools.
        #expect(transport.body(0)?["tools"] == nil)
        #expect(transport.body(0)?["output_config"]?["effort"]?.string == "medium")
    }

    @Test func aToolRoundSendsTheResultsAndKeepsTheWholeTurn() async throws {
        let transport = ScriptedClaudeTransport([
            .stream(ClaudeSSE.start + ClaudeSSE.toolUse(0, id: "toolu_1", name: ChatToolSpec.Search.name,
                                                        input: [#"{"query":"budget"}"#]) + ClaudeSSE.end("tool_use")),
            .stream(ClaudeSSE.answer(["At 12:05 Priya says ten thousand."])),
        ])
        let toolbox = ScriptedToolbox()
        let session = Self.session(transport, toolbox: toolbox)
        let snapshots = try await Self.collect(session.respond(to: "Budget?", maxResponseTokens: nil))
        #expect(snapshots.last == "At 12:05 Priya says ten thousand.")
        #expect(toolbox.log == ["search budget"])
        // Round one offers the tools freely.
        #expect(transport.body(0)?["tools"]?.array?.count == 2)
        #expect(transport.body(0)?["tool_choice"] == nil)
        // Round two carries the call and its result.
        let sent = try #require(transport.body(1)?["messages"]?.array)
        #expect(sent.count == 3)
        #expect(sent[1]["content"]?.array?.first?["type"]?.string == "tool_use")
        let result = try #require(sent[2]["content"]?.array?.first)
        #expect(result["type"]?.string == "tool_result")
        #expect(result["tool_use_id"]?.string == "toolu_1")
        #expect(result["content"]?.array?.first?["text"]?.string == "[12:05] Priya: The budget is ten thousand.")
        #expect(session.heldMessages.count == 4)
    }

    @Test func afterTheLastToolRoundTheToolsAreListedButNotOffered() async throws {
        let call = ClaudeSSE.start + ClaudeSSE.toolUse(0, id: "t", name: ChatToolSpec.Read.name,
                                                       input: [#"{"from":"1:00","to":"2:00"}"#]) + ClaudeSSE.end("tool_use")
        let transport = ScriptedClaudeTransport(Array(repeating: .stream(call), count: ClaudeChatSession.toolRounds)
                                                + [.stream(ClaudeSSE.answer(["Sam says hello."]))])
        let toolbox = ScriptedToolbox()
        let session = Self.session(transport, toolbox: toolbox)
        _ = try await Self.collect(session.respond(to: "What did Sam say?", maxResponseTokens: nil))
        #expect(toolbox.log.count == ClaudeChatSession.toolRounds)
        let last = try #require(transport.body(ClaudeChatSession.toolRounds))
        #expect(last["tool_choice"]?["type"]?.string == "none")
        #expect(last["tools"]?.array?.count == 2)
    }

    @Test func callsPastTheRoundsBudgetAreToldThereIsNoAnswer() async throws {
        let calls = (0..<(ClaudeChatSession.callsPerRound + 1)).flatMap {
            ClaudeSSE.toolUse($0, id: "t\($0)", name: ChatToolSpec.Search.name, input: [#"{"query":"x"}"#])
        }
        let transport = ScriptedClaudeTransport([.stream(ClaudeSSE.start + calls + ClaudeSSE.end("tool_use")),
                                                 .stream(ClaudeSSE.answer(["Done."]))])
        let toolbox = ScriptedToolbox()
        // Held for the whole answer: the stream holds the session weakly, as `LocalChatSession`'s does.
        let session = Self.session(transport, toolbox: toolbox)
        _ = try await Self.collect(session.respond(to: "q", maxResponseTokens: nil))
        #expect(toolbox.log.count == ClaudeChatSession.callsPerRound)
        let results = try #require(transport.body(1)?["messages"]?.array?.last?["content"]?.array)
        #expect(results.count == ClaudeChatSession.callsPerRound + 1)
        #expect(results.last?["content"]?.array?.first?["text"]?.string == ChatToolSpec.noAnswer)
    }

    @Test func aFailedAnswerLeavesNothingBehind() async throws {
        let transport = ScriptedClaudeTransport([.status(529, "{}"), .stream(ClaudeSSE.answer(["Fine."]))])
        let log = ClaudeFailureLog()
        let session = Self.session(transport, log: log)
        await #expect(throws: LanguageError.self) {
            _ = try await Self.collect(session.respond(to: "First?", maxResponseTokens: nil))
        }
        #expect(session.heldMessages.isEmpty)
        #expect(log.all.count == 1)
        _ = try await Self.collect(session.respond(to: "Second?", maxResponseTokens: nil))
        #expect(transport.body(1)?["messages"]?.array?.count == 1)
        #expect(log.succeeded == 1)
    }

    @Test func anEmptyAnswerSaysThereIsNoAnswer() async throws {
        let transport = ScriptedClaudeTransport([.stream(ClaudeSSE.answer([]))])
        let session = Self.session(transport)
        let snapshots = try await Self.collect(session.respond(to: "q", maxResponseTokens: nil))
        #expect(snapshots.last == ChatToolSpec.noAnswer)
        #expect(session.heldMessages.last?.text == ChatToolSpec.noAnswer)
    }
}
