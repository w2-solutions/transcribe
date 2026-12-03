import Foundation
import FoundationModels
import Testing
import TranscribeCore
@testable import TranscribeAppleModel

/// Every Foundation Models error of the 27 SDKs, made through its public initialiser, maps to the `LanguageError` the
/// design names (`summaries-engine.md` "Mapping"), and none of their text (debug descriptions, a refusal's
/// explanation, a parsing error's raw content) reaches the mapped error's log name.
@Suite("Apple errors")
struct AppleErrorsTests {
    /// Text that must never reach a log.
    static let secret = "Karan said the supplier quote comes on Friday"

    static func expectNoText(_ error: LanguageError, _ note: Comment? = nil) {
        #expect(!error.logName.contains("Karan") && !error.logName.contains("supplier"), note)
        #expect("\(error)" == error.logName, note)
    }

    @Test func everyLanguageModelErrorCase() {
        let s = Self.secret
        let cases: [(LanguageModelError, LanguageError)] = [
            (.contextSizeExceeded(.init(contextSize: 4_096, tokenCount: 5_000, debugDescription: s)),
             .contextExceeded(limit: 4_096, used: 5_000)),
            (.rateLimited(.init(resetDate: Date(timeIntervalSince1970: 1_800_000_000), debugDescription: s)),
             .rateLimited(until: Date(timeIntervalSince1970: 1_800_000_000))),
            (.rateLimited(.init(resetDate: nil, debugDescription: s)), .rateLimited(until: nil)),
            (.guardrailViolation(.init(debugDescription: s)), .guardrail),
            (.refusal(.init(explanation: s, debugDescription: s)), .refusal),
            (.unsupportedCapability(.init(capability: .guidedGeneration, debugDescription: s)), .unsupportedCapability),
            (.unsupportedTranscriptContent(.init(unsupportedContent: [], debugDescription: s)),
             .other(code: AppleErrors.Code.unsupportedTranscriptContent)),
            (.unsupportedGenerationGuide(.init(schemaName: "SummaryDraft", debugDescription: s)), .unsupportedCapability),
            (.unsupportedLanguageOrLocale(.init(languageCode: Locale.LanguageCode("tlh"), debugDescription: s)),
             .unsupportedLanguage),
            (.timeout(.init(debugDescription: s)), .timeout),
        ]
        for (error, expected) in cases {
            let mapped = AppleErrors.map(error)
            #expect(mapped == expected, "\(expected.logName)")
            Self.expectNoText(mapped, "\(expected.logName)")
        }
    }

    @Test func sessionModelAndParsingErrors() {
        #expect(AppleErrors.map(LanguageModelSession.Error.concurrentRequests) == .busy)
        #expect(AppleErrors.map(LanguageModelSession.Error.transcriptMutationWhileResponding) == .busy)
        let assets = SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: Self.secret))
        #expect(AppleErrors.map(assets) == .unavailable(.modelNotReady))
        let parsing = GeneratedContent.ParsingError(rawContent: Self.secret, debugDescription: Self.secret)
        #expect(AppleErrors.map(parsing) == .decoding)
        for error in [AppleErrors.map(assets), AppleErrors.map(parsing)] { Self.expectNoText(error) }
    }

    @Test func ourOwnCancellationAndOtherErrors() {
        #expect(AppleErrors.map(LanguageError.refusal) == .refusal, "a LanguageError passes through")
        #expect(AppleErrors.map(CancellationError()) == .cancelled)
        let other = NSError(domain: "Test", code: 42, userInfo: [NSLocalizedDescriptionKey: Self.secret])
        let mapped = AppleErrors.map(other)
        #expect(mapped == .other(code: 42))
        Self.expectNoText(mapped)
    }

    @Test func availabilityAndReasons() {
        #expect(AppleErrors.availability(.available) == .available)
        #expect(AppleErrors.availability(.unavailable(.deviceNotEligible)) == .unavailable(.deviceNotEligible))
        #expect(AppleErrors.availability(.unavailable(.appleIntelligenceNotEnabled)) == .unavailable(.appleIntelligenceOff))
        #expect(AppleErrors.availability(.unavailable(.modelNotReady)) == .unavailable(.modelNotReady))
    }

    @Test func modelIDsNameTheVariant() {
        #expect(AppleErrors.modelID(.core3) == "apple.core3")
        #expect(AppleErrors.modelID(.coreAdvanced3) == "apple.coreAdvanced3")
    }

    @Test func requestOptionsCarrySamplingTemperatureAndLimit() {
        let random = GenerationRequest(purpose: .notes, instructions: "", prompt: "", maxResponseTokens: 512,
                                       temperature: 0.4, sampling: .random(probabilityThreshold: 0.9, seed: 7))
        #expect(AppleTextGenerator.options(for: random)
                == GenerationOptions(samplingMode: .random(probabilityThreshold: 0.9, seed: 7), temperature: 0.4,
                                     maximumResponseTokens: 512))
        let greedy = GenerationRequest(purpose: .title, instructions: "", prompt: "")
        #expect(AppleTextGenerator.options(for: greedy) == GenerationOptions(samplingMode: .greedy))
    }
}
