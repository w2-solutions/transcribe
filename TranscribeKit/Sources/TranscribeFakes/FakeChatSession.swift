import Foundation
import Synchronization
import TranscribeCore

/// The scripted `ChatSessioning` (`summaries-engine.md` "Targets"; `summaries-ui.md` "Seeds and hooks"). Its answer
/// is fixed and streams in `snapshotCount` growing snapshots; `Reply` scripts a refusal, a loop, a failure or an
/// answer that never ends. Tokens are 1 per 4 characters, rounded up. It records the questions asked and every
/// finished exchange; nothing is saved.
public final class FakeChatSession: ChatSessioning {
    public enum Reply: Sendable, Equatable {
        case answer(String)
        /// The answer stream fails with this error before any text.
        case fail(LanguageError)
        /// One sentence over and over, never finishing on its own: the caller's `RepetitionGuard` must stop it.
        case loop
        /// Never answers until the consumer stops.
        case hold
    }

    /// The fixed fake answer (UI tests look for it).
    public static let answer =
        "Karan said the supplier quote comes on Friday [0:04]. Liam agreed to send the drawings [0:12]."
    /// The sentence `.loop` repeats.
    public static let loopSentence = "The supplier quote comes on Friday, Karan said."

    public let info: LanguageModelInfo
    public let instructions: String
    public let toolbox: (any ChatToolbox)?
    public let history: [ChatExchange]
    public let reply: Reply
    public let snapshotCount: Int
    public let snapshotDelay: Duration

    private struct State {
        var questions: [String] = []
        var exchanges: [ChatExchange] = []
        var prewarmCount = 0
    }
    private let state = Mutex(State())

    public init(info: LanguageModelInfo = LanguageModelInfo(kind: .fake, modelID: "fake.4096", contextSize: 4096,
                                                            supportsGuidedGeneration: true),
                instructions: String, toolbox: (any ChatToolbox)? = nil, history: [ChatExchange] = [],
                reply: Reply = .answer(FakeChatSession.answer), snapshotCount: Int = 4,
                snapshotDelay: Duration = .zero) {
        self.info = info; self.instructions = instructions; self.toolbox = toolbox; self.history = history
        self.reply = reply; self.snapshotCount = max(1, snapshotCount); self.snapshotDelay = snapshotDelay
    }

    /// Questions asked, in order (answered or not).
    public var questions: [String] { state.withLock { $0.questions } }
    /// Exchanges whose answer finished.
    public var exchanges: [ChatExchange] { state.withLock { $0.exchanges } }
    public var prewarmCount: Int { state.withLock { $0.prewarmCount } }

    public func prewarm() { state.withLock { $0.prewarmCount += 1 } }

    public func countTokens(_ text: String) async throws -> Int { Self.tokens(in: text) }

    public func transcriptTokens() async throws -> Int {
        let carried = (history + exchanges).reduce(0) { $0 + Self.tokens(in: $1.question) + Self.tokens(in: $1.answer) }
        return Self.tokens(in: instructions) + carried
    }

    public func respond(to question: String, maxResponseTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        state.withLock { $0.questions.append(question) }
        let reply = reply
        let count = snapshotCount
        let delay = snapshotDelay
        return AsyncThrowingStream { continuation in
            let task = Task { [weak self] in
                do {
                    switch reply {
                    case .answer(let text):
                        for snapshot in Self.snapshots(of: text, count: count) {
                            if delay > .zero { try await Task.sleep(for: delay) }
                            try Task.checkCancellation()
                            continuation.yield(snapshot)
                        }
                        self?.state.withLock { $0.exchanges.append(ChatExchange(question: question, answer: text)) }
                        continuation.finish()
                    case .fail(let error):
                        continuation.finish(throwing: error)
                    case .loop:
                        var text = ""
                        while true {
                            if delay > .zero { try await Task.sleep(for: delay) } else { await Task.yield() }
                            try Task.checkCancellation()
                            text += (text.isEmpty ? "" : " ") + Self.loopSentence
                            continuation.yield(text)
                        }
                    case .hold:
                        while true { try await Task.sleep(for: .seconds(3_600)) }
                    }
                } catch {
                    continuation.finish(throwing: LanguageError(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// `text` in `count` growing snapshots, split on words; the last is `text` itself.
    public static func snapshots(of text: String, count: Int) -> [String] {
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        let n = max(1, min(count, words.count))
        return (1...n).map { i in
            i == n ? text : words.prefix(words.count * i / n).joined(separator: " ")
        }
    }

    static func tokens(in text: String) -> Int { (text.count + 3) / 4 }
}
