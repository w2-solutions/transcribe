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
    }

    /// One answer with what Transcribe has learnt about the model applied, and learnt further:
    /// - the request asks for no thinking; a server that answers 400 to that is asked once more without it, and when
    ///   that works the field is left out from then on (`LocalModelTraits.refusesNoThinking`);
    /// - an answer that ends with nothing to show because the model spent it thinking is asked once more with the
    ///   thinking allowance, which later requests then get too (`thinksAnyway`);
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
                                    where asksForNoThinking && attempt < 2 {
                            asksForNoThinking = false
                            learntRefusal = true
                            continue
                        }
                        try Task.checkCancellation()
                        if learntRefusal { traits.refusesNoThinking = true }
                        guard let end = ended.withLock({ $0 }) else { break }
                        if end.closedWithoutOpening { traits.opensInThinking = true }
                        let thought = end.reasoningCharacters > 0 || end.thoughtInline
                            || (startsInThinking && end.rawCharacters > 0)
                        if end.visibleCharacters == 0, thought, !thinks, attempt < 2 {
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

    /// Sends the request and streams the visible answer. `onEnd` is called once, before the stream finishes
    /// normally. Dropping the stream, or cancelling the task reading it, closes the connection.
    static func snapshots(client: LoopbackHTTPClient, request: OpenAIWire.ChatRequest, contextSize: Int,
                          startsInThinking: Bool = false,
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
                    onEnd(end)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: LocalErrors.map(error, contextSize: contextSize))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
