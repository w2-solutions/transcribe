import Foundation

// The language-model protocols (`summaries-engine.md` "Protocols in TranscribeCore"). Foundation only: Apple's model
// lives in `TranscribeAppleModel`, a model server on this Mac in `TranscribeLocalModel`, the stub of a hosted model in
// TranscribeKit and the scripted fakes in TranscribeFakes, so chunking,
// prompts, retries and parsing are tested in `swift test`, as `SpeechEngine` is.

/// Which kind of model makes a summary or answers a chat. The raw value is stored in `RecordingSummary.by.provider`
/// and in a model row's report (`DeviceReport.Row.p`).
public enum LanguageProviderKind: String, Sendable, Codable, CaseIterable {
    /// Apple's on-device model (Foundation Models).
    case apple
    /// A model server the user runs on this Mac (`TranscribeLocalModel`; `model-providers.md`).
    case localServer
    /// A hosted model with the user's API key: Claude (`TranscribeClaudeAPI`, `claude-summaries.md`).
    case remoteAPI
    /// The scripted fake (tests, fake-engine and UI-test runs).
    case fake
}

/// Why a provider cannot run here now.
public enum LanguageUnavailableReason: String, Sendable, Codable, CaseIterable {
    /// The device cannot run the model (Apple: `deviceNotEligible`, an iPhone 15).
    case deviceNotEligible
    /// Apple Intelligence is turned off.
    case appleIntelligenceOff
    /// The model is still downloading or getting ready.
    case modelNotReady
    /// A provider that needs setting up (no address or model name yet; the hosted-model stub).
    case notSetUp
    /// Nothing answers at the model server's address on this Mac (it is not running).
    case serverNotRunning
    /// The model server is running but does not have this model (not downloaded, or another name).
    case modelNotDownloaded
    /// LM Studio has the model but has not loaded it (`model-providers.md` D21).
    case notLoaded
    /// The server passes this model on to another machine (Ollama's cloud models): it is never used.
    case notOnThisMac
    /// The model server's address is not this Mac's loopback address: nothing is ever sent there.
    case addressRefused
    /// The model does not support the input's language.
    case unsupportedLanguage
    /// Anthropic refused the Claude API key (`claude-summaries.md`).
    case keyRejected
    /// The Claude API key's organization has no credit left; requests start again when the credit comes back.
    case outOfCredit
}

public enum LanguageAvailability: Sendable, Equatable {
    case available
    case unavailable(LanguageUnavailableReason)

    public var isAvailable: Bool { self == .available }

    public var unavailableReason: LanguageUnavailableReason? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

/// The model a generator or chat session runs. `modelID` goes into `RecordingSummary.by.model` ("apple.core3").
public struct LanguageModelInfo: Sendable, Equatable {
    public var kind: LanguageProviderKind
    public var modelID: String
    /// The model's context window in tokens (never hard-coded by callers: the budget reads it from here).
    public var contextSize: Int
    /// Whether `generateDraft` can run (guided generation); without it the summariser uses the labelled plain text.
    public var supportsGuidedGeneration: Bool
    /// Whether a chat session offers the model its toolbox. Without it the chat's instructions name no tools, and a
    /// long transcript is answered from the passages sent with each question.
    public var supportsTools: Bool

    public init(kind: LanguageProviderKind, modelID: String, contextSize: Int, supportsGuidedGeneration: Bool,
                supportsTools: Bool = true) {
        self.kind = kind; self.modelID = modelID; self.contextSize = contextSize
        self.supportsGuidedGeneration = supportsGuidedGeneration
        self.supportsTools = supportsTools
    }
}

/// A source of language models: Apple's on-device model, a stub, or the fake.
public protocol LanguageProviding: AnyObject, Sendable {
    var kind: LanguageProviderKind { get }
    /// Whether the provider can run now.
    func availability() -> LanguageAvailability
    /// Whether the model supports a language (ISO 639-1).
    func supports(languageCode: String) -> Bool
    /// Called (on any thread) whenever `availability()` may have changed. One handler; a new one replaces the old.
    func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void)
    /// A generator for one summary job. Throws `LanguageError.unavailable` when the provider cannot run.
    func generator() throws -> any TextGenerating
    /// A chat session over one transcript. `toolbox` is nil when the whole transcript is in the instructions;
    /// `history` holds earlier questions and answers carried into a rebuilt session. Throws
    /// `LanguageError.unavailable` when the provider cannot run.
    func chatSession(instructions: String, toolbox: (any ChatToolbox)?,
                     history: [ChatExchange]) throws -> any ChatSessioning
}

public extension LanguageProviding {
    /// A chat session with no carried history.
    func chatSession(instructions: String, toolbox: (any ChatToolbox)?) throws -> any ChatSessioning {
        try chatSession(instructions: instructions, toolbox: toolbox, history: [])
    }
}

/// Makes text for the summariser. Every call runs in a fresh session (nothing carries over between calls) and
/// throws only `LanguageError`.
public protocol TextGenerating: Sendable {
    var info: LanguageModelInfo { get }
    /// Tokens the instructions take.
    func countTokens(instructions: String) async throws -> Int
    /// Tokens a prompt takes.
    func countTokens(prompt: String) async throws -> Int
    /// Plain text, always streamed, with `repetitionGuard` run on every snapshot: when it trips, the stream is
    /// cancelled and the result holds the text up to the first repeat with `repetition` set (never an error).
    func generate(_ request: GenerationRequest, guard repetitionGuard: RepetitionGuard) async throws -> GenerationResult
    /// The structured draft (guided generation). Throws `.unsupportedCapability` when the model has none, and
    /// `.repetition`, `.decoding`, `.guardrail` or `.refusal` when the summariser should fall back to plain text.
    func generateDraft(_ request: GenerationRequest) async throws -> SummaryDraftValue
}

/// One live chat over a transcript. Nothing is saved: dropping the session ends it.
public protocol ChatSessioning: AnyObject, Sendable {
    var info: LanguageModelInfo { get }
    /// Loads the model ahead of the first question.
    func prewarm()
    /// Tokens a piece of text takes (a question, a passage).
    func countTokens(_ text: String) async throws -> Int
    /// Tokens the session holds now: instructions, tools, carried history and every exchange so far.
    func transcriptTokens() async throws -> Int
    /// The answer as snapshots, each the whole answer so far. The stream fails with a `LanguageError`; cancelling
    /// the consuming task (or dropping the stream) stops the answer.
    func respond(to question: String, maxResponseTokens: Int?) -> AsyncThrowingStream<String, any Error>
}

/// An earlier question and its answer, carried into a rebuilt chat session.
public struct ChatExchange: Sendable, Equatable {
    public var question: String
    public var answer: String
    public init(question: String, answer: String) { self.question = question; self.answer = answer }
}

/// The two tools a chat over a long transcript gets (`summaries-ui.md` "Whole transcript or retrieval"). Each answer
/// is cut to what remains of the turn's retrieval budget by the implementation.
public protocol ChatToolbox: Sendable {
    /// Passages that match a query, in time order.
    func searchTranscript(query: String) async -> String
    /// The transcript between two times written "m:ss" or "h:mm:ss".
    func readTranscript(from: String, to: String) async -> String
    /// `text` cut to what remains of the turn's budget, which it then takes from. The two tools above already fit
    /// their own answers; a provider passes any other result it gives the model through here (a call it could not
    /// carry out), so the budget bounds everything the tools add.
    func fit(_ text: String) async -> String
    /// Whether the turn's budget has room for another tool answer. A provider whose model calls tools in rounds
    /// stops offering them when it has none.
    var hasRoom: Bool { get }
    /// Takes `tokens` from the turn's budget for what a call adds besides its result (the call itself, and the
    /// message its result goes in), so the budget bounds those too. False, taking nothing, when that much is not
    /// left: the provider then carries out no more calls this turn.
    func reserve(_ tokens: Int) -> Bool
}

public extension ChatToolbox {
    func fit(_ text: String) async -> String { text }
    var hasRoom: Bool { true }
    func reserve(_ tokens: Int) -> Bool { true }
}
