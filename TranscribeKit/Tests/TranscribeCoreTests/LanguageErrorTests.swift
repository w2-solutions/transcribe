import Foundation
import Testing
@testable import TranscribeCore

/// `LanguageError` carries no text, so a log line can never carry model output (`summaries-engine.md`).
@Suite struct LanguageErrorTests {
    /// One value of every case. The switch has no default, so a new case breaks this until it is listed here.
    static func everyCase() -> [LanguageError] {
        let samples: [LanguageError] = LanguageUnavailableReason.allCases.map { .unavailable($0) } + [
            .contextExceeded(limit: 4096, used: 5120), .guardrail, .refusal, .repetition,
            .rateLimited(until: Date(timeIntervalSince1970: 1_800_000_000)), .rateLimited(until: nil), .timeout,
            .unsupportedLanguage, .unsupportedCapability, .busy, .decoding, .cancelled, .other(code: -1),
            .other(code: 4_202),
        ]
        for error in samples {
            switch error {
            case .unavailable, .contextExceeded, .guardrail, .refusal, .repetition, .rateLimited, .timeout,
                 .unsupportedLanguage, .unsupportedCapability, .busy, .decoding, .cancelled, .other: break
            }
        }
        return samples
    }

    @Test func logNamesCarryNoText() throws {
        let allowed = try Regex("^[a-zA-Z]+(\\.[a-zA-Z]+)?(\\(-?[0-9]+(/[0-9]+)?\\))?$")
        for error in Self.everyCase() {
            let name = error.logName
            #expect(name.wholeMatch(of: allowed) != nil, "\(name)")
            // Interpolation, description and reflection all give the log name and nothing more.
            #expect("\(error)" == name)
            #expect(String(describing: error) == name)
            #expect(String(reflecting: error) == name)
        }
        #expect(LanguageError.unavailable(.modelNotReady).logName == "unavailable.modelNotReady")
        #expect(LanguageError.contextExceeded(limit: 4096, used: 5120).logName == "contextExceeded(4096/5120)")
        #expect(LanguageError.other(code: -1).logName == "other(-1)")
        #expect(LanguageError.rateLimited(until: .distantFuture).logName == "rateLimited")
    }

    @Test func otherErrorsKeepOnlyTheirCode() {
        let message = "Karan said the supplier quote comes on Friday"
        let foreign = NSError(domain: "FoundationModels.Example", code: 7,
                              userInfo: [NSLocalizedDescriptionKey: message, "prompt": message])
        let mapped = LanguageError(foreign)
        #expect(mapped == .other(code: 7))
        #expect(!mapped.logName.contains("Karan"))
        #expect(!"\(mapped)".contains("supplier"))
        #expect(LanguageError(CancellationError()) == .cancelled)
        #expect(LanguageError(LanguageError.refusal) == .refusal)
    }
}
