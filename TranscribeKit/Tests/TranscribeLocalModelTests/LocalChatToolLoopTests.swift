import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeKit
@testable import TranscribeLocalModel

/// A chat on a local server that answers with the tools (blueprint §6, D24): up to three rounds of calls carried out
/// by the toolbox, then a last round offered none; text before a call never shown; the server's 400s and a call
/// written out as text taught once and thrown as `.unsupportedCapability`; only the question and the answer kept.
@Suite("Local chat tool loop")
struct LocalChatToolLoopTests {
    static let profile = LocalModelProfile(model: "qwen3:14b", serverContext: 8_192)
    static let path = "/v1/chat/completions"
    static let instructions = "Answer from the transcript. Use the tools to look things up."

    /// A short meeting whose every line names the venue, so a search always finds passages.
    static let transcript = ChatTranscript(
        id: "tool-loop", title: "Planning", date: Date(timeIntervalSince1970: 1_795_000_000), duration: 400,
        lines: (0..<40).map { i in
            ChatTranscript.Line(start: TimeInterval(i * 10), speaker: ["Priya", "Tom"][i % 2],
                                text: "Line \(i): we talked about the venue, the Harbourside Hall, and its deposit.")
        }, language: "en")

    static func toolbox(budget: Int = 4_000) -> TranscriptToolbox {
        let toolbox = TranscriptToolbox(index: TranscriptIndex(transcript))
        toolbox.startTurn(budget: budget)
        return toolbox
    }

    static func session(_ server: ScriptedServer, toolbox: (any ChatToolbox)?, traits: LocalModelTraits = .init(),
                        profile: LocalModelProfile = profile,
                        failures: FailureLog = FailureLog()) throws -> LocalChatSession {
        LocalChatSession(client: try client(for: server), profile: profile, traits: traits,
                         instructions: instructions, toolbox: toolbox, history: [], onFailure: failures.record)
    }

    static let offersTools: @Sendable ([String: Any]) -> Bool = { $0["tools"] != nil }
    static let offersNone: @Sendable ([String: Any]) -> Bool = { $0["tools"] == nil }

    static func bodies(_ server: ScriptedServer) -> [[String: Any]] {
        server.requests(to: path).compactMap(\.json)
    }

    static func messages(_ body: [String: Any]) -> [[String: Any]] {
        (body["messages"] as? [[String: Any]]) ?? []
    }

    static func search(_ query: String) -> (name: String, args: String) {
        (ChatToolSpec.Search.name, #"{"query":"\#(query)"}"#)
    }

    // MARK: Rounds

    @Test func afterThreeRoundsTheLastGoesWithoutTools() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, when: Self.offersTools, .sse(SSE.calls([Self.search("venue")])))
        server.route(Self.path, when: Self.offersNone, .sse(SSE.answer(["The ", "Harbourside Hall."])))
        let toolbox = Self.toolbox()
        let session = try Self.session(server, toolbox: toolbox)
        #expect(session.info.supportsTools)
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error == nil)
        #expect(snapshots.last == "The Harbourside Hall.")
        let bodies = Self.bodies(server)
        #expect(bodies.count == LocalChatSession.toolRounds + 1)
        for body in bodies.prefix(3) {
            #expect((body["tools"] as? [Any])?.count == 2)
            #expect(body["tool_choice"] as? String == "auto")
        }
        let last = try #require(bodies.last)
        #expect(last["tools"] == nil && last["tool_choice"] == nil)
        // The last round carries every call and every result of the turn.
        let sent = Self.messages(last)
        #expect(sent.map { $0["role"] as? String } == ["system", "user"] + Array(repeating: ["assistant", "tool"], count: 3)
            .flatMap { $0 })
        for (n, pair) in stride(from: 2, to: sent.count, by: 2).enumerated() {
            let calls = try #require(sent[pair]["tool_calls"] as? [[String: Any]])
            #expect(calls.count == 1, "round \(n + 1)")
            #expect(sent[pair + 1]["tool_call_id"] as? String == calls.first?["id"] as? String)
            #expect((sent[pair + 1]["content"] as? String)?.contains("Harbourside Hall") == true)
        }
        #expect(toolbox.outputs.count == 3)
        // Only the question and the answer are kept after the turn.
        #expect(session.heldMessages == [.init(role: .system, content: Self.instructions),
                                         .init(role: .user, content: "Which venue?"),
                                         .init(role: .assistant, content: "The Harbourside Hall.")])
        #expect(session.turnMessages.isEmpty)
        // The next question is sent with that history only.
        _ = await collect(session.respond(to: "When?", maxResponseTokens: 200))
        let next = Self.messages(try #require(Self.bodies(server).dropFirst(4).first))
        #expect(next.map { $0["role"] as? String } == ["system", "user", "assistant", "user"])
    }

    @Test func anAnswerWithoutCallsEndsTheTurnAtOnce() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, .sse(SSE.answer(["The ", "Harbourside ", "Hall."])))
        let session = try Self.session(server, toolbox: Self.toolbox())
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error == nil)
        // A round that offered tools is held back until it ends, then shown whole.
        #expect(snapshots == ["The Harbourside Hall."])
        #expect(server.requests(to: Self.path).count == 1)
        #expect(session.heldMessages.count == 3)
    }

    @Test func aToolCallInTheLastRoundEndsTheTurn() async throws {
        // Nothing but a call: the turn says it couldn't answer.
        let server = try await ScriptedServer()
        server.route(Self.path, .sse(SSE.calls([Self.search("venue")])))
        let traits = LocalModelTraits()
        let session = try Self.session(server, toolbox: Self.toolbox(), traits: traits)
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error == nil)
        #expect(snapshots.last == ChatToolSpec.noAnswer)
        #expect(server.requests(to: Self.path).count == 4, "the last round's call is not carried out")
        #expect(session.heldMessages.last == .init(role: .assistant, content: ChatToolSpec.noAnswer))
        #expect(!traits.refusesTools)

        // Text before the call in the last round is the answer; a call written out there is never shown.
        for last in [[SSE.content("It was the Hall. ")] + SSE.calls([Self.search("deposit")]),
                     SSE.answer(["It was the Hall. ", #"<tool_call>{"name":"searchTranscript"}</tool_call>"#])] {
            let server = try await ScriptedServer()
            server.route(Self.path, when: Self.offersTools, .sse(SSE.calls([Self.search("venue")])))
            server.route(Self.path, when: Self.offersNone, .sse(last))
            let session = try Self.session(server, toolbox: Self.toolbox(), traits: traits)
            let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
            #expect(error == nil)
            #expect(snapshots.last == "It was the Hall.")
            for snapshot in snapshots { #expect(!snapshot.contains("tool_call") && !snapshot.contains("{")) }
            #expect(!traits.refusesTools, "a call in the last round, offered no tools, teaches nothing")
        }
    }

    /// Every tool result is cut to the turn's budget R; once it is spent, the next round is the last.
    @Test func theRetrievalBudgetBoundsTheResultsAndEndsTheRounds() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, when: Self.offersTools, .sse(SSE.calls([Self.search("venue")])))
        server.route(Self.path, when: Self.offersNone, .sse(SSE.answer(["The Hall."])))
        let toolbox = Self.toolbox(budget: 120)
        let session = try Self.session(server, toolbox: toolbox)
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error == nil)
        #expect(snapshots.last == "The Hall.")
        let bodies = Self.bodies(server)
        #expect(bodies.last?["tools"] == nil)
        // Fewer than three rounds of tools only because the budget ran out.
        #expect(bodies.count == LocalChatSession.toolRounds + 1 || !toolbox.hasRoom)
        let results = Self.messages(try #require(bodies.last)).filter { $0["role"] as? String == "tool" }
            .compactMap { $0["content"] as? String }
        #expect(!results.isEmpty)
        #expect(results.first?.hasSuffix(TranscriptToolbox.moreNote) == true)
        #expect(results.filter { $0 != TranscriptToolbox.noRoom }.reduce(0) { $0 + LocalTokenEstimate.tokens($1) } <= 120)

        // A toolbox with room for one answer: the round after it is the last, offered no tools.
        let once = try await ScriptedServer()
        once.route(Self.path, when: Self.offersTools, .sse(SSE.calls([Self.search("venue")])))
        once.route(Self.path, when: Self.offersNone, .sse(SSE.answer(["The Hall."])))
        let small = RoomToolbox(answers: 1)
        _ = await collect(try Self.session(once, toolbox: small).respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(Self.bodies(once).map { $0["tools"] != nil } == [true, false])
        #expect(small.searches == ["venue"])

        // A turn whose budget the injected passages already spent offers no tools at all.
        let spent = try await ScriptedServer()
        spent.route(Self.path, .sse(SSE.answer(["The Hall."])))
        let (_, failed) = await collect(try Self.session(spent, toolbox: RoomToolbox(answers: 0))
            .respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(failed == nil)
        #expect(Self.bodies(spent).map { $0["tools"] == nil } == [true])
    }

    /// A model that makes many calls in one round (a small one looping): at most `callsPerRound` are carried out,
    /// and what each call adds besides its result (the call, and the message its result goes in) is taken from R
    /// too, so everything the tools add to the request stays within the budget.
    @Test func aRoundOfManyCallsStaysWithinTheBudget() async throws {
        let many = Array(repeating: Self.search("venue"), count: 30)
        for budget in [4_000, 300, 60] {
            let server = try await ScriptedServer()
            server.route(Self.path, when: Self.offersTools, .sse(SSE.calls(many)))
            server.route(Self.path, when: Self.offersNone, .sse(SSE.answer(["The Hall."])))
            let toolbox = Self.toolbox(budget: budget)
            let session = try Self.session(server, toolbox: toolbox)
            // As the chat engine does: the toolbox measures with the session.
            toolbox.setCounter { [weak session] text in try await session?.countTokens(text) ?? 0 }
            let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
            #expect(error == nil)
            #expect(snapshots.last == "The Hall.")
            let last = try #require(Self.bodies(server).last)
            #expect(last["tools"] == nil)
            let added = Self.messages(last).dropFirst(2)
            var rounds = 0
            for message in added where message["role"] as? String == "assistant" {
                rounds += 1
                let calls = (message["tool_calls"] as? [Any])?.count ?? 0
                #expect(calls >= 1 && calls <= LocalChatSession.callsPerRound, "budget \(budget)")
            }
            #expect(added.count(where: { $0["role"] as? String == "tool" }) <= rounds * LocalChatSession.callsPerRound)
            // What the turn's messages add, as `LocalTokenEstimate` counts it (the server's view), is within R.
            let tokens = added.reduce(0) { $0 + LocalTokenEstimate.message(Self.message($1)) }
            #expect(tokens <= budget, "budget \(budget): \(tokens)")
        }
    }

    /// A message as a request carries it, read back.
    static func message(_ json: [String: Any]) -> OpenAIWire.Message {
        let calls = (json["tool_calls"] as? [[String: Any]])?.map { call in
            let function = call["function"] as? [String: Any]
            return OpenAIWire.ToolCall(id: call["id"] as? String ?? "", name: function?["name"] as? String ?? "",
                                       arguments: function?["arguments"] as? String ?? "")
        }
        return OpenAIWire.Message(role: OpenAIWire.Message.Role(rawValue: json["role"] as? String ?? "") ?? .user,
                                  content: json["content"] as? String, toolCalls: calls,
                                  toolCallID: json["tool_call_id"] as? String)
    }

    @Test func textBeforeACallIsHeldBack() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, when: Self.offersTools, .sse(
            [SSE.content("Let me look that up for you. SECRET")] + SSE.calls([Self.search("venue")]), delay: .milliseconds(20)),
            .sse(SSE.answer(["The Harbourside Hall."])))
        let session = try Self.session(server, toolbox: Self.toolbox())
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error == nil)
        #expect(snapshots.last == "The Harbourside Hall.")
        for snapshot in snapshots { #expect(!snapshot.contains("SECRET")) }
        // The held text is not sent back either: the call's message has no content.
        let second = Self.messages(try #require(Self.bodies(server).last))
        #expect(second[2]["content"] is NSNull)
        #expect(session.heldMessages.last == .init(role: .assistant, content: "The Harbourside Hall."))
    }

    @Test func aRoundThatOnlyCallsIsNotRetriedForThinking() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, when: Self.offersTools,
                     .sse([SSE.reasoning("I should search.")] + SSE.calls([Self.search("venue")])),
                     .sse(SSE.answer(["The Hall."])))
        let traits = LocalModelTraits()
        let session = try Self.session(server, toolbox: Self.toolbox(), traits: traits)
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error == nil)
        #expect(snapshots.last == "The Hall.")
        #expect(!traits.thinksAnyway)
        let bodies = Self.bodies(server)
        #expect(bodies.count == 2)
        #expect(bodies.allSatisfy { $0["max_tokens"] as? Int == 200 }, "no thinking allowance")
    }

    // MARK: The server's 400s (D24)

    @Test func aFirstBadRequestRetriesWithoutTheNoThinkingFields() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, .json(#"{"error":{"message":"invalid request"}}"#, status: 400),
                     .sse(SSE.answer(["The Hall."])))
        let traits = LocalModelTraits()
        let session = try Self.session(server, toolbox: Self.toolbox(), traits: traits)
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error == nil)
        #expect(snapshots == ["The Hall."])
        let bodies = Self.bodies(server)
        #expect(bodies.count == 2)
        #expect(bodies[0]["reasoning_effort"] as? String == "none" && bodies[0]["chat_template_kwargs"] != nil)
        #expect(bodies[1]["reasoning_effort"] == nil && bodies[1]["chat_template_kwargs"] == nil)
        #expect(bodies.allSatisfy { $0["tools"] != nil }, "the session never drops the tools by itself")
        // Learnt only because the retry worked.
        #expect(traits.refusesNoThinking)
        #expect(!traits.acceptsNoThinking && !traits.refusesTools)
    }

    @Test func aSecondBadRequestRefusesTheToolsAndThrows() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, .json(#"{"error":"this model does not support tools"}"#, status: 400))
        let traits = LocalModelTraits()
        let failures = FailureLog()
        let session = try Self.session(server, toolbox: Self.toolbox(), traits: traits, failures: failures)
        let held = session.heldMessages
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error as? LanguageError == .unsupportedCapability)
        #expect(snapshots.isEmpty)
        #expect(Self.bodies(server).count == 2)
        #expect(traits.refusesTools)
        #expect(!traits.refusesNoThinking, "the retry did not work, so the fields were not the problem")
        #expect(session.heldMessages == held)
        #expect(failures.all == [.unsupportedCapability])

        // The session asks nothing more with tools; a new one offers none and says so.
        let (_, again) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(again as? LanguageError == .unsupportedCapability)
        #expect(Self.bodies(server).count == 2)
        server.route(Self.path, .sse(SSE.answer(["The Hall."])))
        let rebuilt = try Self.session(server, toolbox: Self.toolbox(), traits: traits)
        #expect(!rebuilt.info.supportsTools && !rebuilt.offersTools)
        #expect(await collect(rebuilt.respond(to: "Which venue?", maxResponseTokens: 200)).snapshots == ["The Hall."])
        #expect(Self.bodies(server).last?["tools"] == nil)
    }

    @Test func aServerKnownToAcceptTheFieldsRefusesTheToolsAtTheFirstBadRequest() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, when: Self.offersNone, .sse(SSE.answer(["Hello."])))
        server.route(Self.path, when: Self.offersTools, .json(#"{"error":"tools unsupported"}"#, status: 400))
        let traits = LocalModelTraits()
        // An answer with the fields teaches that the server accepts them.
        _ = await collect(try Self.session(server, toolbox: nil, traits: traits).respond(to: "Hi", maxResponseTokens: 50))
        #expect(traits.acceptsNoThinking)
        let session = try Self.session(server, toolbox: Self.toolbox(), traits: traits)
        let (_, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error as? LanguageError == .unsupportedCapability)
        #expect(Self.bodies(server).filter { $0["tools"] != nil }.count == 1)
        #expect(traits.refusesTools && !traits.refusesNoThinking)
    }

    @Test func aSuccessWithTheFieldsTeachesTheyAreAccepted() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, .sse(SSE.answer(["The Hall."])))
        let traits = LocalModelTraits()
        _ = await collect(try Self.session(server, toolbox: Self.toolbox(), traits: traits)
            .respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(traits.acceptsNoThinking && !traits.refusesNoThinking)
    }

    // MARK: Calls that cannot be carried out

    @Test func argumentsThatAreNotJSONAreSentBackAsAnEmptyObject() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, when: Self.offersTools,
                     .sse(SSE.calls([(ChatToolSpec.Search.name, "{query: venue")])), .sse(SSE.answer(["The Hall."])))
        let session = try Self.session(server, toolbox: Self.toolbox())
        let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error == nil)
        #expect(snapshots.last == "The Hall.")
        let sent = Self.messages(try #require(Self.bodies(server).last))
        let call = try #require((sent[2]["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any])
        #expect(call["arguments"] as? String == "{}")
        #expect(sent[3]["content"] as? String == ChatToolSpec.badArguments)
    }

    @Test func anUnknownToolOrAMissingQueryGetsALineThatSaysHow() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, when: Self.offersTools,
                     .sse(SSE.calls([("lookUp", #"{"query":"venue"}"#), (ChatToolSpec.Search.name, #"{"query":" "}"#),
                                     (ChatToolSpec.Read.name, #"{"from":"0:00","to":"0:20"}"#)])),
                     .sse(SSE.answer(["The Hall."])))
        let toolbox = Self.toolbox()
        let session = try Self.session(server, toolbox: toolbox)
        _ = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        let sent = Self.messages(try #require(Self.bodies(server).last))
        #expect(sent.map { $0["role"] as? String } == ["system", "user", "assistant", "tool", "tool", "tool"])
        #expect((sent[2]["tool_calls"] as? [Any])?.count == 3)
        #expect(sent[3]["content"] as? String == ChatToolSpec.unknownTool)
        #expect(sent[4]["content"] as? String == ChatToolSpec.missingQuery)
        let read = try #require(sent[5]["content"] as? String)
        #expect(read.hasPrefix("[0:00] Priya: Line 0"))
        #expect(sent.dropFirst(3).map { $0["tool_call_id"] as? String } == ["call_0", "call_1", "call_2"])
        // The error lines took from the budget too.
        #expect(toolbox.remaining < 4_000 - LocalTokenEstimate.tokens(read))
    }

    @Test func aCallWrittenOutAsTextIsHiddenAndThrows() async throws {
        for printed in [[#"<tool_call>{"name": "searchTranscript", "#, #""arguments": {"query": "venue"}}</tool_call>"#],
                        [#"{"name": "searchTranscript", "arguments": {"query": "venue"}}"#],
                        ["```json\n", #"{"name":"readTranscript","arguments":{"from":"0:00","to":"1:00"}}"#, "\n```"],
                        // Mistral: an array of calls, with or without its marker.
                        [#"[{"name": "searchTranscript", "#, #""arguments": {"query": "venue"}}]"#],
                        [#"[TOOL_CALLS][{"name": "searchTranscript", "arguments": {"query": "venue"}}]"#],
                        // Llama 3.
                        [#"<function=searchTranscript>{"query": "venue"}</function>"#],
                        // A call written as code, in a fence or alone.
                        ["```tool_code\n", #"searchTranscript(query="venue")"#, "\n```"],
                        [#"readTranscript(from="0:00", to="1:00")"#]] {
            let server = try await ScriptedServer()
            server.route(Self.path, .sse(SSE.answer(printed)))
            let traits = LocalModelTraits()
            let session = try Self.session(server, toolbox: Self.toolbox(), traits: traits)
            let (snapshots, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
            #expect(error as? LanguageError == .unsupportedCapability, "\(printed)")
            #expect(snapshots.allSatisfy { !$0.contains("name") && !$0.contains("tool_call") && !$0.contains("Transcript") })
            #expect(traits.refusesTools, "\(printed)")
            #expect(session.heldMessages.count == 1)
        }
    }

    /// The last round shows an answer as it comes, but never a call written out in any of the known forms; an answer
    /// that only starts like one (a time in brackets, a word) is shown.
    @Test func theLastRoundHidesEveryFormOfACallWrittenOut() {
        for call in [#"[{"name": "searchTranscript", "arguments": {"query": "venue"}}]"#,
                     #"[TOOL_CALLS][{"name": "searchTranscript", "arguments": {}}]"#,
                     #"<function=searchTranscript>{"query": "venue"}</function>"#,
                     "```tool_code\nsearchTranscript(query=\"venue\")\n```",
                     #"searchTranscript(query="venue")"#] {
            #expect(PrintedCall.isCall(call), "\(call)")
            #expect(PrintedCall.visible(call, complete: true) == "", "\(call)")
            // While it streams, no prefix of it is ever shown.
            for end in call.indices.dropFirst() {
                let shown = PrintedCall.visible(String(call[..<end]), complete: false)
                #expect(!shown.contains("search") && !shown.contains("{") && !shown.contains("TOOL"), "\(call[..<end])")
            }
        }
        // After an answer, a call that starts with a marker is cut off.
        for call in [#"[TOOL_CALLS][{"name": "searchTranscript", "arguments": {}}]"#,
                     #"<function=searchTranscript>{"query": "venue"}</function>"#] {
            #expect(PrintedCall.isCall("It was the Hall. " + call))
            #expect(PrintedCall.visible("It was the Hall. " + call, complete: true) == "It was the Hall. ")
        }
        #expect(PrintedCall.visible("It was the Hall. [TOOL", complete: false) == "It was the Hall. ")
        #expect(PrintedCall.visible("It was the Hall. <func", complete: false) == "It was the Hall. ")
        // Not calls: a time in brackets, a word that starts like a tool's name, a JSON answer about something else.
        for answer in ["[0:12] Priya booked the Hall.", "search for the Hall", #"[{"venue": "Hall"}]"#,
                       "readTranscript is a tool."] {
            #expect(!PrintedCall.isCall(answer), "\(answer)")
            #expect(PrintedCall.visible(answer, complete: true) == answer)
        }
        #expect(PrintedCall.visible("[0", complete: false) == "[0")
        #expect(PrintedCall.visible("[0:12] Priya", complete: false) == "[0:12] Priya")
        #expect(PrintedCall.visible("search for", complete: false) == "search for")
    }

    // MARK: Tokens

    @Test func theTurnsToolMessagesCountWhileItRunsAndThenGo() async throws {
        let server = try await ScriptedServer()
        // The second round is held open, after the first one's call was carried out.
        server.route(Self.path, .sse(SSE.calls([Self.search("venue")])), .sse([SSE.content("The Hall.")], hold: true))
        let session = try Self.session(server, toolbox: Self.toolbox(budget: 400))
        let start = try await session.transcriptTokens()
        #expect(start == LocalTokenEstimate.message(Self.instructions)
                + LocalTokenEstimate.tools(OpenAIWire.Tool.chatTools))
        let reader = Task { await collect(session.respond(to: "Which venue?", maxResponseTokens: 200)) }
        #expect(await server.wait { $0.streams.count == 2 && $0.streams[1].sent == 1 })
        #expect(session.turnMessages.map(\.role) == [.assistant, .tool])
        let during = try await session.transcriptTokens()
        #expect(during == start + session.turnMessages.reduce(0) { $0 + LocalTokenEstimate.message($1) })
        #expect(during > start + 100)
        reader.cancel()
        _ = await reader.value
        // A stopped answer leaves nothing of the turn behind (the answer's task ends just after the reader; as long
        // as `ScriptedServer.wait` gives, for a loaded machine).
        let deadline = ContinuousClock.now + .seconds(5)
        while !session.turnMessages.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(session.turnMessages.isEmpty)
        #expect(try await session.transcriptTokens() == start)
        #expect(session.heldMessages.count == 1)
    }

    // MARK: Which models get tools

    @Test func toolsAreOfferedUnlessTheServerSaysNoOrTheyWereRefused() async throws {
        #expect(LocalModelProfile(model: "m").info(thinks: false).supportsTools)
        #expect(LocalModelProfile(model: "m", tools: true, kind: .ollama).info(thinks: false).supportsTools)
        #expect(!LocalModelProfile(model: "m", tools: false, kind: .ollama).info(thinks: false).supportsTools)
        #expect(!LocalModelProfile(model: "m", tools: true, kind: .ollama).info(thinks: false, refusesTools: true)
            .supportsTools)
        #expect(!LocalModelProfile(model: "m", kind: .mlx).info(thinks: false).supportsTools)
        #expect(!LocalModelProfile(model: "m", tools: true, kind: .mlx).info(thinks: false).supportsTools)

        // A session for a model that takes none sends no tools, even with a toolbox.
        let server = try await ScriptedServer()
        server.route(Self.path, .sse(SSE.answer(["The Hall."])))
        let session = try Self.session(server, toolbox: Self.toolbox(),
                                       profile: LocalModelProfile(model: "m", tools: false, kind: .lmstudio))
        #expect(!session.offersTools)
        #expect(try await session.transcriptTokens() == LocalTokenEstimate.message(Self.instructions))
        _ = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(Self.bodies(server).first?["tools"] == nil)
    }

    /// A refusal learnt by another chat on the same model while this turn runs: the next round sends no tools, and
    /// the turn throws so the chat engine rebuilds without them.
    @Test func aRefusalLearntDuringTheTurnStopsTheNextRound() async throws {
        let server = try await ScriptedServer()
        server.route(Self.path, .sse(SSE.calls([Self.search("venue")])))
        let traits = LocalModelTraits()
        let toolbox = LearningToolbox(traits: traits)
        let session = try Self.session(server, toolbox: toolbox, traits: traits)
        let (_, error) = await collect(session.respond(to: "Which venue?", maxResponseTokens: 200))
        #expect(error as? LanguageError == .unsupportedCapability)
        #expect(Self.bodies(server).count == 1)
        #expect(session.heldMessages.count == 1)
    }
}

/// A toolbox whose first answer comes as another chat learns that the model refuses tools.
final class LearningToolbox: ChatToolbox {
    private let traits: LocalModelTraits

    init(traits: LocalModelTraits) { self.traits = traits }

    func searchTranscript(query: String) async -> String {
        traits.refusesTools = true
        return "[0:10] Priya: the Harbourside Hall."
    }

    func readTranscript(from: String, to: String) async -> String { await searchTranscript(query: "") }
}

/// A toolbox with room for a fixed number of answers; it records the searches.
final class RoomToolbox: ChatToolbox {
    private let state: Mutex<(left: Int, searches: [String])>

    init(answers: Int) { state = Mutex((answers, [])) }

    var searches: [String] { state.withLock { $0.searches } }
    var hasRoom: Bool { state.withLock { $0.left > 0 } }

    func searchTranscript(query: String) async -> String {
        state.withLock { $0.searches.append(query); $0.left -= 1 }
        return "[0:10] Priya: the Harbourside Hall."
    }

    func readTranscript(from: String, to: String) async -> String {
        state.withLock { $0.left -= 1 }
        return "[0:10] Priya: the Harbourside Hall."
    }
}
