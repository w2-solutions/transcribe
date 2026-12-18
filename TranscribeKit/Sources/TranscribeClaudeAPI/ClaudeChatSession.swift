import Foundation
import Synchronization
import TranscribeCore

/// A chat over one transcript with a Claude model (`claude-summaries.md` "Chat"). Anthropic keeps nothing between
/// requests, so the session holds the conversation and sends it whole with every question. The conversation only
/// ever grows: each finished turn is kept as the API sent it (thinking blocks, tool calls and their results
/// included), because Claude's current models check that a conversation's earlier turns come back unchanged. An
/// answer that fails or is stopped leaves nothing behind.
///
/// With a toolbox, a question is answered in rounds, as on a model server (`LocalChatSession`): up to `toolRounds`
/// rounds in which the model may call `ChatToolSpec`'s two tools, then a last round in which the tools are still
/// listed (the history names them) but `tool_choice` is `none`. Tool results carry transcript text: they go only to
/// Anthropic, as the rest of the conversation does, and are never logged.
///
/// Throws only `LanguageError`. Holds no text beyond the conversation and logs nothing.
final class ClaudeChatSession: ChatSessioning {
    static let toolRounds = 3
    static let callsPerRound = 4

    let info: LanguageModelInfo
    private let profile: ClaudeModelProfile
    private let transport: any ClaudeTransport
    private let apiKey: String
    private let instructions: String
    private let toolbox: (any ChatToolbox)?
    private let onFailure: @Sendable (LanguageError) -> Void
    private let onSuccess: @Sendable () -> Void
    /// Every finished turn, as sent and answered.
    private let messages: Mutex<[ClaudeWire.Message]>
    /// The running turn's messages after the question: tool calls and their results.
    private let turn = Mutex<[ClaudeWire.Message]>([])

    init(profile: ClaudeModelProfile, transport: any ClaudeTransport, apiKey: String, instructions: String,
         toolbox: (any ChatToolbox)?, history: [ChatExchange],
         onFailure: @escaping @Sendable (LanguageError) -> Void = { _ in },
         onSuccess: @escaping @Sendable () -> Void = {}) {
        self.profile = profile
        self.transport = transport
        self.apiKey = apiKey
        self.instructions = instructions
        self.toolbox = toolbox
        self.onFailure = onFailure
        self.onSuccess = onSuccess
        info = profile.info
        var messages: [ClaudeWire.Message] = []
        for exchange in history {
            messages.append(.text(.user, exchange.question))
            messages.append(.text(.assistant, exchange.answer))
        }
        self.messages = Mutex(messages)
    }

    var offersTools: Bool { toolbox != nil }

    /// Nothing to load: the model runs at Anthropic.
    func prewarm() {}

    func countTokens(_ text: String) async throws -> Int { ClaudeTokenEstimate.message(text) }

    func transcriptTokens() async throws -> Int {
        let held = messages.withLock { $0 } + turn.withLock { $0 }
        let tools = offersTools ? ChatToolSpec.tools.reduce(0) {
            $0 + ClaudeTokenEstimate.tokens($1.name + $1.description + $1.parameters.map(\.description).joined()) + 20
        } : 0
        return held.reduce(ClaudeTokenEstimate.message(instructions) + tools) {
            $0 + ClaudeTokenEstimate.message($1)
        }
    }

    /// The finished turns, for tests.
    var heldMessages: [ClaudeWire.Message] { messages.withLock { $0 } }

    func request(_ messages: [ClaudeWire.Message], maxResponseTokens: Int?, toolChoiceNone: Bool) -> ClaudeRequest {
        let system = [instructions, maxResponseTokens.map(ClaudeTextGenerator.wordLimit) ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " ")
        let body = ClaudeWire.requestBody(model: profile.model, system: system, messages: messages,
                                          maxTokens: (maxResponseTokens ?? 2_048) + ClaudeTextGenerator.thinkingAllowance,
                                          effort: .medium, tools: offersTools ? ChatToolSpec.tools : nil,
                                          toolChoiceNone: toolChoiceNone)
        return ClaudeRequest(method: .post, path: "/v1/messages", body: body, apiKey: apiKey)
    }

    func respond(to question: String, maxResponseTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        let asked = ClaudeWire.Message.text(.user, question)
        let before = messages.withLock { $0 } + [asked]
        let contextSize = info.contextSize
        let onFailure = onFailure
        let onSuccess = onSuccess
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task { [weak self] in
                do {
                    guard let self else { throw LanguageError.cancelled }
                    try Task.checkCancellation()
                    let yield: @Sendable (String) -> Void = { continuation.yield($0) }
                    let added = try await self.answer(before, maxResponseTokens: maxResponseTokens,
                                                      contextSize: contextSize, yield: yield)
                    try Task.checkCancellation()
                    self.turn.withLock { $0 = [] }
                    self.messages.withLock { $0 += [asked] + added }
                    onSuccess()
                    continuation.finish()
                } catch {
                    self?.turn.withLock { $0 = [] }
                    let mapped = ClaudeErrors.map(error)
                    if mapped != .cancelled { onFailure(mapped) }
                    continuation.finish(throwing: mapped)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The turn's messages after the question: any tool rounds, then the answer.
    private func answer(_ sending: [ClaudeWire.Message], maxResponseTokens: Int?, contextSize: Int,
                        yield: @escaping @Sendable (String) -> Void) async throws -> [ClaudeWire.Message] {
        var held: [ClaudeWire.Message] = []
        if let toolbox {
            var round = 0
            while round < Self.toolRounds, toolbox.hasRoom {
                round += 1
                // A tool round is held back until it ends: an answer without calls is shown whole.
                let result = try await ClaudeCall.run(
                    request(sending + held, maxResponseTokens: maxResponseTokens, toolChoiceNone: false),
                    transport: transport, contextSize: contextSize) { _ in }
                let calls = result.builder.toolCalls
                let reply = ClaudeWire.Message(role: .assistant, content: result.builder.content)
                if calls.isEmpty || result.builder.stopReason != "tool_use" {
                    yield(result.text)
                    return held + [reply]
                }
                yield("")
                var results: [JSONValue] = []
                for (n, call) in calls.enumerated() {
                    // Every call needs a result in the next message; calls past the budget are told so.
                    guard n < Self.callsPerRound, toolbox.hasRoom, toolbox.reserve(Self.overhead) else {
                        results.append(Self.toolResult(call.id, ChatToolSpec.noAnswer))
                        continue
                    }
                    try Task.checkCancellation()
                    results.append(Self.toolResult(call.id, await Self.carryOut(call.name, call.input, with: toolbox)))
                }
                held += [reply, ClaudeWire.Message(role: .user, content: results)]
                let snapshot = held
                turn.withLock { $0 = snapshot }
                try Task.checkCancellation()
            }
        }
        let last = try await ClaudeCall.run(
            request(sending + held, maxResponseTokens: maxResponseTokens, toolChoiceNone: offersTools),
            transport: transport, contextSize: contextSize, yield: yield)
        var content = last.builder.content
        if last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Nothing to show: keep the turn well formed and say there is no answer.
            content.append(.object(["type": .string("text"), "text": .string(ChatToolSpec.noAnswer)]))
            yield(ChatToolSpec.noAnswer)
        }
        return held + [ClaudeWire.Message(role: .assistant, content: content)]
    }

    /// What one call adds besides its result's text: the call block and the result block's markers.
    static let overhead = 60

    static func toolResult(_ id: String, _ text: String) -> JSONValue {
        .object(["type": .string("tool_result"), "tool_use_id": .string(id),
                 "content": .array([.object(["type": .string("text"), "text": .string(text)])])])
    }

    /// Carries out one call; a call that cannot be carried out gets a line that says how to call it.
    static func carryOut(_ name: String, _ input: JSONValue?, with toolbox: any ChatToolbox) async -> String {
        guard name == ChatToolSpec.Search.name || name == ChatToolSpec.Read.name else {
            return await toolbox.fit(ChatToolSpec.unknownTool)
        }
        guard let input else { return await toolbox.fit(ChatToolSpec.badArguments) }
        func text(_ key: String) -> String? {
            switch input[key] {
            case .string(let s)?: s
            case .number(let n)?: n == n.rounded() ? String(Int(n)) : String(n)
            default: nil
            }
        }
        if name == ChatToolSpec.Search.name {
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
