import Foundation
import Synchronization
import TranscribeCore

/// A chat over one transcript on a model server on this Mac (`summaries-ui.md` "Model"). The server keeps nothing
/// between requests, so the session holds the conversation itself: the instructions, the carried questions and
/// answers, and each finished exchange, all sent again with every question. An answer that fails or is stopped
/// leaves no half exchange behind.
///
/// With a toolbox, and a model that takes tools (`info.supportsTools`), a question is answered in rounds (blueprint
/// §6, D24): the model may call `ChatToolSpec`'s two tools for up to `toolRounds` rounds, each call carried out by the
/// toolbox and its result sent back, and then answers in a last round offered no tools. The tool messages are sent
/// only during their turn; afterwards the session keeps the question and the answer, as without tools. Tool results
/// carry transcript text: they go only to this session's server, as the rest of the conversation does, and are
/// never logged.
///
/// Throws only `LanguageError`. A server that refuses the tools, or a model that writes a call out as text instead of
/// making it, throws `.unsupportedCapability` once it has been learnt (`LocalModelTraits.refusesTools`): the chat
/// engine then rebuilds the chat without tools. The session never drops them by itself, so its instructions never
/// name tools the model does not have. Holds no text beyond the conversation and logs nothing.
final class LocalChatSession: ChatSessioning {
    /// Rounds in which the model may call tools, before the last round, which offers none. A guess (blueprint §10);
    /// the turn's retrieval budget still bounds what the tools add.
    static let toolRounds = 3
    /// Calls carried out in one round; a model that makes more (a small one looping) has the rest left out. Each call
    /// adds two messages, so this and the budget R bound what one round adds.
    static let callsPerRound = 4

    let info: LanguageModelInfo
    private let client: LoopbackHTTPClient
    private let profile: LocalModelProfile
    private let traits: LocalModelTraits
    private let toolbox: (any ChatToolbox)?
    private let onFailure: @Sendable (LanguageError) -> Void
    private let confirm: (@Sendable () async throws -> Void)?
    /// The instructions and every finished exchange.
    private let messages: Mutex<[OpenAIWire.Message]>
    /// The running turn's tool messages: the calls and their results.
    private let turn = Mutex<[OpenAIWire.Message]>([])

    init(client: LoopbackHTTPClient, profile: LocalModelProfile, traits: LocalModelTraits = LocalModelTraits(),
         instructions: String, toolbox: (any ChatToolbox)? = nil, history: [ChatExchange],
         confirm: (@Sendable () async throws -> Void)? = nil,
         onFailure: @escaping @Sendable (LanguageError) -> Void = { _ in }) {
        self.confirm = confirm
        self.client = client
        self.profile = profile
        self.traits = traits
        self.onFailure = onFailure
        info = profile.info(thinks: traits.thinksAnyway, refusesTools: traits.refusesTools)
        self.toolbox = info.supportsTools ? toolbox : nil
        var messages = [OpenAIWire.Message(role: .system, content: instructions)]
        for exchange in history {
            messages.append(.init(role: .user, content: exchange.question))
            messages.append(.init(role: .assistant, content: exchange.answer))
        }
        self.messages = Mutex(messages)
    }

    /// Whether questions are answered with the tools.
    var offersTools: Bool { toolbox != nil }

    /// Nothing to do: the server loads the model at the first question and keeps it for a few minutes by itself.
    func prewarm() {}

    func countTokens(_ text: String) async throws -> Int { LocalTokenEstimate.message(text) }

    /// The instructions, the carried history and every exchange so far, as the server will be sent them; during a
    /// turn, its tool messages too; and the tools themselves when they are offered.
    func transcriptTokens() async throws -> Int {
        let held = messages.withLock { $0 } + turn.withLock { $0 }
        let tools = offersTools ? LocalTokenEstimate.tools(OpenAIWire.Tool.chatTools) : 0
        return held.reduce(tools) { $0 + LocalTokenEstimate.message($1) }
    }

    /// The exchanges held, for tests.
    var heldMessages: [OpenAIWire.Message] { messages.withLock { $0 } }

    /// The running turn's tool messages, for tests.
    var turnMessages: [OpenAIWire.Message] { turn.withLock { $0 } }

    /// The answer's snapshots, newest kept when the reader is slower than the model (each is the whole answer so
    /// far). Ending the stream (the reader stops or is cancelled) closes the connection and stops the answer. A round
    /// that only called tools gives an empty snapshot.
    func respond(to question: String, maxResponseTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        let asked = OpenAIWire.Message(role: .user, content: question)
        let sending = messages.withLock { $0 } + [asked]
        let client = client
        let profile = profile
        let traits = traits
        let toolbox = toolbox
        let contextSize = info.contextSize
        let onFailure = onFailure
        let confirm = confirm
        let noteTurn: @Sendable ([OpenAIWire.Message]) -> Void = { [weak self] held in
            self?.turn.withLock { $0 = held }
        }
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task { [weak self] in
                do {
                    try Task.checkCancellation()
                    let yield: @Sendable (String) -> Void = { continuation.yield($0) }
                    let answer: String
                    if let toolbox {
                        // Learnt since this session was made (by another chat on the same model): the chat engine
                        // rebuilds it without tools rather than send a request the server refuses.
                        if traits.refusesTools { throw LanguageError.unsupportedCapability }
                        answer = try await Self.answerWithTools(
                            client: client, profile: profile, traits: traits, toolbox: toolbox, messages: sending,
                            maxResponseTokens: maxResponseTokens, contextSize: contextSize, confirm: confirm,
                            yield: yield, noteTurn: noteTurn)
                    } else {
                        answer = try await Self.answer(client: client, profile: profile, traits: traits,
                                                       messages: sending, maxResponseTokens: maxResponseTokens,
                                                       contextSize: contextSize, confirm: confirm, yield: yield)
                    }
                    // A cancelled task ends the inner stream quietly: that is a stopped answer, not a finished one.
                    try Task.checkCancellation()
                    self?.turn.withLock { $0 = [] }
                    self?.messages.withLock { $0 += [asked, .init(role: .assistant, content: answer)] }
                    continuation.finish()
                } catch {
                    self?.turn.withLock { $0 = [] }
                    let mapped = LocalErrors.map(error, contextSize: contextSize)
                    if mapped != .cancelled { onFailure(mapped) }
                    continuation.finish(throwing: mapped)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Answering

    /// An answer with no tools offered, streamed as it comes.
    private static func answer(client: LoopbackHTTPClient, profile: LocalModelProfile, traits: LocalModelTraits,
                               messages: [OpenAIWire.Message], maxResponseTokens: Int?, contextSize: Int,
                               confirm: (@Sendable () async throws -> Void)?,
                               yield: @Sendable (String) -> Void) async throws -> String {
        var answer = ""
        // The server's own sampling: a chat answer needs no fixed seed.
        for try await snapshot in LocalCompletion.answers(client: client, profile: profile, traits: traits,
                                                          messages: messages, maxResponseTokens: maxResponseTokens,
                                                          temperature: nil, sampling: nil, contextSize: contextSize,
                                                          confirm: confirm) {
            answer = snapshot
            yield(snapshot)
        }
        return answer
    }

    /// The rounds of one turn with the tools (blueprint §6). Each tool round is held back until it ends: an answer
    /// without calls is the turn's answer, shown whole; a round with calls shows nothing, and the turn goes on with
    /// their results. After `toolRounds` rounds, or once the toolbox has no room left, the last round goes without
    /// `tools` and `tool_choice` and streams; a call that still comes then ends the turn.
    private static func answerWithTools(client: LoopbackHTTPClient, profile: LocalModelProfile,
                                        traits: LocalModelTraits, toolbox: any ChatToolbox,
                                        messages: [OpenAIWire.Message], maxResponseTokens: Int?, contextSize: Int,
                                        confirm: (@Sendable () async throws -> Void)?,
                                        yield: @Sendable (String) -> Void,
                                        noteTurn: @Sendable ([OpenAIWire.Message]) -> Void) async throws -> String {
        var held: [OpenAIWire.Message] = []
        var round = 0
        while round < toolRounds, toolbox.hasRoom {
            // Learnt during this turn (by another chat on the same model): no request with tools is sent after it.
            if traits.refusesTools { throw LanguageError.unsupportedCapability }
            round += 1
            let result = try await LocalCompletion.toolRound(client: client, profile: profile, traits: traits,
                                                             messages: messages + held,
                                                             tools: OpenAIWire.Tool.chatTools, round: round,
                                                             maxResponseTokens: maxResponseTokens,
                                                             contextSize: contextSize)
            if result.calls.isEmpty {
                // A model that writes the call out instead of making it does not work with the tools.
                if PrintedCall.isCall(result.text) {
                    traits.refusesTools = true
                    throw LanguageError.unsupportedCapability
                }
                try await confirm?()
                try Task.checkCancellation()
                yield(result.text)
                return result.text
            }
            yield("")
            // At most `callsPerRound` calls are carried out, one at a time, each only while the toolbox has room and
            // once its messages are taken from R (its result takes its own as it is fitted). The rest are left out,
            // as if the model had not made them: a round of many calls never adds more than the budget allows.
            var sent: [OpenAIWire.ToolCall] = []
            var results: [OpenAIWire.Message] = []
            for made in result.calls.prefix(callsPerRound) {
                // Ollama answers 400 to arguments sent back that are not a JSON object.
                let call = OpenAIWire.ToolCall(id: made.id, name: made.name,
                                               arguments: arguments(of: made) == nil ? "{}" : made.arguments)
                guard toolbox.hasRoom, toolbox.reserve(overhead(of: call)) else { break }
                try Task.checkCancellation()
                sent.append(call)
                results.append(.result(await carryOut(made, with: toolbox), for: call))
            }
            if sent.isEmpty { break }
            held.append(.calls(sent))
            held += results
            noteTurn(held)
            try Task.checkCancellation()
        }
        return try await lastRound(client: client, profile: profile, traits: traits, messages: messages + held,
                                   maxResponseTokens: maxResponseTokens, contextSize: contextSize, confirm: confirm,
                                   yield: yield)
    }

    /// The last round, offered no tools, streamed with any call written out as text held back. A call made in it
    /// (some servers keep offering the tools the history names, D24) ends the turn: the text before it is the
    /// answer, or `ChatToolSpec.noAnswer` when there is none.
    private static func lastRound(client: LoopbackHTTPClient, profile: LocalModelProfile, traits: LocalModelTraits,
                                  messages: [OpenAIWire.Message], maxResponseTokens: Int?, contextSize: Int,
                                  confirm: (@Sendable () async throws -> Void)?,
                                  yield: @Sendable (String) -> Void) async throws -> String {
        let ended = Mutex<LocalCompletion.End?>(nil)
        var raw = ""
        var shown = ""
        for try await snapshot in LocalCompletion.answers(client: client, profile: profile, traits: traits,
                                                          messages: messages, maxResponseTokens: maxResponseTokens,
                                                          temperature: nil, sampling: nil, contextSize: contextSize,
                                                          confirm: confirm,
                                                          onEnd: { end in ended.withLock { $0 = end } }) {
            raw = snapshot
            let visible = PrintedCall.visible(snapshot, complete: false)
            if visible != shown {
                shown = visible
                yield(visible)
            }
        }
        try Task.checkCancellation()
        let called = (ended.withLock { $0 }?.toolCalls ?? 0) > 0 || PrintedCall.isCall(raw)
        var answer = PrintedCall.visible(raw, complete: true)
        if called {
            answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            if answer.isEmpty { answer = ChatToolSpec.noAnswer }
        }
        if answer != shown { yield(answer) }
        return answer
    }

    // MARK: Tools

    /// What one call adds to the request besides its result's text: its place in the assistant's message (its name,
    /// its arguments and a message's markers, counted for each call) and the tool message its result goes in.
    static func overhead(of call: OpenAIWire.ToolCall) -> Int {
        LocalTokenEstimate.message(.calls([call])) + LocalTokenEstimate.perMessage
    }

    /// A call's arguments, when they are a JSON object.
    static func arguments(of call: OpenAIWire.ToolCall) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any]
    }

    /// Carries out one call. A call that cannot be carried out (no such tool, arguments that are not a JSON object,
    /// no words to look for) gets a line that says how to call it, through `toolbox.fit` like every other result,
    /// so the turn's budget bounds it too. The two tools fit their own answers.
    static func carryOut(_ call: OpenAIWire.ToolCall, with toolbox: any ChatToolbox) async -> String {
        guard call.name == ChatToolSpec.Search.name || call.name == ChatToolSpec.Read.name else {
            return await toolbox.fit(ChatToolSpec.unknownTool)
        }
        guard let arguments = arguments(of: call) else { return await toolbox.fit(ChatToolSpec.badArguments) }
        func text(_ name: String) -> String? {
            switch arguments[name] {
            case let value as String: value
            case let value as NSNumber: value.stringValue
            default: nil
            }
        }
        if call.name == ChatToolSpec.Search.name {
            guard let query = text(ChatToolSpec.Search.query.name),
                  !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return await toolbox.fit(ChatToolSpec.missingQuery)
            }
            return await toolbox.searchTranscript(query: query)
        }
        return await toolbox.readTranscript(from: text(ChatToolSpec.Read.from.name) ?? "",
                                            to: text(ChatToolSpec.Read.to.name) ?? "")
    }
}

/// A tool call a model wrote into its answer as text instead of making it. It is never shown. The forms known:
/// Qwen's and Hermes' `<tool_call>` tags, Llama 3's `<function=searchTranscript>{…}</function>`, Mistral's
/// `[TOOL_CALLS]` marker, a bare JSON object `{"name": "searchTranscript", …}` or an array of them, and a call
/// written as code, `searchTranscript(query="budget")`, alone or in a fence (```tool_code).
enum PrintedCall {
    static let tag = "<tool_call"
    /// Where a call written out starts, wherever it is in the answer.
    static let markers = [tag, "<function=", "[TOOL_CALLS]"]
    /// How an answer that is nothing but a call written as code starts.
    static let codeStarts = ChatToolSpec.tools.map { $0.name + "(" }

    /// Whether the text holds a call written out.
    static func isCall(_ text: String) -> Bool {
        if markers.contains(where: { text.contains($0) }) { return true }
        let body = unfenced(text)
        if body.hasPrefix("{") || isArray(body) {
            guard body.contains("\"name\"") else { return false }
            return ChatToolSpec.tools.contains { body.contains("\"\($0.name)\"") }
        }
        return codeStarts.contains { body.hasPrefix($0) }
    }

    /// The text as it may be shown: cut where a marker starts. While the answer is still coming (`complete` false),
    /// a start that may still become a call is held back: an answer that begins with `{`, `[{`, a code fence or a
    /// call written as code (or what may still grow into one of these), and a trailing `<` or `[` that may begin a
    /// marker. A finished answer is shown whole unless it is a call.
    static func visible(_ text: String, complete: Bool) -> String {
        let body = unfenced(text)
        if opensCall(body) || text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("`") {
            if !complete { return "" }
            return isCall(text) ? "" : text
        }
        if !complete, mayOpenCall(body) { return "" }
        let starts = markers.compactMap { text.range(of: $0)?.lowerBound }
        if let start = starts.min() { return String(text[..<start]) }
        guard !complete, let last = text.lastIndex(where: { $0 == "<" || $0 == "[" }) else { return text }
        let tail = text[last...]
        return markers.contains { $0.hasPrefix(tail) } ? String(text[..<last]) : text
    }

    /// Whether an answer starts as a call written out does: a JSON object, an array of objects, or code.
    private static func opensCall(_ body: String) -> Bool {
        body.hasPrefix("{") || isArray(body) || codeStarts.contains { body.hasPrefix($0) }
    }

    /// Whether an answer so far may still grow into the start of a call: `[` with only spaces after it, or the
    /// first letters of a call written as code. (`[0:12]`, a time, stops being one at its second character.)
    private static func mayOpenCall(_ body: String) -> Bool {
        guard !body.isEmpty else { return false }
        if body.hasPrefix("["), body.dropFirst().allSatisfy(\.isWhitespace) { return true }
        return codeStarts.contains { $0.hasPrefix(body) }
    }

    /// A JSON array whose first element is an object.
    private static func isArray(_ body: String) -> Bool {
        body.hasPrefix("[") && body.dropFirst().drop(while: \.isWhitespace).hasPrefix("{")
    }

    /// The text without spaces around it and without a code fence's opening line (```json).
    private static func unfenced(_ text: String) -> String {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("```") {
            body = body.drop { $0 != "\n" }.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return body
    }
}
