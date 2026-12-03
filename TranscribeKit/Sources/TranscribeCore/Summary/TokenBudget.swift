import Foundation

/// The token budget of one summary job (`summaries-engine.md` "Budget"), from the model's context, never a
/// hard-coded size:
///
/// - C = `contextSize` (`LanguageModelInfo.contextSize`);
/// - I = `instructionTokens`, counted once per job;
/// - O (the response to one notes call) = clamp(C / 8, 300, 900);
/// - S (margin) = C / 10;
/// - B (what one chunk's prompt may take) = C − I − O − S, never below zero.
///
/// About 2,900 at 4K and 6,100 at 8K with this build's instructions.
public struct TokenBudget: Sendable, Equatable {
    public static let minimumResponse = 300
    public static let maximumResponse = 900
    /// Below this a chunk holds too little to summarise: the job cannot run with this model.
    public static let minimumChunk = 256
    /// What `contextExceeded` shrinks B to, once per chunk.
    public static let shrinkFactor = 0.75

    public let contextSize: Int
    public let instructionTokens: Int

    public init(contextSize: Int, instructionTokens: Int) {
        self.contextSize = max(0, contextSize); self.instructionTokens = max(0, instructionTokens)
    }

    /// O: the most tokens one notes call may answer with.
    public var responseTokens: Int { min(max(contextSize / 8, Self.minimumResponse), Self.maximumResponse) }

    /// S: kept free for counting error and the session's own overhead.
    public var margin: Int { contextSize / 10 }

    /// B: the most tokens one chunk's whole prompt may take.
    public var chunkBudget: Int { max(0, contextSize - instructionTokens - responseTokens - margin) }

    /// Whether a chunk can hold enough to summarise.
    public var isUsable: Bool { chunkBudget >= Self.minimumChunk }

    /// B after a `contextExceeded`: B × 0.75, rounded down.
    public static func shrunk(_ budget: Int) -> Int { Int(Double(budget) * shrinkFactor) }
}
