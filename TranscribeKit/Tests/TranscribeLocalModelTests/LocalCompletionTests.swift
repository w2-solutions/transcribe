import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeLocalModel

/// The last `End` an answer reported.
final class EndBox: Sendable {
    private let value = Mutex<[LocalCompletion.End]>([])
    var all: [LocalCompletion.End] { value.withLock { $0 } }
    var last: LocalCompletion.End? { all.last }
    var record: @Sendable (LocalCompletion.End) -> Void { { [self] end in value.withLock { $0.append(end) } } }
}

/// Reads every snapshot of a stream, and how it ended.
func collect(_ stream: AsyncThrowingStream<String, any Error>) async -> (snapshots: [String], error: (any Error)?) {
    var snapshots: [String] = []
    do {
        for try await snapshot in stream { snapshots.append(snapshot) }
        return (snapshots, nil)
    } catch {
        return (snapshots, error)
    }
}

/// One streamed answer, as the rest of the app reads it: whole-answer snapshots with the thinking taken out, a stream
/// that must end properly, errors as `LanguageError`, and what the module learns about a model on the way.
@Suite("Local completion")
struct LocalCompletionTests {
    static let profile = LocalModelProfile(model: "qwen3:14b")
    static let messages: [OpenAIWire.Message] = [.init(role: .system, content: "Be brief."),
                                                 .init(role: .user, content: "Hello")]

    static func answers(_ server: ScriptedServer, traits: LocalModelTraits = LocalModelTraits(),
                        maxResponseTokens: Int? = 200, ends: EndBox = EndBox()) throws
        -> AsyncThrowingStream<String, any Error> {
        LocalCompletion.answers(client: try client(for: server), profile: profile, traits: traits, messages: messages,
                                maxResponseTokens: maxResponseTokens, temperature: 0.4, sampling: .greedy,
                                contextSize: 3_000, onEnd: ends.record)
    }

    @Test func snapshotsAreTheWholeAnswerSoFarWithoutThinking() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse([
            SSE.reasoning("The user greets me. SECRET"),
            SSE.content("<think>\nmore SECRET\n</think>\n\n"),
            SSE.content("Hel"), SSE.content("lo "), SSE.content("<"), SSE.content("think>SECRET again</think>"),
            SSE.content("there."),
            SSE.finish(), SSE.usage(prompt: 21, completion: 9), SSE.done,
        ]))
        let ends = EndBox()
        let (snapshots, error) = await collect(try Self.answers(server, ends: ends))
        #expect(error == nil)
        #expect(snapshots == ["Hel", "Hello", "Hello there."])
        for snapshot in snapshots { #expect(!snapshot.contains("SECRET") && !snapshot.contains("<")) }
        let end = try #require(ends.last)
        #expect(ends.all.count == 1)
        #expect(end.finish == .stop)
        #expect(end.usage == .init(promptTokens: 21, completionTokens: 9))
        #expect(end.reasoningCharacters == 26)
        #expect(end.thoughtInline)
        #expect(end.visibleCharacters == 12)
    }

    @Test func aStreamThatJustEndsIsNotAnAnswer() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse([SSE.content("Half an ans"), SSE.content("wer")]))
        let ends = EndBox()
        let (snapshots, error) = await collect(try Self.answers(server, ends: ends))
        #expect(snapshots == ["Half an ans", "Half an answer"])
        #expect(error as? LanguageError == .other(code: LocalErrors.Code.endedEarly))
        #expect(ends.all.isEmpty)
        // `[DONE]` alone, or the finish alone, is a proper end.
        server.route("/v1/chat/completions", .sse([SSE.content("A"), SSE.done]),
                     .sse([SSE.content("B"), SSE.finish("length")]))
        #expect(await collect(try Self.answers(server)).error == nil)
        let viaFinish = EndBox()
        #expect(await collect(try Self.answers(server, ends: viaFinish)).error == nil)
        #expect(viaFinish.last?.finish == .length)
    }

    /// A server that dies part way (the connection drops without the chunked body's end) fails the answer.
    @Test func aConnectionCutMidStreamFails() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse([SSE.content("Part"), SSE.content(" of it")], cutOff: true))
        let (snapshots, error) = await collect(try Self.answers(server))
        #expect(snapshots.last == "Part of it" || snapshots.last == "Part")
        let languageError = try #require(error as? LanguageError, "\(String(describing: error))")
        // Measured: URLSession reads a chunked body cut without its last chunk as a plain end, so this is
        // `endedEarly`; a dropped connection it notices would be `serverNotRunning`. Either way, not an answer.
        #expect(languageError == .unavailable(.serverNotRunning)
                || languageError == .other(code: LocalErrors.Code.endedEarly), "\(languageError)")
    }

    @Test func anErrorInTheStreamMapsToItsLanguageError() async throws {
        let cases: [(String, LanguageError)] = [
            (#"data: {"error":{"message":"model 'x' not found"}}"#, .unavailable(.modelNotDownloaded)),
            (#"data: {"error":"the prompt exceeds the context length"}"#, .contextExceeded(limit: 3_000, used: 0)),
            (#"data: {"error":{"message":"server busy"}}"#, .busy),
            (#"data: {"error":{"message":"boom"}}"#, .other(code: LocalErrors.Code.httpBase + 0)),
        ]
        for (line, expected) in cases {
            let server = try await ScriptedServer()
            server.route("/v1/chat/completions", .sse([SSE.content("Start"), line, SSE.content("never"), SSE.done]))
            let (snapshots, error) = await collect(try Self.answers(server))
            #expect(snapshots == ["Start"], "\(line)")
            #expect(error as? LanguageError == expected, "\(line)")
        }
    }

    @Test func httpErrorsMapToTheirLanguageErrors() async throws {
        let cases: [(Int, String, LanguageError)] = [
            (404, #"{"error":{"message":"model 'x' not found"}}"#, .unavailable(.modelNotDownloaded)),
            (400, #"{"error":"input exceeds the context length"}"#, .contextExceeded(limit: 3_000, used: 0)),
            (429, #"{"error":"too many"}"#, .rateLimited(until: nil)),
            (503, #"{"error":"wait"}"#, .busy),
            (500, #"{"error":"boom"}"#, .other(code: LocalErrors.Code.httpBase + 500)),
        ]
        for (status, body, expected) in cases {
            let server = try await ScriptedServer()
            server.route("/v1/chat/completions", .json(body, status: status))
            let (snapshots, error) = await collect(try Self.answers(server))
            #expect(snapshots.isEmpty)
            #expect(error as? LanguageError == expected, "\(status)")
        }
    }

    @Test func aContentFilterFinishIsTheGuardrail() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse(SSE.answer(["I can"], finish: "content_filter")))
        let (_, error) = await collect(try Self.answers(server))
        #expect(error as? LanguageError == .guardrail)
    }

    /// A server that refuses the no-thinking fields is asked once more without them, and only once that works are
    /// they left out from then on.
    @Test func aServerThatRefusesNoThinkingIsAskedAgainWithoutIt() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions",
                     .json(#"{"error":{"message":"unrecognized field reasoning_effort"}}"#, status: 400),
                     .sse(SSE.answer(["Fine."])))
        let traits = LocalModelTraits()
        let (snapshots, error) = await collect(try Self.answers(server, traits: traits))
        #expect(error == nil)
        #expect(snapshots == ["Fine."])
        #expect(traits.refusesNoThinking)
        #expect(!traits.thinksAnyway)
        // A later answer goes without the fields at once.
        _ = await collect(try Self.answers(server, traits: traits))
        let bodies = server.requests(to: "/v1/chat/completions").compactMap(\.json)
        #expect(bodies.count == 3)
        #expect(bodies[0]["reasoning_effort"] as? String == "none")
        #expect((bodies[0]["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == false)
        for body in bodies.dropFirst() {
            #expect(body["reasoning_effort"] == nil)
            #expect(body["chat_template_kwargs"] == nil)
            #expect(body["max_tokens"] as? Int == 200)
        }
    }

    @Test func aRequestThatStillFailsWithoutTheFieldsLeavesTheTraitsAlone() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .json(#"{"error":{"message":"bad request"}}"#, status: 400))
        let traits = LocalModelTraits()
        let (_, error) = await collect(try Self.answers(server, traits: traits))
        #expect(error as? LanguageError == .other(code: LocalErrors.Code.httpBase + 400))
        #expect(!traits.refusesNoThinking)
        #expect(!traits.thinksAnyway)
        let bodies = server.requests(to: "/v1/chat/completions").compactMap(\.json)
        #expect(bodies.count == 2)
        #expect(bodies[0]["reasoning_effort"] as? String == "none")
        #expect(bodies[1]["reasoning_effort"] == nil)
    }

    /// A model that spends the whole answer thinking although asked not to is asked once more with room to think,
    /// and every later request gets that room (so the context left for the prompt shrinks).
    @Test func aModelThatThinksAnywayGetsTheThinkingAllowance() async throws {
        for thinking in [[SSE.reasoning("Thinking about it all"), SSE.finish("length"), SSE.done],
                         [SSE.content("<think>Thinking about it all"), SSE.finish("length"), SSE.done]] {
            let server = try await ScriptedServer()
            server.route("/v1/chat/completions", .sse(thinking), .sse(SSE.answer(["Answer."])))
            let traits = LocalModelTraits()
            let ends = EndBox()
            let (snapshots, error) = await collect(try Self.answers(server, traits: traits, maxResponseTokens: 100,
                                                                    ends: ends))
            #expect(error == nil)
            #expect(snapshots == ["Answer."])
            #expect(traits.thinksAnyway)
            #expect(!traits.refusesNoThinking)
            #expect(ends.all.count == 1, "only the answer that counted reports its end")
            let bodies = server.requests(to: "/v1/chat/completions").compactMap(\.json)
            #expect(bodies.map { $0["max_tokens"] as? Int } == [100, 100 + LocalModelProfile.thinkingAllowance])
            // Still asked not to think: the allowance is for a model that does anyway.
            #expect(bodies[1]["reasoning_effort"] as? String == "none")
            let client = try client(for: server)
            let before = LocalTextGenerator(client: client, profile: Self.profile)
            let after = LocalTextGenerator(client: client, profile: Self.profile, traits: traits)
            #expect(after.info.contextSize < before.info.contextSize)
            #expect(after.info.contextSize == Self.profile.contextSize(thinks: true))
        }
    }

    /// The allowance is given once: a model that still writes nothing visible gives an empty answer, not a loop.
    @Test func aSecondAllThinkingAnswerIsNotRetriedAgain() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse([SSE.reasoning("thinking"), SSE.finish("length"), SSE.done]))
        let traits = LocalModelTraits()
        let ends = EndBox()
        let (snapshots, error) = await collect(try Self.answers(server, traits: traits, ends: ends))
        #expect(error == nil)
        #expect(snapshots.isEmpty)
        #expect(server.requests.count == 2)
        #expect(ends.last?.visibleCharacters == 0)
    }

    @Test func theProfileBudgetsTheContext() {
        let cautious = LocalModelProfile(model: "m")
        #expect(cautious.serverContext == LocalModelProfile.cautiousContext)
        #expect(cautious.contextSize(thinks: false) == 4_096 - 4_096 / 20)
        #expect(cautious.contextSize(thinks: true) == 3_072 - 3_072 / 20)
        #expect(LocalModelProfile(model: "m", serverContext: 1_000_000).serverContext == LocalModelProfile.largestContext)
        #expect(LocalModelProfile(model: "m", serverContext: 10).serverContext == 1_024)
        let info = cautious.info(thinks: false)
        #expect(info.kind == .localServer && info.modelID == "m" && !info.supportsGuidedGeneration)
    }

    // MARK: The thinking allowance's size

    /// With `thinks`, the allowance is given as far as the context has room beside the prompt, and never less than
    /// the answer the caller wanted.
    @Test func theThinkingAllowanceFitsTheContext() {
        let profile = LocalModelProfile(model: "m", serverContext: 4_096)
        func maxTokens(prompt: String, wanted: Int = 300, thinks: Bool = true) -> Int? {
            profile.request(messages: [.init(role: .system, content: "Be brief."), .init(role: .user, content: prompt)],
                            maxResponseTokens: wanted, temperature: nil, sampling: nil, asksForNoThinking: true,
                            thinks: thinks).maxTokens
        }
        func estimate(_ prompt: String) -> Int {
            LocalTokenEstimate.message("Be brief.") + LocalTokenEstimate.message(prompt)
        }
        // Room to spare: the whole allowance.
        #expect(maxTokens(prompt: "Short.") == 300 + LocalModelProfile.thinkingAllowance)
        // A prompt that fills the context: exactly what was wanted.
        let full = String(repeating: "x", count: 3 * 4_100)
        #expect(estimate(full) >= 4_096)
        #expect(maxTokens(prompt: full) == 300)
        // In between: what the context has left.
        let middle = String(repeating: "x", count: 3 * 3_300)
        let left = 4_096 - estimate(middle)
        #expect(left > 300 && left < 300 + LocalModelProfile.thinkingAllowance)
        #expect(maxTokens(prompt: middle) == left)
        // Without `thinks`, exactly what was wanted.
        #expect(maxTokens(prompt: "Short.", thinks: false) == 300)
        #expect(profile.request(messages: [], maxResponseTokens: nil, temperature: nil, sampling: nil,
                                asksForNoThinking: true, thinks: true).maxTokens == nil)
    }

    // MARK: The finished answer and a model that starts inside its thinking

    @Test func theFinalSnapshotKeepsATrailingAngleBracket() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse(SSE.answer(["Use a", " <"])))
        let ends = EndBox()
        let (snapshots, error) = await collect(try Self.answers(server, ends: ends))
        #expect(error == nil)
        #expect(snapshots == ["Use a", "Use a <"])
        #expect(ends.last?.rawCharacters == 7)
        #expect(ends.last?.visibleCharacters == 7)
        #expect(ends.last?.closedWithoutOpening == false)
    }

    /// The first answer that closes a thinking block it never opened teaches the trait; from then on no snapshot
    /// shows anything before the close.
    @Test func aModelThatOpensInThinkingIsLearntAndHidden() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions",
                     .sse(SSE.answer(["First reasoning", "</think>", "First answer."])),
                     .sse(SSE.answer(["SECRET reasoning ", "goes on ", "and on", "</think>\n\n", "Second ", "answer."])))
        let traits = LocalModelTraits()
        let ends = EndBox()
        let first = await collect(try Self.answers(server, traits: traits, ends: ends))
        #expect(first.error == nil)
        #expect(first.snapshots.last == "First answer.")
        #expect(ends.last?.closedWithoutOpening == true)
        #expect(traits.opensInThinking)
        let second = await collect(try Self.answers(server, traits: traits))
        #expect(second.error == nil)
        #expect(second.snapshots == ["Second", "Second answer."])
        for snapshot in second.snapshots { #expect(!snapshot.contains("SECRET") && !snapshot.contains("reasoning")) }
    }

    /// With the trait, an answer cut by the limit before its thinking closed gave no answer: it is asked once more
    /// with the allowance.
    @Test func withTheTraitACutAnswerWithNoCloseIsThinkingOnly() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions",
                     .sse([SSE.content("still SECRET thinking"), SSE.finish("length"), SSE.done]),
                     .sse(SSE.answer(["thinking</think>", "Answer."])))
        let traits = LocalModelTraits()
        traits.opensInThinking = true
        let ends = EndBox()
        let (snapshots, error) = await collect(try Self.answers(server, traits: traits, maxResponseTokens: 100,
                                                                ends: ends))
        #expect(error == nil)
        #expect(snapshots == ["Answer."])
        #expect(traits.thinksAnyway)
        #expect(ends.all.count == 1)
        let bodies = server.requests(to: "/v1/chat/completions").compactMap(\.json)
        #expect(bodies.map { $0["max_tokens"] as? Int } == [100, 100 + LocalModelProfile.thinkingAllowance])
    }

    /// With the trait, an answer that stopped by itself with no tag at all did not think that time: it shows whole.
    @Test func withTheTraitAnUntaggedFinishedAnswerShowsWhole() async throws {
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse(SSE.answer(["Plain ", "answer, ", "no thinking."])))
        let traits = LocalModelTraits()
        traits.opensInThinking = true
        let (snapshots, error) = await collect(try Self.answers(server, traits: traits))
        #expect(error == nil)
        #expect(snapshots == ["Plain answer, no thinking."], "nothing shows while it streams, all of it at the end")
        #expect(!traits.thinksAnyway)
        #expect(server.requests.count == 1)
    }

    // MARK: The confirm hook

    /// `confirm` runs once, after the final answer: never for a failed answer, a refused request or an all-thinking
    /// answer that was asked again.
    @Test func confirmRunsOnceAfterTheFinalAnswerOnly() async throws {
        func confirms(_ replies: [ScriptedServer.Reply]) async throws -> (Int, (any Error)?) {
            let server = try await ScriptedServer()
            server.route("/v1/chat/completions", replies: replies)
            let count = CallCount()
            let stream = LocalCompletion.answers(client: try client(for: server), profile: Self.profile,
                                                 traits: LocalModelTraits(), messages: Self.messages,
                                                 maxResponseTokens: 100, temperature: nil, sampling: nil,
                                                 contextSize: 3_000, confirm: { count.handler() })
            let (_, error) = await collect(stream)
            return (count.count, error)
        }
        #expect(try await confirms([.sse(SSE.answer(["ok"]))]).0 == 1)
        let failed = try await confirms([.json(#"{"error":"boom"}"#, status: 500)])
        #expect(failed.0 == 0 && failed.1 != nil)
        #expect(try await confirms([.sse([SSE.content("cut")])]).0 == 0, "ended early")
        #expect(try await confirms([.sse([SSE.reasoning("thinking"), SSE.finish("length"), SSE.done]),
                                    .sse(SSE.answer(["ok"]))]).0 == 1)
        #expect(try await confirms([.json(#"{"error":"unknown field"}"#, status: 400), .sse(SSE.answer(["ok"]))]).0 == 1)
        // What confirm throws ends the answer.
        let server = try await ScriptedServer()
        server.route("/v1/chat/completions", .sse(SSE.answer(["kept?"])))
        let ends = EndBox()
        let stream = LocalCompletion.answers(client: try client(for: server), profile: Self.profile,
                                             traits: LocalModelTraits(), messages: Self.messages, maxResponseTokens: 100,
                                             temperature: nil, sampling: nil, contextSize: 3_000,
                                             confirm: { throw LanguageError.contextExceeded(limit: 2_048, used: 0) },
                                             onEnd: ends.record)
        let (_, error) = await collect(stream)
        #expect(error as? LanguageError == .contextExceeded(limit: 2_048, used: 0))
        #expect(ends.all.isEmpty)
    }
}
