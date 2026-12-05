import Foundation
import FoundationModels
import TranscribeCore

/// `TextGenerating` over Apple's on-device model (`summaries-engine.md` "Protocols in TranscribeCore"). Every call
/// runs in a fresh `LanguageModelSession`, so nothing carries over between calls; plain text always streams, with the
/// caller's `RepetitionGuard` run on every snapshot (when it trips, iteration stops, which drops the stream). Throws
/// only `LanguageError` (`AppleErrors.map`). Holds no text and logs nothing.
public final class AppleTextGenerator: TextGenerating {
    public let info: LanguageModelInfo
    private let model: SystemLanguageModel

    init(model: SystemLanguageModel) {
        self.model = model
        info = LanguageModelInfo(kind: .apple, modelID: AppleErrors.modelID(model.variant),
                                 contextSize: model.contextSize,
                                 supportsGuidedGeneration: model.capabilities.contains(.guidedGeneration))
    }

    public func countTokens(instructions: String) async throws -> Int {
        do { return try await model.tokenCount(for: Instructions(instructions)) } catch { throw AppleErrors.map(error) }
    }

    public func countTokens(prompt: String) async throws -> Int {
        do { return try await model.tokenCount(for: Prompt(prompt)) } catch { throw AppleErrors.map(error) }
    }

    public func generate(_ request: GenerationRequest,
                         guard repetitionGuard: RepetitionGuard) async throws -> GenerationResult {
        do {
            try Task.checkCancellation()
            let session = LanguageModelSession(model: model, tools: [], instructions: Instructions(request.instructions))
            let stream = session.streamResponse(to: Prompt(request.prompt), options: Self.options(for: request),
                                                contextOptions: ContextOptions())
            return try await repetitionGuard.watch(stream.map { $0.content })
        } catch {
            throw AppleErrors.map(error)
        }
    }

    /// The draft by guided generation, streamed so a loop is caught early (the standard guard on each section written
    /// so far, never on the sections read as one text, throws `.repetition`); the last snapshot's content is read as
    /// the whole draft, and content that does not read as one throws `.decoding`.
    public func generateDraft(_ request: GenerationRequest) async throws -> SummaryDraftValue {
        guard info.supportsGuidedGeneration else { throw LanguageError.unsupportedCapability }
        do {
            try Task.checkCancellation()
            let session = LanguageModelSession(model: model, tools: [], instructions: Instructions(request.instructions))
            let stream = session.streamResponse(to: Prompt(request.prompt), generating: SummaryDraft.self,
                                                options: Self.options(for: request),
                                                contextOptions: ContextOptions(includeSchemaInPrompt: true))
            var last: GeneratedContent?
            for try await snapshot in stream {
                last = snapshot.rawContent
                if snapshot.content.loops() { throw LanguageError.repetition }
            }
            guard let last, let draft = try? SummaryDraft(last) else { throw LanguageError.decoding }
            return draft.value
        } catch {
            throw AppleErrors.map(error)
        }
    }

    /// The request's sampling, temperature and response limit as Foundation Models options.
    static func options(for request: GenerationRequest) -> GenerationOptions {
        let mode: GenerationOptions.SamplingMode = switch request.sampling {
        case .greedy: .greedy
        case .random(let threshold, let seed): .random(probabilityThreshold: threshold, seed: seed)
        }
        return GenerationOptions(samplingMode: mode, temperature: request.temperature,
                                 maximumResponseTokens: request.maxResponseTokens)
    }
}
