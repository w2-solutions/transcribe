import Foundation
import Synchronization
import TranscribeCore

/// The scripted `ChatSessioning` (`summaries-engine.md` "Targets"; `summaries-ui.md` "Seeds and hooks"). Its answer
/// is fixed and streams in `snapshotCount` growing snapshots; `Reply` scripts a refusal, a loop, a failure or an
/// answer that never ends. Tokens are 1 per 4 characters, rounded up. It records the questions asked and every
/// finished exchange (one whose last snapshot the consumer took); nothing is saved.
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

    /// Snapshots are made on demand, one per read (nothing is buffered ahead of the consumer), so a slow reader or
    /// an endless `.loop` never piles up text. The exchange is recorded only when the consumer takes the answer's
    /// last snapshot: a stopped answer is never in `exchanges` or `transcriptTokens()`.
    public func respond(to question: String, maxResponseTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        state.withLock { $0.questions.append(question) }
        let reply = reply
        let delay = snapshotDelay
        let snapshots: [String]
        if case .answer(let text) = reply { snapshots = Self.snapshots(of: text, count: snapshotCount) } else { snapshots = [] }
        let progress = ChatProgress()
        return AsyncThrowingStream(unfolding: { [self] in
            do {
                switch reply {
                case .answer(let text):
                    if delay > .zero { try await Task.sleep(for: delay) }
                    try Task.checkCancellation()
                    guard let (next, isLast) = progress.take(from: snapshots) else { return nil }
                    if isLast {
                        state.withLock { $0.exchanges.append(ChatExchange(question: question, answer: text)) }
                    }
                    return next
                case .fail(let error):
                    throw error
                case .loop:
                    if delay > .zero { try await Task.sleep(for: delay) }
                    try Task.checkCancellation()
                    return progress.append(Self.loopSentence)
                case .hold:
                    while true { try await Task.sleep(for: .seconds(3_600)) }
                }
            } catch {
                throw LanguageError(error)
            }
        })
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

/// How far one answer has been read: the snapshots taken, or the loop's text so far.
private final class ChatProgress: Sendable {
    private let state = Mutex((taken: 0, text: ""))

    /// The next snapshot and whether it is the last, or nil when all were taken.
    func take(from snapshots: [String]) -> (String, Bool)? {
        state.withLock { s in
            guard s.taken < snapshots.count else { return nil }
            s.taken += 1
            return (snapshots[s.taken - 1], s.taken == snapshots.count)
        }
    }

    /// The text with one more sentence.
    func append(_ sentence: String) -> String {
        state.withLock { s in
            s.text += (s.text.isEmpty ? "" : " ") + sentence
            return s.text
        }
    }
}
