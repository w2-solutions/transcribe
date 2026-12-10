import Foundation
import TranscribeCore

/// Maps everything a local server call can fail with to `LanguageError` (`summaries-engine.md` "`LanguageError`
/// carries no text"): only a case and a number ever leave this module, never a server's message.
public enum LocalErrors {
    /// Codes of `.other(code:)` made here, apart from Apple's 27,000 range. An HTTP status the mapping does not
    /// know is `httpBase + status`.
    public enum Code {
        public static let httpBase = 28_000
        /// The stream ended without the server saying the answer was finished.
        public static let endedEarly = 28_901
        /// The response was not what an OpenAI-compatible server sends (a redirect, an oversized or non-HTTP answer).
        public static let invalidResponse = 28_902
        /// The client once connected to a non-loopback address and now refuses to send.
        public static let strayed = 28_903
        /// The request could not be encoded.
        public static let encoding = 28_904
        /// macOS refused the connection before it was made (App Transport Security).
        public static let blockedBySystem = 28_905
        /// A 400 to a request that offered tools (`ServerFailure.badRequest(hadTools: true)`). The chat session
        /// handles it (D24); it never leaves the module.
        public static let badRequestWithTools = 28_906
    }

    /// `hadTools`: the request that failed offered tools, so a bare 400 is `badRequestWithTools`.
    static func map(_ error: any Error, contextSize: Int, hadTools: Bool = false) -> LanguageError {
        if let error = error as? LanguageError { return error }
        if let error = error as? LoopbackHTTPClient.ServerError {
            return map(OpenAIWire.failure(status: error.status, body: error.body, hadTools: hadTools),
                       contextSize: contextSize)
        }
        switch LoopbackHTTPClient.failure(error) {
        case .notRunning: return .unavailable(.serverNotRunning)
        case .timedOut: return .timeout
        case .cancelled: return .cancelled
        case .invalidResponse: return .other(code: Code.invalidResponse)
        case .strayed: return .other(code: Code.strayed)
        case .blockedBySystem: return .other(code: Code.blockedBySystem)
        case .other(let code): return .other(code: code)
        }
    }

    static func map(_ failure: OpenAIWire.ServerFailure, contextSize: Int) -> LanguageError {
        switch failure {
        case .modelMissing: .unavailable(.modelNotDownloaded)
        case .modelNotLoaded: .unavailable(.notLoaded)
        // The server does not say how much was used in a form worth trusting.
        case .contextExceeded: .contextExceeded(limit: contextSize, used: 0)
        case .busy: .busy
        case .rateLimited: .rateLimited(until: nil)
        case .badRequest(let hadTools): .other(code: hadTools ? Code.badRequestWithTools : Code.httpBase + 400)
        case .other(let status): .other(code: Code.httpBase + status)
        }
    }
}
