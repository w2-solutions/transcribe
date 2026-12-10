import Foundation
import Synchronization
import TranscribeCore

/// A chat over one transcript on a model server on this Mac (`summaries-ui.md` "Model"). The server keeps nothing
/// between requests, so the session holds the conversation itself: the instructions, the carried questions and
/// answers, and each finished exchange, all sent again with every question. An answer that fails or is stopped
/// leaves no half exchange behind.
///
/// The transcript is in the instructions (whole-transcript chat). A toolbox is accepted and not yet offered to the
/// model (`info.supportsTools` is false, so the chat's instructions name no tools): the chat engine sends the
/// passages its own search found with each question, which is what a long transcript is answered from until tool
/// calls are built.
///
/// Throws only `LanguageError`. Holds no text beyond the conversation and logs nothing.
final class LocalChatSession: ChatSessioning {
    let info: LanguageModelInfo
    private let client: LoopbackHTTPClient
    private let profile: LocalModelProfile
    private let traits: LocalModelTraits
    private let onFailure: @Sendable (LanguageError) -> Void
    private let confirm: (@Sendable () async throws -> Void)?
    private let messages: Mutex<[OpenAIWire.Message]>

    init(client: LoopbackHTTPClient, profile: LocalModelProfile, traits: LocalModelTraits = LocalModelTraits(),
         instructions: String, history: [ChatExchange],
         confirm: (@Sendable () async throws -> Void)? = nil,
         onFailure: @escaping @Sendable (LanguageError) -> Void = { _ in }) {
        self.confirm = confirm
        self.client = client
        self.profile = profile
        self.traits = traits
        self.onFailure = onFailure
        info = profile.info(thinks: traits.thinksAnyway)
        var messages = [OpenAIWire.Message(role: .system, content: instructions)]
        for exchange in history {
            messages.append(.init(role: .user, content: exchange.question))
            messages.append(.init(role: .assistant, content: exchange.answer))
        }
        self.messages = Mutex(messages)
    }

    /// Nothing to do: the server loads the model at the first question and keeps it for a few minutes by itself.
    func prewarm() {}

    func countTokens(_ text: String) async throws -> Int { LocalTokenEstimate.message(text) }

    /// The instructions, the carried history and every exchange so far, as the server will be sent them.
    func transcriptTokens() async throws -> Int {
        messages.withLock { $0.reduce(0) { $0 + LocalTokenEstimate.message($1.content) } }
    }

    /// The exchanges held, for tests.
    var heldMessages: [OpenAIWire.Message] { messages.withLock { $0 } }

    /// The answer's snapshots, newest kept when the reader is slower than the model (each is the whole answer so
    /// far). Ending the stream (the reader stops or is cancelled) closes the connection and stops the answer.
    func respond(to question: String, maxResponseTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        let asked = OpenAIWire.Message(role: .user, content: question)
        let sending = messages.withLock { $0 } + [asked]
        let client = client
        let profile = profile
        let traits = traits
        let contextSize = info.contextSize
        let onFailure = onFailure
        let confirm = confirm
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task { [weak self] in
                do {
                    try Task.checkCancellation()
                    var answer = ""
                    // The server's own sampling: a chat answer needs no fixed seed.
                    let answers = LocalCompletion.answers(client: client, profile: profile, traits: traits,
                                                          messages: sending, maxResponseTokens: maxResponseTokens,
                                                          temperature: nil, sampling: nil, contextSize: contextSize,
                                                          confirm: confirm)
                    for try await snapshot in answers {
                        answer = snapshot
                        continuation.yield(snapshot)
                    }
                    // A cancelled task ends the inner stream quietly: that is a stopped answer, not a finished one.
                    try Task.checkCancellation()
                    self?.messages.withLock { $0 += [asked, .init(role: .assistant, content: answer)] }
                    continuation.finish()
                } catch {
                    let mapped = LocalErrors.map(error, contextSize: contextSize)
                    if mapped != .cancelled { onFailure(mapped) }
                    continuation.finish(throwing: mapped)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
