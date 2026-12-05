import Foundation
import TranscribeCore

/// The token budget of one chat (`summaries-ui.md` "Budget, per turn"), from the model's context, never a hard-coded
/// size; every amount checked against it is measured with the session's counter, never assumed:
///
/// - C = `contextSize`;
/// - A (the answer) = clamp(C / 5, 400, 900), the answer's `maxResponseTokens`;
/// - R (retrieval) = C / 4, one budget per turn shared by the injected passages and every tool output;
/// - H (carried history) = C / 6, what a rebuilt session may carry of earlier questions and answers;
/// - margin = C / 12.
///
/// At 4K: A 819, R 1,024, H 682, margin 341. At 8K: A 900, R 2,048, H 1,365, margin 682.
public struct ChatBudget: Sendable, Equatable {
    public static let minimumAnswer = 400
    public static let maximumAnswer = 900

    public let contextSize: Int

    public init(contextSize: Int) { self.contextSize = max(0, contextSize) }

    /// The budget for a model's context.
    public static func plan(contextSize: Int) -> ChatBudget { ChatBudget(contextSize: contextSize) }

    /// A: the most tokens an answer may take.
    public var answer: Int { min(max(contextSize / 5, Self.minimumAnswer), Self.maximumAnswer) }
    /// R: the turn's room for injected passages and tool outputs together.
    public var retrieval: Int { contextSize / 4 }
    /// H: the most a rebuilt session carries of earlier questions and answers.
    public var history: Int { contextSize / 6 }
    public var margin: Int { contextSize / 12 }

    /// Whether the whole transcript can go into the instructions: the session that holds it (its instructions,
    /// measured whole) leaves room for an answer, the carried history and the margin.
    public func fitsWholeTranscript(instructionTokens: Int) -> Bool {
        instructionTokens + answer + history + margin <= contextSize
    }

    /// Whether a question fits the session as it is: what the session holds, the question, the retrieval budget
    /// (when the transcript is not in the instructions), the answer and the margin.
    public func fitsTurn(sessionTokens: Int, questionTokens: Int, retrieves: Bool) -> Bool {
        sessionTokens + questionTokens + (retrieves ? retrieval : 0) + answer + margin <= contextSize
    }

    /// The newest exchanges whose measured tokens (question and answer) fit `history`, in their order. `count` is
    /// the session's counter; an exchange that cannot be measured ends the carry.
    public func trimmedHistory(_ exchanges: [ChatExchange],
                               count: @Sendable (String) async throws -> Int) async -> [ChatExchange] {
        var kept: [ChatExchange] = []
        var total = 0
        for exchange in exchanges.reversed() {
            guard let q = try? await count(exchange.question), let a = try? await count(exchange.answer),
                  total + q + a <= history else { break }
            total += q + a
            kept.append(exchange)
        }
        return kept.reversed()
    }
}
