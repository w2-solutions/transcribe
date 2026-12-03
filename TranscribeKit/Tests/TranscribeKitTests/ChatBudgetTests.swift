import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The token budget of a chat (`summaries-ui.md` "Budget, per turn").
@Suite struct ChatBudgetTests {
    @Test func thePlanAt4K() {
        let b = ChatBudget.plan(contextSize: 4_096)
        #expect(b.answer == 819 && b.retrieval == 1_024 && b.history == 682 && b.margin == 341)
    }

    @Test func thePlanAt8K() {
        let b = ChatBudget.plan(contextSize: 8_192)
        #expect(b.answer == 900 && b.retrieval == 2_048 && b.history == 1_365 && b.margin == 682)
        #expect(ChatBudget.plan(contextSize: 1_024).answer == 400)
    }

    @Test func fitsAddUpToTheContext() {
        let b = ChatBudget.plan(contextSize: 4_096)
        let room = 4_096 - b.answer - b.history - b.margin
        #expect(b.fitsWholeTranscript(instructionTokens: room))
        #expect(!b.fitsWholeTranscript(instructionTokens: room + 1))
        let turn = 4_096 - b.answer - b.margin - b.retrieval - 100
        #expect(b.fitsTurn(sessionTokens: turn, questionTokens: 100, retrieves: true))
        #expect(!b.fitsTurn(sessionTokens: turn + 1, questionTokens: 100, retrieves: true))
        #expect(b.fitsTurn(sessionTokens: turn + b.retrieval, questionTokens: 100, retrieves: false))
    }

    @Test func historyKeepsTheNewestThatFit() async {
        let b = ChatBudget.plan(contextSize: 4_096)   // H 682
        let exchanges = (0..<6).map { ChatExchange(question: "Q\($0)", answer: String(repeating: "a", count: 200)) }
        let kept = await b.trimmedHistory(exchanges) { ($0.count + 3) / 4 }
        // Each takes 1 + 50 tokens: 13 fit 682, so all 6; with 800-character answers (201 each) only 3.
        #expect(kept == exchanges)
        let long = (0..<6).map { ChatExchange(question: "Q\($0)", answer: String(repeating: "a", count: 800)) }
        let keptLong = await b.trimmedHistory(long) { ($0.count + 3) / 4 }
        #expect(keptLong == Array(long.suffix(3)))
    }

    /// The design's check on a small model: a long transcript (tools and injected passages), a long carried history
    /// and two tool calls every turn never go over 4,096 tokens, as a model that fails a turn over its context
    /// counts them.
    @Test @MainActor func aTurnWithTwoToolCallsAndLongHistoryFitsAt4K() async throws {
        // A long answer with no sentence repeated (the loop guard would cut it).
        let answer = (0..<12).map { "Point \($0): the deposit for the Harbourside Hall is due by the 14th of March." }
            .joined(separator: " ")
        let provider = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 4_096),
                                            chatReply: .answer(answer),
                                            chatToolCalls: [.search("budget schedule coffee"),
                                                            .read(from: "0:00", to: "40:00")],
                                            chatEnforcesContext: true)
        let chat = TranscriptChat(transcript: ChatFixtures.long, summary: nil, provider: provider, jobs: nil)
        for i in 0..<8 {
            chat.send("Question \(i): when is the deposit for the Harbourside Hall due, and what about the budget?")
            #expect(await wp3WaitFor(.seconds(600)) { !chat.isResponding })
            #expect(chat.messages.last?.status == .done, "turn \(i) failed")
        }
        let sessions = provider.chatSessions.filter { $0.toolbox != nil }
        #expect(sessions.count >= 2, "the long history never made the session rebuild")
        #expect(sessions.dropFirst().contains { !$0.history.isEmpty })
        #expect(provider.chatSessions.allSatisfy { $0.peakTokens <= 4_096 })
        #expect(sessions.flatMap(\.toolOutputs).contains { $0.hasSuffix(TranscriptToolbox.moreNote) })
        #expect(sessions.flatMap(\.maxResponseTokens).allSatisfy { $0 == 819 })
    }
}
