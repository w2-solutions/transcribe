import Foundation
import Synchronization
import TranscribeCore

/// One streamed answer from a local server, as the rest of the app reads a model: snapshots, each the whole answer
/// so far with the model's thinking taken out (`ThinkFilter`). Failures are `LanguageError` only.
enum LocalCompletion {
    /// How an answer ended, for the caller's bookkeeping (never text).
    struct End: Sendable, Equatable {
        var finish: OpenAIWire.FinishReason?
        var usage: OpenAIWire.Usage?
        /// Characters of reasoning the server sent apart from the answer.
        var reasoningCharacters = 0
        /// Whether the answer's own text held a thinking block.
        var thoughtInline = false
        /// Characters of the answer as shown.
        var visibleCharacters = 0
        /// Characters of the answer's own text, thinking included.
        var rawCharacters = 0
        /// The text closed a thinking block it never opened: the chat template opens it in the prompt.
        var closedWithoutOpening = false
        /// Tool calls the answer made (counted whatever the finish reason said).
        var toolCalls = 0
    }

    /// One round of a chat that offers tools: the answer's visible text, which is held back from the reader, and
    /// the calls the model made.
    struct Round: Sendable, Equatable {
        var text: String
        var calls: [OpenAIWire.ToolCall]
    }

    /// One answer with what Transcribe has learnt about the model applied, and learnt further:
    /// - the request asks for no thinking; a server that answers 400 to that is asked once more without it, and when
    ///   that works the field is left out from then on (`LocalModelTraits.refusesNoThinking`). A server that once
    ///   answered with the field is not asked again without it (`acceptsNoThinking`): its 400 is about something else;
    /// - an answer that ends with nothing to show because the model spent it thinking is asked once more with the
    ///   thinking allowance, which later requests then get too (`thinksAnyway`), unless it called a tool;
    /// - a model whose answer closes a thinking block it never opened starts inside its thinking, so from then on
    ///   nothing of an answer shows until that block closes (`opensInThinking`). The answer that teaches this has
    ///   already shown its thinking while it streamed; its final text is right.
    /// Apart from that first answer, a retry never follows text already handed out.
    ///
    /// `confirm` runs after a finished answer and before the stream ends; what it throws ends the stream (the
    /// provider checks there that the server held the context the request was budgeted for).
    static func answers(client: LoopbackHTTPClient, profile: LocalModelProfile, traits: LocalModelTraits,
                        messages: [OpenAIWire.Message], maxResponseTokens: Int?, temperature: Double?,
                        sampling: GenerationSampling?, contextSize: Int,
                        confirm: (@Sendable () async throws -> Void)? = nil,
                        onEnd: @escaping @Sendable (End) -> Void = { _ in }) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream(bufferingPolicy: .unbounded) { continuation in
            let task = Task {
                do {
                    var asksForNoThinking = !traits.refusesNoThinking
                    var learntRefusal = false
                    for attempt in 0..<3 {
                        try Task.checkCancellation()
                        let thinks = traits.thinksAnyway
                        let startsInThinking = traits.opensInThinking
                        let request = profile.request(messages: messages, maxResponseTokens: maxResponseTokens,
                                                      temperature: temperature, sampling: sampling,
                                                      asksForNoThinking: asksForNoThinking, thinks: thinks)
                        let ended = Mutex<End?>(nil)
                        do {
                            for try await snapshot in snapshots(client: client, request: request,
                                                                contextSize: contextSize,
                                                                startsInThinking: startsInThinking,
                                                                onEnd: { end in ended.withLock { $0 = end } }) {
                                continuation.yield(snapshot)
                            }
                        } catch LanguageError.other(code: LocalErrors.Code.httpBase + 400)
                                    where asksForNoThinking && !traits.acceptsNoThinking && attempt < 2 {
                            asksForNoThinking = false
                            learntRefusal = true
                            continue
                        }
                        try Task.checkCancellation()
                        if learntRefusal { traits.refusesNoThinking = true }
                        if asksForNoThinking { traits.acceptsNoThinking = true }
                        guard let end = ended.withLock({ $0 }) else { break }
                        if end.closedWithoutOpening { traits.opensInThinking = true }
                        if end.visibleCharacters == 0, end.toolCalls == 0, thought(end, startsInThinking), !thinks,
                           attempt < 2 {
                            traits.thinksAnyway = true
                            continue
                        }
                        try await confirm?()
                        onEnd(end)
                        break
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: LocalErrors.map(error, contextSize: contextSize))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Whether the model thought during an answer: reasoning sent apart, a thinking block in the text, or text
    /// written inside the thinking the template opened.
    private static func thought(_ end: End, _ startsInThinking: Bool) -> Bool {
        end.reasoningCharacters > 0 || end.thoughtInline || (startsInThinking && end.rawCharacters > 0)
    }

    /// One round of a chat that offers the model its tools (blueprint §6, D24), with what Transcribe has learnt
    /// about the model applied, and learnt further. Nothing of it is streamed: text that comes before a call is
    /// never shown, so the caller shows the text only once the round ended without one.
    /// - A 400 to the first request is taken as a refusal of the no-thinking fields, unless the server is known to
    ///   accept them (`acceptsNoThinking`) or they were not sent: it is asked once more without them, and only when
    ///   that works are they left out from then on (`refusesNoThinking`). A 400 after that is a refusal of the
    ///   tools: `refusesTools` is set and the round throws `.unsupportedCapability`, so the chat is rebuilt without
    ///   them. A round never drops the tools by itself.
    /// - A round that ends with nothing to show because the model spent it thinking is asked once more with the
    ///   thinking allowance (`thinksAnyway`), unless it called a tool: a call needs no visible text.
    /// `round` names calls that come without an id (`call_<round>_<n>`).
    static func toolRound(client: LoopbackHTTPClient, profile: LocalModelProfile, traits: LocalModelTraits,
                          messages: [OpenAIWire.Message], tools: [OpenAIWire.Tool], round: Int,
                          maxResponseTokens: Int?, contextSize: Int) async throws -> Round {
        do {
            var asksForNoThinking = !traits.refusesNoThinking
            var retriedWithoutFields = false
            var attempt = 0
            while true {
                try Task.checkCancellation()
                let thinks = traits.thinksAnyway
                let startsInThinking = traits.opensInThinking
                let request = profile.request(messages: messages, tools: tools, maxResponseTokens: maxResponseTokens,
                                              temperature: nil, sampling: nil, asksForNoThinking: asksForNoThinking,
                                              thinks: thinks)
                let ended = Mutex<End?>(nil)
                let called = Mutex<[OpenAIWire.ToolCall]>([])
                var text = ""
                do {
                    for try await snapshot in snapshots(client: client, request: request, contextSize: contextSize,
                                                        startsInThinking: startsInThinking, round: round,
                                                        onCalls: { calls in called.withLock { $0 = calls } },
                                                        onEnd: { end in ended.withLock { $0 = end } }) {
                        text = snapshot
                    }
                } catch LanguageError.other(code: LocalErrors.Code.badRequestWithTools) {
                    if asksForNoThinking && !traits.acceptsNoThinking && !retriedWithoutFields {
                        asksForNoThinking = false
                        retriedWithoutFields = true
                        continue
                    }
                    traits.refusesTools = true
                    throw LanguageError.unsupportedCapability
                }
                try Task.checkCancellation()
                if retriedWithoutFields { traits.refusesNoThinking = true }
                if asksForNoThinking { traits.acceptsNoThinking = true }
                let calls = called.withLock { $0 }
                guard let end = ended.withLock({ $0 }) else { return Round(text: text, calls: calls) }
                if end.closedWithoutOpening { traits.opensInThinking = true }
                if calls.isEmpty, end.visibleCharacters == 0, thought(end, startsInThinking), !thinks, attempt < 2 {
                    traits.thinksAnyway = true
                    attempt += 1
                    continue
                }
                return Round(text: text, calls: calls)
            }
        } catch {
            throw LocalErrors.map(error, contextSize: contextSize)
        }
    }

    /// Sends the request and streams the visible answer. `onEnd` is called once, before the stream finishes
    /// normally; `onCalls` just before it with the tool calls the answer made, put together (`round` names those
    /// without an id). Dropping the stream, or cancelling the task reading it, closes the connection.
    static func snapshots(client: LoopbackHTTPClient, request: OpenAIWire.ChatRequest, contextSize: Int,
                          startsInThinking: Bool = false, round: Int = 0,
                          onCalls: (@Sendable ([OpenAIWire.ToolCall]) -> Void)? = nil,
                          onEnd: @escaping @Sendable (End) -> Void = { _ in }) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream(bufferingPolicy: .unbounded) { continuation in
            let task = Task {
                do {
                    try Task.checkCancellation()
                    let body: Data
                    do { body = try request.body() } catch { throw LanguageError.other(code: LocalErrors.Code.encoding) }
                    var raw = ""
                    var shown = ""
                    var end = End()
                    var calls = OpenAIWire.ToolCallAssembler()
                    var sawDone = false
                    lines: for try await line in client.lines("/v1/chat/completions", body: body) {
                        for event in OpenAIWire.events(fromLine: line) {
                            switch event {
                            case .content(let more):
                                raw += more
                                let visible = ThinkFilter.visible(raw, startsInThinking: startsInThinking)
                                if visible != shown {
                                    shown = visible
                                    continuation.yield(visible)
                                }
                            case .reasoning(let count): end.reasoningCharacters += count
                            case .toolCall(let index, let id, let name, let fragment):
                                calls.add(index: index, id: id, name: name, argumentsFragment: fragment)
                            case .finish(let reason): end.finish = reason
                            case .usage(let usage): end.usage = usage
                            case .failure(let failure): throw LocalErrors.map(failure, contextSize: contextSize)
                            case .done:
                                sawDone = true
                                break lines
                            }
                        }
                    }
                    // A cancelled task ends the line stream quietly; that is not an answer.
                    try Task.checkCancellation()
                    // A connection that just closes is a server that stopped part way, not a finished answer.
                    guard end.finish != nil || sawDone else { throw LanguageError.other(code: LocalErrors.Code.endedEarly) }
                    if end.finish == .contentFilter { throw LanguageError.guardrail }
                    // The finished answer: a `<` at its very end is text, not the start of a tag. A model that
                    // starts inside its thinking and stopped by itself without closing it did not think this time;
                    // one that ran out of tokens there gave no answer.
                    let whole = ThinkFilter.visible(raw, startsInThinking: startsInThinking && end.finish == .length,
                                                    complete: true)
                    if whole != shown {
                        shown = whole
                        continuation.yield(whole)
                    }
                    end.thoughtInline = raw.contains(ThinkFilter.open) || raw.contains(ThinkFilter.close)
                    if let close = raw.range(of: ThinkFilter.close) {
                        let open = raw.range(of: ThinkFilter.open)
                        end.closedWithoutOpening = open == nil || close.lowerBound < open!.lowerBound
                    }
                    end.rawCharacters = raw.count
                    end.visibleCharacters = shown.count
                    let made = calls.calls(round: round)
                    end.toolCalls = made.count
                    onCalls?(made)
                    onEnd(end)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: LocalErrors.map(error, contextSize: contextSize,
                                                                  hadTools: request.offersTools))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
