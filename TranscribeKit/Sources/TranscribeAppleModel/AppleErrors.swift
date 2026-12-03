import Foundation
import FoundationModels
import TranscribeCore

/// Maps Foundation Models' errors and availability to TranscribeCore's (`summaries-engine.md` "Mapping"), so nothing
/// outside this target sees a FoundationModels type. Every error becomes a `LanguageError`, which carries no text: a
/// `debugDescription`, a refusal's explanation or a parsing error's raw content never leaves here.
///
/// Checked against the macOS 27 and iOS 27 SDKs' `FoundationModels.swiftinterface` (2026-12-03). The deprecated
/// `LanguageModelSession.GenerationError` is never caught: on 27 the model throws `LanguageModelError`.
public enum AppleErrors {
    /// The codes of `LanguageError.other` this target makes (anything else keeps its own `NSError` code).
    public enum Code {
        /// `LanguageModelError.unsupportedTranscriptContent`.
        public static let unsupportedTranscriptContent = 27_001
        /// A `LanguageModelError` case this build does not know.
        public static let unknownLanguageModelError = 27_002
        /// A `LanguageModelSession.Error` case this build does not know.
        public static let unknownSessionError = 27_003
        /// A `SystemLanguageModel.Error` case this build does not know.
        public static let unknownModelError = 27_004
    }

    /// Any error from a Foundation Models call as a `LanguageError`.
    public static func map(_ error: any Error) -> LanguageError {
        switch error {
        case let error as LanguageError:
            return error
        case is CancellationError:
            return .cancelled
        case let error as LanguageModelError:
            return map(error)
        case let error as LanguageModelSession.Error:
            switch error {
            case .concurrentRequests, .transcriptMutationWhileResponding: return .busy
            @unknown default: return .other(code: Code.unknownSessionError)
            }
        case let error as SystemLanguageModel.Error:
            switch error {
            case .assetsUnavailable: return .unavailable(.modelNotReady)
            @unknown default: return .other(code: Code.unknownModelError)
            }
        case is GeneratedContent.ParsingError:
            return .decoding
        default:
            return LanguageError(error)
        }
    }

    static func map(_ error: LanguageModelError) -> LanguageError {
        switch error {
        case .contextSizeExceeded(let e): .contextExceeded(limit: e.contextSize, used: e.tokenCount)
        case .rateLimited(let e): .rateLimited(until: e.resetDate)
        case .guardrailViolation: .guardrail
        case .refusal: .refusal
        // Guided generation or a guide the model cannot do: the summariser falls back to plain text.
        case .unsupportedCapability, .unsupportedGenerationGuide: .unsupportedCapability
        case .unsupportedTranscriptContent: .other(code: Code.unsupportedTranscriptContent)
        case .unsupportedLanguageOrLocale: .unsupportedLanguage
        case .timeout: .timeout
        @unknown default: .other(code: Code.unknownLanguageModelError)
        }
    }

    /// The model's availability in TranscribeCore's terms.
    public static func availability(_ availability: SystemLanguageModel.Availability) -> LanguageAvailability {
        switch availability {
        case .available: .available
        case .unavailable(let reason): .unavailable(self.reason(reason))
        }
    }

    /// An unknown future reason reads as `modelNotReady`: not permanent, so it is looked at again when availability
    /// changes, and never shown as "this device can't".
    public static func reason(_ reason: SystemLanguageModel.Availability.UnavailableReason) -> LanguageUnavailableReason {
        switch reason {
        case .deviceNotEligible: .deviceNotEligible
        case .appleIntelligenceNotEnabled: .appleIntelligenceOff
        case .modelNotReady: .modelNotReady
        @unknown default: .modelNotReady
        }
    }

    /// The model id stored in `RecordingSummary.by.model`: "apple.core3", "apple.coreAdvanced3", or, for a variant
    /// this build does not know, "apple." and the letters and digits of its display name.
    public static func modelID(_ variant: SystemLanguageModel.Variant) -> String {
        if variant == .core3 { return "apple.core3" }
        if variant == .coreAdvanced3 { return "apple.coreAdvanced3" }
        let name = variant.displayName.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
        return "apple." + (name.isEmpty ? "unknown" : String(String.UnicodeScalarView(name)))
    }
}
