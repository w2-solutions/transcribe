import Foundation
import TranscribeCore

/// What one Claude model is, as a generator or chat session uses it.
struct ClaudeModelProfile: Sendable, Equatable {
    /// Anthropic's id ("claude-opus-5-5").
    var model: String
    /// The context the summariser plans for. Claude's models take far more (1M), but a recording's transcript fits
    /// in this whole, and a bound keeps one request's cost bounded too.
    var contextSize: Int

    static let plannedContext = 200_000

    init(model: String, maxInputTokens: Int? = nil) {
        self.model = model
        contextSize = min(maxInputTokens ?? Self.plannedContext, Self.plannedContext)
    }

    var info: LanguageModelInfo {
        LanguageModelInfo(kind: .remoteAPI, modelID: model, contextSize: contextSize, supportsGuidedGeneration: false,
                          supportsTools: true)
    }
}

/// A token estimate: Anthropic counts tokens only through a request of its own, and the summariser counts often.
/// About three characters a token for English, two for other scripts, so it errs high, which only makes chunks
/// smaller.
enum ClaudeTokenEstimate {
    static let perMessage = 8

    static func tokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var ascii = 0, other = 0
        for scalar in text.unicodeScalars { if scalar.isASCII { ascii += 1 } else { other += 1 } }
        return (ascii + 2) / 3 + (other + 1) / 2
    }

    static func message(_ text: String) -> Int { tokens(text) + perMessage }

    static func message(_ m: ClaudeWire.Message) -> Int {
        let encoder = JSONEncoder()
        let data = (try? encoder.encode(JSONValue.array(m.content))) ?? Data()
        return tokens(String(decoding: data, as: UTF8.self)) + perMessage
    }
}

/// `TextGenerating` over one Claude model (`summaries-engine.md` "Protocols in TranscribeCore"): every call is one
/// streamed request with only its own instructions and prompt, the caller's `RepetitionGuard` run on every snapshot
/// (when it trips, reading stops, which cancels the request). No guided generation: the summariser uses its labelled
/// plain text, which Claude's models write reliably. Throws only `LanguageError`. Holds no text and logs nothing.
final class ClaudeTextGenerator: TextGenerating {
    /// Room for the model's own thinking on top of the answer: Claude's current models think adaptively, and
    /// `max_tokens` counts that thinking too.
    static let thinkingAllowance = 4_000

    let info: LanguageModelInfo
    private let profile: ClaudeModelProfile
    private let transport: any ClaudeTransport
    private let apiKey: String
    private let onFailure: @Sendable (LanguageError) -> Void
    private let onSuccess: @Sendable () -> Void

    init(profile: ClaudeModelProfile, transport: any ClaudeTransport, apiKey: String,
         onFailure: @escaping @Sendable (LanguageError) -> Void = { _ in },
         onSuccess: @escaping @Sendable () -> Void = {}) {
        self.profile = profile
        self.transport = transport
        self.apiKey = apiKey
        self.onFailure = onFailure
        self.onSuccess = onSuccess
        info = profile.info
    }

    func countTokens(instructions: String) async throws -> Int {
        ClaudeTokenEstimate.message(instructions) + ClaudeTokenEstimate.tokens(Self.wordLimit(1_000))
    }

    func countTokens(prompt: String) async throws -> Int { ClaudeTokenEstimate.message(prompt) }

    /// The answer's length in words: `max_tokens` also holds the model's thinking, so the answer's own limit is said
    /// in the instructions (as for a local model, `LocalTextGenerator.wordLimit`).
    static func wordLimit(_ maxResponseTokens: Int) -> String {
        "Keep the whole answer under \(max(10, maxResponseTokens * 60 / 100 / 10 * 10)) words."
    }

    /// Short jobs think little; a summary's own calls think a little more.
    static func effort(_ purpose: GenerationPurpose) -> ClaudeWire.Effort {
        switch purpose {
        case .title, .tags, .other: .low
        case .notes, .combine, .draft, .labelledText: .medium
        }
    }

    /// The request a call sends (for tests too).
    func request(_ r: GenerationRequest) -> ClaudeRequest {
        let system = [r.instructions, r.maxResponseTokens.map(Self.wordLimit) ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " ")
        let body = ClaudeWire.requestBody(model: profile.model, system: system,
                                          messages: [.text(.user, r.prompt)],
                                          maxTokens: (r.maxResponseTokens ?? 4_096) + Self.thinkingAllowance,
                                          effort: Self.effort(r.purpose))
        return ClaudeRequest(method: .post, path: "/v1/messages", body: body, apiKey: apiKey)
    }

    func generate(_ request: GenerationRequest,
                  guard repetitionGuard: RepetitionGuard) async throws -> GenerationResult {
        do {
            let sending = self.request(request)
            let transport = transport
            let contextSize = info.contextSize
            let snapshots = AsyncThrowingStream<String, any Error>(bufferingPolicy: .bufferingNewest(1)) { continuation in
                let task = Task {
                    do {
                        _ = try await ClaudeCall.run(sending, transport: transport, contextSize: contextSize) {
                            continuation.yield($0)
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
            let result = try await repetitionGuard.watch(snapshots)
            try Task.checkCancellation()
            onSuccess()
            return result
        } catch {
            let mapped = ClaudeErrors.map(error)
            if mapped != .cancelled { onFailure(mapped) }
            throw mapped
        }
    }

    /// No guided generation (`info.supportsGuidedGeneration` is false): the summariser never calls this.
    func generateDraft(_ request: GenerationRequest) async throws -> SummaryDraftValue {
        throw LanguageError.unsupportedCapability
    }
}
