import Foundation
import Synchronization
import TranscribeCore

/// The scripted `ChatSessioning` (`summaries-engine.md` "Targets"; `summaries-ui.md` "Seeds and hooks"). Its answer
/// is fixed and streams in `snapshotCount` growing snapshots; `Reply` scripts a refusal, a loop, a failure, an
/// answer that never ends, or one that stops part way and never ends. Tokens are 1 per 4 characters, rounded up. It
/// records the questions asked and every finished exchange (one whose last snapshot the consumer took); nothing is
/// saved.
///
/// As a real model does, it can call its tools before answering (`toolCalls`, in order, each output held in the
/// session like a real transcript's tool entries) and, with `enforcesContext`, fails a turn with `.contextExceeded`
/// when what it holds, the question, the tool outputs and `maxResponseTokens` do not fit its context; `peakTokens`
/// is the most one turn took (M15).
public final class FakeChatSession: ChatSessioning {
    public enum Reply: Sendable, Equatable {
        case answer(String)
        /// The answer stream fails with this error before any text.
        case fail(LanguageError)
        /// One sentence over and over, never finishing on its own: the caller's `RepetitionGuard` must stop it.
        case loop
        /// Never answers until the consumer stops.
        case hold
        /// Streams this text in growing snapshots, then never ends until the consumer stops (M15).
        case holdAfter(String)
        /// Streams the first `snapshots` snapshots of this text, then fails with `error` (M15 review: a
        /// `contextExceeded` part way through an answer).
        case failAfter(String, snapshots: Int, error: LanguageError)
    }

    /// A tool call the session makes before answering (M15).
    public enum ToolCall: Sendable, Equatable {
        case search(String)
        case read(from: String, to: String)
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
    public let toolCalls: [ToolCall]
    public let enforcesContext: Bool
    /// Replies that take the place of `reply` for the next answers, one each (shared by a provider's sessions).
    public let replies: FakeChatReplies?
    /// Holds every token count while closed (shared by a provider's sessions).
    public let countGate: FakeCountGate?

    private struct State {
        var questions: [String] = []
        var exchanges: [ChatExchange] = []
        var toolOutputs: [String] = []
        var prewarmCount = 0
        var peakTokens = 0
        var maxResponseTokens: [Int?] = []
    }
    private let state = Mutex(State())

    public init(info: LanguageModelInfo = LanguageModelInfo(kind: .fake, modelID: "fake.4096", contextSize: 4096,
                                                            supportsGuidedGeneration: true),
                instructions: String, toolbox: (any ChatToolbox)? = nil, history: [ChatExchange] = [],
                reply: Reply = .answer(FakeChatSession.answer), snapshotCount: Int = 4,
                snapshotDelay: Duration = .zero, toolCalls: [ToolCall] = [], enforcesContext: Bool = false,
                replies: FakeChatReplies? = nil, countGate: FakeCountGate? = nil) {
        self.info = info; self.instructions = instructions; self.toolbox = toolbox; self.history = history
        self.reply = reply; self.snapshotCount = max(1, snapshotCount); self.snapshotDelay = snapshotDelay
        self.toolCalls = toolCalls; self.enforcesContext = enforcesContext
        self.replies = replies; self.countGate = countGate
    }

    /// Questions asked, in order (answered or not).
    public var questions: [String] { state.withLock { $0.questions } }
    /// Exchanges whose answer finished.
    public var exchanges: [ChatExchange] { state.withLock { $0.exchanges } }
    public var prewarmCount: Int { state.withLock { $0.prewarmCount } }
    /// Every tool output, in order, over every turn.
    public var toolOutputs: [String] { state.withLock { $0.toolOutputs } }
    /// The most tokens one turn took: what the session held, the question, its tool outputs and the answer's limit.
    public var peakTokens: Int { state.withLock { $0.peakTokens } }
    /// The `maxResponseTokens` of every question.
    public var maxResponseTokens: [Int?] { state.withLock { $0.maxResponseTokens } }

    public func prewarm() { state.withLock { $0.prewarmCount += 1 } }

    public func countTokens(_ text: String) async throws -> Int {
        await countGate?.wait()
        return Self.tokens(in: text)
    }

    public func transcriptTokens() async throws -> Int {
        await countGate?.wait()
        return heldTokens()
    }

    private func heldTokens() -> Int {
        let (exchanges, outputs) = state.withLock { ($0.exchanges, $0.toolOutputs) }
        let carried = (history + exchanges).reduce(0) { $0 + Self.tokens(in: $1.question) + Self.tokens(in: $1.answer) }
        return Self.tokens(in: instructions) + carried + outputs.reduce(0) { $0 + Self.tokens(in: $1) }
    }

    /// Snapshots are made on demand, one per read (nothing is buffered ahead of the consumer), so a slow reader or
    /// an endless `.loop` never piles up text. The exchange is recorded only when the consumer takes the answer's
    /// last snapshot: a stopped answer is never in `exchanges` or `transcriptTokens()`.
    public func respond(to question: String, maxResponseTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        state.withLock { $0.questions.append(question); $0.maxResponseTokens.append(maxResponseTokens) }
        let reply = replies?.next() ?? reply
        let delay = snapshotDelay
        let snapshots: [String]
        switch reply {
        case .answer(let text), .holdAfter(let text): snapshots = Self.snapshots(of: text, count: snapshotCount)
        case .failAfter(let text, let n, _): snapshots = Array(Self.snapshots(of: text, count: snapshotCount).prefix(n))
        case .fail, .loop, .hold: snapshots = []
        }
        let progress = ChatProgress()
        return AsyncThrowingStream(unfolding: { [self] in
            do {
                if progress.begin() {
                    try await runTools(question: question, maxResponseTokens: maxResponseTokens)
                }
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
                case .holdAfter:
                    if delay > .zero { try await Task.sleep(for: delay) }
                    try Task.checkCancellation()
                    if let (next, _) = progress.take(from: snapshots) { return next }
                    while true { try await Task.sleep(for: .seconds(3_600)) }
                case .failAfter(_, _, let error):
                    if delay > .zero { try await Task.sleep(for: delay) }
                    try Task.checkCancellation()
                    if let (next, _) = progress.take(from: snapshots) { return next }
                    throw error
                }
            } catch {
                throw LanguageError(error)
            }
        })
    }

    /// The turn's tool calls, each output held by the session; then, with `enforcesContext`, the turn's whole size
    /// checked against the context.
    private func runTools(question: String, maxResponseTokens: Int?) async throws {
        let held = heldTokens()
        var outputs: [String] = []
        if let toolbox {
            for call in toolCalls {
                try Task.checkCancellation()
                switch call {
                case .search(let query): outputs.append(await toolbox.searchTranscript(query: query))
                case .read(let from, let to): outputs.append(await toolbox.readTranscript(from: from, to: to))
                }
            }
        }
        let total = held + Self.tokens(in: question) + outputs.reduce(0) { $0 + Self.tokens(in: $1) }
            + (maxResponseTokens ?? 0)
        state.withLock {
            $0.toolOutputs += outputs
            $0.peakTokens = max($0.peakTokens, total)
        }
        if enforcesContext, total > info.contextSize {
            throw LanguageError.contextExceeded(limit: info.contextSize, used: total)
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

/// How far one answer has been read: the snapshots taken, or the loop's text so far.
private final class ChatProgress: Sendable {
    private let state = Mutex((taken: 0, text: "", begun: false))

    /// True the first time only: the turn's tools run before its first snapshot.
    func begin() -> Bool {
        state.withLock { s in
            defer { s.begun = true }
            return !s.begun
        }
    }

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

/// Replies a test queues for a provider's next chat answers, one per answer, in place of the provider's own reply
/// (M15 review: an answer that finishes, then one that loops, then one that finishes).
public final class FakeChatReplies: Sendable {
    private let queue = Mutex<[FakeChatSession.Reply]>([])

    public init() {}

    public func enqueue(_ replies: FakeChatSession.Reply...) { queue.withLock { $0 += replies } }

    /// The next queued reply, or nil when none is left.
    func next() -> FakeChatSession.Reply? {
        queue.withLock { $0.isEmpty ? nil : $0.removeFirst() }
    }
}

/// Holds every token count of a provider's chat sessions while closed (M15 review: a turn stopped, or the chat reset,
/// while it measures). Open until closed.
public final class FakeCountGate: Sendable {
    private struct State {
        var open = true
        var waiters: [CheckedContinuation<Void, Never>] = []
    }
    private let state = Mutex(State())

    public init() {}

    /// Counts made from now on wait until `open()`.
    public func close() { state.withLock { $0.open = false } }

    /// Lets every waiting count go on, and every later one through.
    public func open() {
        let waiting = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            s.open = true
            defer { s.waiters = [] }
            return s.waiters
        }
        for c in waiting { c.resume() }
    }

    /// How many counts wait now.
    public var waiting: Int { state.withLock { $0.waiters.count } }

    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let open = state.withLock { s -> Bool in
                if !s.open { s.waiters.append(c) }
                return s.open
            }
            if open { c.resume() }
        }
    }
}
