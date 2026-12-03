import Foundation

/// Why a language-model call failed (`summaries-engine.md`). No case carries text: model output, prompts and
/// transcript text never reach an error, so an error can be logged as it is. A repetition's partial text comes back
/// through the call's result (`GenerationResult`), never through this error.
///
/// Every generator, chat session and provider throws only `LanguageError`; `init(_:)` maps anything else.
public enum LanguageError: Error, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The provider cannot run now (`LanguageUnavailableReason`).
    case unavailable(LanguageUnavailableReason)
    /// The prompt, instructions and response do not fit the context (token counts only).
    case contextExceeded(limit: Int, used: Int)
    /// The model's safety guardrails stopped the call.
    case guardrail
    /// The model refused to answer.
    case refusal
    /// A guided (structured) call looped; plain-text calls return their text cut at the first repeat instead.
    case repetition
    /// Too many requests; try again after `until` when the model says when.
    case rateLimited(until: Date?)
    case timeout
    /// The model does not support the language of the input.
    case unsupportedLanguage
    /// The model cannot do what was asked (guided generation, a generation guide): fall back to plain text.
    case unsupportedCapability
    /// Another request is running on the same session.
    case busy
    /// The model's output could not be decoded into the asked-for structure.
    case decoding
    case cancelled
    /// Anything else, by its numeric code only.
    case other(code: Int)

    /// A short, fixed name safe for any log: letters, digits and the numbers a case carries, never text.
    public var logName: String {
        switch self {
        case .unavailable(let reason): "unavailable.\(reason.rawValue)"
        case .contextExceeded(let limit, let used): "contextExceeded(\(limit)/\(used))"
        case .guardrail: "guardrail"
        case .refusal: "refusal"
        case .repetition: "repetition"
        case .rateLimited: "rateLimited"
        case .timeout: "timeout"
        case .unsupportedLanguage: "unsupportedLanguage"
        case .unsupportedCapability: "unsupportedCapability"
        case .busy: "busy"
        case .decoding: "decoding"
        case .cancelled: "cancelled"
        case .other(let code): "other(\(code))"
        }
    }

    /// The same as `logName`, so `"\(error)"` in a log line can never carry text.
    public var description: String { logName }
    public var debugDescription: String { logName }

    /// Maps any error to a `LanguageError`: a `LanguageError` as it is, cancellation to `.cancelled`, anything else
    /// to `.other` with its numeric code only (its message is dropped).
    public init(_ error: any Error) {
        if let error = error as? LanguageError {
            self = error
        } else if error is CancellationError {
            self = .cancelled
        } else {
            self = .other(code: (error as NSError).code)
        }
    }
}
