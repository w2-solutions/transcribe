import Foundation
import TranscribeCore

/// `TextGenerating` over a model server on this Mac (`summaries-engine.md` "Protocols in TranscribeCore"). Every call
/// is one request with only its own instructions and prompt, so nothing carries over between calls; the answer
/// always streams, with the caller's `RepetitionGuard` run on every snapshot (when it trips, reading stops, which
/// closes the connection and so stops the server). Throws only `LanguageError`. Holds no text and logs nothing.
final class LocalTextGenerator: TextGenerating {
    let info: LanguageModelInfo
    private let client: LoopbackHTTPClient
    private let profile: LocalModelProfile
    private let traits: LocalModelTraits
    /// Told about every failed call, so the provider can look at the server again at once.
    private let onFailure: @Sendable (LanguageError) -> Void
    private let onEnd: @Sendable (LocalCompletion.End) -> Void
    /// Run after every finished answer (`LocalCompletion.answers`).
    private let confirm: (@Sendable () async throws -> Void)?

    init(client: LoopbackHTTPClient, profile: LocalModelProfile, traits: LocalModelTraits = LocalModelTraits(),
         confirm: (@Sendable () async throws -> Void)? = nil,
         onFailure: @escaping @Sendable (LanguageError) -> Void = { _ in },
         onEnd: @escaping @Sendable (LocalCompletion.End) -> Void = { _ in }) {
        self.confirm = confirm
        self.client = client
        self.profile = profile
        self.traits = traits
        self.onFailure = onFailure
        self.onEnd = onEnd
        info = profile.info(thinks: traits.thinksAnyway, refusesTools: traits.refusesTools)
    }

    /// Estimates (`LocalTokenEstimate`): the OpenAI-compatible API has no tokenizer. The instructions' count
    /// includes the word limit `generate` adds to them.
    func countTokens(instructions: String) async throws -> Int {
        LocalTokenEstimate.message(instructions) + LocalTokenEstimate.tokens(Self.wordLimit(1_000))
    }

    /// The answer's length, said in words. A local model does not know its token limit and writes until the server
    /// cuts it off: measured on qwen3:14b (2026-12-10), notes on one chunk ended at the limit (`length`) 3 times
    /// of 3 without this line and by themselves (`stop`, 280 to 355 tokens of 486) 3 times of 3 with it. A little
    /// over half a word per token leaves room for names, numbers and punctuation.
    static func wordLimit(_ maxResponseTokens: Int) -> String {
        "Keep the whole answer under \(max(10, maxResponseTokens * 55 / 100 / 10 * 10)) words."
    }

    func countTokens(prompt: String) async throws -> Int { LocalTokenEstimate.message(prompt) }

    func generate(_ request: GenerationRequest,
                  guard repetitionGuard: RepetitionGuard) async throws -> GenerationResult {
        do {
            try Task.checkCancellation()
            var messages: [OpenAIWire.Message] = []
            let instructions = [request.instructions, request.maxResponseTokens.map(Self.wordLimit) ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " ")
            if !instructions.isEmpty { messages.append(.init(role: .system, content: instructions)) }
            messages.append(.init(role: .user, content: request.prompt))
            let stream = LocalCompletion.answers(client: client, profile: profile, traits: traits, messages: messages,
                                                 maxResponseTokens: request.maxResponseTokens,
                                                 temperature: request.temperature, sampling: request.sampling,
                                                 contextSize: info.contextSize, confirm: confirm, onEnd: onEnd)
            let result = try await repetitionGuard.watch(stream)
            // A cancelled task ends the stream quietly, which would read as a finished (and cut) answer.
            try Task.checkCancellation()
            return result
        } catch {
            let mapped = LocalErrors.map(error, contextSize: info.contextSize)
            onFailure(mapped)
            throw mapped
        }
    }

    /// No guided generation (`LocalModelProfile.info`): the summariser never calls this for a local model.
    func generateDraft(_ request: GenerationRequest) async throws -> SummaryDraftValue {
        throw LanguageError.unsupportedCapability
    }
}
