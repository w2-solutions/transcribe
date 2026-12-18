import Foundation
import Synchronization
import TranscribeCore

/// What one scripted call does.
public enum ScriptedReply: Sendable, Equatable {
    /// Plain text, streamed as growing snapshots (`wordsPerSnapshot` words at a time, then the whole text).
    case text(String)
    /// Exactly these snapshots, each the whole answer so far.
    case snapshots([String])
    /// A structured draft (for `generateDraft`; a plain-text call that gets one fails with `.decoding`).
    case draft(SummaryDraftValue)
    case fail(LanguageError)
    /// Never finishes until the calling task is cancelled (then `.cancelled`).
    case hold
}

/// The scripted `TextGenerating` for `swift test`, fake-engine and UI-test runs (`summaries-engine.md` "Targets").
/// One token is 1 per `charsPerToken` characters (4, rounded up); the context is configurable. Replies come from the
/// queue (`enqueue`) first, then from the responder. Plain-text calls stream their snapshots through the caller's
/// `RepetitionGuard`, as the real generator does, so a scripted loop is cut early. With `limitsResponses` (the
/// default) an answer stops at the request's `maxResponseTokens`, as a real model's does: plain text is cut to
/// `maxResponseTokens × charsPerToken` characters, and a draft that would be longer fails with `.decoding` (guided
/// output cut short does not decode).
///
/// It records every request, every count and how many snapshots each plain-text call delivered, and the peak
/// number of calls in flight. Throws only `LanguageError`.
public actor ScriptedTextGenerator: TextGenerating {
    public typealias Responder = @Sendable (GenerationRequest) -> ScriptedReply

    public nonisolated let info: LanguageModelInfo
    public nonisolated let charsPerToken: Int
    /// Whether instructions + prompt + `maxResponseTokens` over the context throw `.contextExceeded`, as a real
    /// model's would.
    public nonisolated let enforcesContext: Bool
    /// Whether answers stop at the request's `maxResponseTokens`.
    public nonisolated let limitsResponses: Bool
    private let responder: Responder
    /// How long each call waits before it takes its reply (it counts as in flight while it waits).
    public nonisolated let callDelay: Duration
    /// How long each snapshot takes to arrive.
    public nonisolated let snapshotDelay: Duration
    private let wordsPerSnapshot: Int
    private var queue: [ScriptedReply] = []

    /// Every `generate` and `generateDraft` request, in order.
    public private(set) var requests: [GenerationRequest] = []
    /// Every prompt passed to `countTokens(prompt:)`, in order.
    public private(set) var countedPrompts: [String] = []
    /// Every text passed to `countTokens(instructions:)`, in order.
    public private(set) var countedInstructions: [String] = []
    /// Per plain-text call that streamed, how many snapshots the guard read before it returned.
    public private(set) var snapshotsDelivered: [Int] = []
    /// Peak number of calls running at once, counted from the moment a call starts (its call delay included) until
    /// it returns or throws.
    public private(set) var maxInFlight = 0
    private var inFlight = 0

    public init(contextSize: Int = 4096, supportsGuidedGeneration: Bool = true, modelID: String? = nil,
                charsPerToken: Int = 4, enforcesContext: Bool = true, limitsResponses: Bool = true,
                callDelay: Duration = .zero,
                snapshotDelay: Duration = .zero, wordsPerSnapshot: Int = 4, supportsTools: Bool = true,
                responder: @escaping Responder = ScriptedTextGenerator.defaultReply) {
        self.info = LanguageModelInfo(kind: .fake, modelID: modelID ?? "fake.\(contextSize)",
                                      contextSize: contextSize, supportsGuidedGeneration: supportsGuidedGeneration,
                                      supportsTools: supportsTools)
        self.charsPerToken = max(1, charsPerToken)
        self.enforcesContext = enforcesContext
        self.limitsResponses = limitsResponses
        self.callDelay = callDelay
        self.snapshotDelay = snapshotDelay
        self.wordsPerSnapshot = max(1, wordsPerSnapshot)
        self.responder = responder
    }

    /// Replies for the next calls, used before the responder.
    public func enqueue(_ replies: ScriptedReply...) { queue += replies }
    public func enqueue(contentsOf replies: [ScriptedReply]) { queue += replies }

    /// Tokens in a text: characters / `charsPerToken`, rounded up.
    public nonisolated func tokens(in text: String) -> Int {
        (text.count + charsPerToken - 1) / charsPerToken
    }

    /// Tokens in a draft: every field and item, one line each.
    public nonisolated func tokens(in draft: SummaryDraftValue) -> Int {
        let lines = [draft.title ?? "", draft.overview] + draft.keyPoints + draft.keyPointDetails.flatMap { $0 }
            + draft.decisions
            + draft.actionItems.map { ($0.owner.map { $0 + ": " } ?? "") + $0.text }
            + draft.actionGroups.compactMap(\.title)
        return tokens(in: lines.joined(separator: "\n"))
    }

    public func countTokens(instructions: String) async throws -> Int {
        countedInstructions.append(instructions)
        return tokens(in: instructions)
    }

    public func countTokens(prompt: String) async throws -> Int {
        countedPrompts.append(prompt)
        return tokens(in: prompt)
    }

    public func generate(_ request: GenerationRequest,
                         guard repetitionGuard: RepetitionGuard) async throws -> GenerationResult {
        enter()
        defer { inFlight -= 1 }
        do {
            let reply = try await begin(request, guided: false)
            var snapshots: [String]
            switch reply {
            case .text(let text): snapshots = Self.snapshots(of: text, wordsPerSnapshot: wordsPerSnapshot)
            case .snapshots(let list): snapshots = list
            case .draft: throw LanguageError.decoding
            case .fail(let error): throw error
            case .hold: try await Self.holdUntilCancelled()
            }
            if limitsResponses, let limit = request.maxResponseTokens {
                // The stream stops at the limit: snapshots past it are cut there, and repeats of the cut one dropped.
                let characters = max(0, limit) * charsPerToken
                var cut: [String] = []
                for snapshot in snapshots {
                    let s = snapshot.count > characters ? String(snapshot.prefix(characters)) : snapshot
                    if cut.last != s { cut.append(s) }
                    if snapshot.count > characters { break }
                }
                snapshots = cut
            }
            let feed = SnapshotFeed(snapshots)
            let delay = snapshotDelay
            let stream = AsyncThrowingStream<String, any Error>(unfolding: {
                if delay > .zero { try await Task.sleep(for: delay) }
                try Task.checkCancellation()
                return feed.next()
            })
            let result = try await repetitionGuard.watch(stream)
            snapshotsDelivered.append(feed.delivered)
            return result
        } catch {
            throw LanguageError(error)
        }
    }

    public func generateDraft(_ request: GenerationRequest) async throws -> SummaryDraftValue {
        enter()
        defer { inFlight -= 1 }
        do {
            let reply = try await begin(request, guided: true)
            switch reply {
            case .draft(let draft):
                if limitsResponses, let limit = request.maxResponseTokens, tokens(in: draft) > limit {
                    throw LanguageError.decoding
                }
                return draft
            case .fail(let error): throw error
            case .hold: try await Self.holdUntilCancelled()
            case .text, .snapshots: throw LanguageError.decoding
            }
        } catch {
            throw LanguageError(error)
        }
    }

    // MARK: Calls

    /// Counts a call as in flight; the caller's `defer` ends it, whatever the call throws.
    private func enter() {
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
    }

    /// Records the request, waits the call delay, checks the context and guided support, then takes the reply.
    private func begin(_ request: GenerationRequest, guided: Bool) async throws -> ScriptedReply {
        requests.append(request)
        if callDelay > .zero { try await Task.sleep(for: callDelay) }
        try Task.checkCancellation()
        if guided && !info.supportsGuidedGeneration { throw LanguageError.unsupportedCapability }
        if enforcesContext {
            let used = tokens(in: request.instructions) + tokens(in: request.prompt) + (request.maxResponseTokens ?? 0)
            if used > info.contextSize { throw LanguageError.contextExceeded(limit: info.contextSize, used: used) }
        }
        return queue.isEmpty ? responder(request) : queue.removeFirst()
    }

    private static func holdUntilCancelled() async throws -> Never {
        while true { try await Task.sleep(for: .seconds(3_600)) }
    }

    /// Growing prefixes of `text`, `wordsPerSnapshot` words at a time; the last is `text` itself.
    public static func snapshots(of text: String, wordsPerSnapshot: Int) -> [String] {
        var out: [String] = []
        var wordsSeen = 0
        var inWord = false
        for idx in text.indices {
            let isSpace = text[idx].isWhitespace
            if !isSpace && !inWord {
                if wordsSeen > 0, wordsSeen % wordsPerSnapshot == 0 {
                    out.append(String(text[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines))
                }
                wordsSeen += 1
            }
            inWord = !isSpace
        }
        out.append(text)
        return out
    }

    // MARK: The default replies (fake-engine and UI-test runs)

    /// Plausible text built from the prompt's last line, by purpose: notes, a draft, the labelled text, a title.
    public static let defaultReply: Responder = { request in
        let long = ScriptedTextGenerator.gist(of: request.prompt, words: 24)
        let short = ScriptedTextGenerator.gist(of: request.prompt, words: 10)
        let title = "Conversation summary"
        switch request.purpose {
        case .notes, .combine:
            return .text("- " + long)
        case .draft:
            return .draft(SummaryDraftValue(title: title, overview: long, keyPoints: [short]))
        case .labelledText:
            return .text("TITLE: \(title)\nOVERVIEW: \(long)\nPOINTS:\n- \(short)")
        case .title:
            return .text(title)
        case .tags:
            let picked = ScriptedTextGenerator.tagsNamed(in: request.prompt)
            return .text(picked.isEmpty ? TagSuggester.noneAnswer : picked.joined(separator: "\n"))
        case .other:
            return .text(long)
        }
    }

    /// The fake's tag choice (`auto-tags.md`), deterministic so UI tests can see automatic tags: the listed names
    /// (`TagSuggester.prompt`) that appear in the summary as whole words, any letter case, in the list's order, at most
    /// `TagSuggester.maxTags`. None appear: none. A space request (`SpaceSuggester.prompt`) is read the same way, and
    /// the first space named wins.
    public static func tagsNamed(in prompt: String) -> [String] {
        let lines = prompt.components(separatedBy: "\n")
        guard let tagsAt = lines.firstIndex(of: TagSuggester.tagsHeading)
                ?? lines.firstIndex(of: SpaceSuggester.spacesHeading),
              let summaryAt = lines.firstIndex(of: TagSuggester.summaryHeading), summaryAt > tagsAt else { return [] }
        let names = lines[(tagsAt + 1)..<summaryAt].compactMap { line -> String? in
            guard line.hasPrefix("- ") else { return nil }
            let name = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
        let summary = lines[(summaryAt + 1)...].joined(separator: "\n").lowercased()
        return Array(names.filter { containsWord($0.lowercased(), in: summary) }.prefix(TagSuggester.maxTags))
    }

    /// Whether `word` (already lower-cased) appears in `text` with no letter or digit right before or after it.
    static func containsWord(_ word: String, in text: String) -> Bool {
        guard !word.isEmpty else { return false }
        var searchFrom = text.startIndex
        while let range = text.range(of: word, range: searchFrom..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            let isBoundary: (Character?) -> Bool = { c in c.map { !$0.isLetter && !$0.isNumber } ?? true }
            if isBoundary(before), isBoundary(after) { return true }
            searchFrom = text.index(after: range.lowerBound)
        }
        return false
    }

    /// The first `words` words of the last non-empty line of `prompt`.
    static func gist(of prompt: String, words: Int) -> String {
        let line = prompt.split(whereSeparator: \.isNewline).last(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) ?? ""
        let text = line.split(whereSeparator: { $0.isWhitespace }).prefix(words).joined(separator: " ")
        return text.isEmpty ? "A short conversation." : text
    }
}

/// The snapshots of one call, handed out one at a time; `delivered` counts what the consumer took.
private final class SnapshotFeed: Sendable {
    private let state: Mutex<(snapshots: [String], delivered: Int)>

    init(_ snapshots: [String]) { state = Mutex((snapshots, 0)) }

    func next() -> String? {
        state.withLock { s in
            guard s.delivered < s.snapshots.count else { return nil }
            defer { s.delivered += 1 }
            return s.snapshots[s.delivered]
        }
    }

    var delivered: Int { state.withLock { $0.delivered } }
}
