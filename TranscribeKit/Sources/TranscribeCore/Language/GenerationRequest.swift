import Foundation

/// What a call is for. Generators may use it to pick a sampling or a schema; the scripted fake routes its replies by
/// it; logs may name it (it is never text from the transcript).
public enum GenerationPurpose: String, Sendable, Equatable, CaseIterable {
    /// Notes on one chunk of the transcript (map).
    case notes
    /// Notes combined into fewer notes (reduce).
    case combine
    /// The structured draft from the notes (`generateDraft`).
    case draft
    /// The labelled plain-text fallback (`TITLE:`, `OVERVIEW:`, …), parsed by `SummaryTextParser`.
    case labelledText
    /// One more call for a missing title.
    case title
    /// Up to two of the user's existing tags for a recording, from its summary (`TagSuggester`, `auto-tags.md`).
    case tags
    case other
}

/// How the next token is chosen.
public enum GenerationSampling: Sendable, Equatable {
    case greedy
    /// Nucleus sampling with a fixed seed, so a retry with another seed gives other text.
    case random(probabilityThreshold: Double, seed: UInt64)
}

/// One call to a `TextGenerating`. Holds transcript text: never log it.
public struct GenerationRequest: Sendable, Equatable {
    public var purpose: GenerationPurpose
    public var instructions: String
    public var prompt: String
    /// The most tokens the response may take; nil leaves it to the model.
    public var maxResponseTokens: Int?
    /// nil leaves it to the model.
    public var temperature: Double?
    public var sampling: GenerationSampling

    public init(purpose: GenerationPurpose, instructions: String, prompt: String, maxResponseTokens: Int? = nil,
                temperature: Double? = nil, sampling: GenerationSampling = .greedy) {
        self.purpose = purpose; self.instructions = instructions; self.prompt = prompt
        self.maxResponseTokens = maxResponseTokens; self.temperature = temperature; self.sampling = sampling
    }
}

/// What a plain-text call made. Holds model output: never log it.
public struct GenerationResult: Sendable, Equatable {
    /// The whole response, or, when `repetition` is set, the text up to the first repeat.
    public var text: String
    /// Set when the `RepetitionGuard` cancelled the stream.
    public var repetition: RepetitionGuard.Kind?

    public init(text: String, repetition: RepetitionGuard.Kind? = nil) {
        self.text = text; self.repetition = repetition
    }

    public var stoppedForRepetition: Bool { repetition != nil }
}
