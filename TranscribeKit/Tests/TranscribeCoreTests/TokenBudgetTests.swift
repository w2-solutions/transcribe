import Testing
@testable import TranscribeCore

/// B = C − I − O − S, O = clamp(C/8, 300, 900), S = C/10 (`summaries-engine.md` "Budget").
@Suite struct TokenBudgetTests {
    @Test func at4K() {
        let b = TokenBudget(contextSize: 4096, instructionTokens: 275)
        #expect(b.responseTokens == 512)
        #expect(b.margin == 409)
        #expect(b.chunkBudget == 2_900)
        #expect(b.isUsable)
    }

    @Test func at8K() {
        let b = TokenBudget(contextSize: 8192, instructionTokens: 373)
        #expect(b.responseTokens == 900)   // 1,024 clamped
        #expect(b.margin == 819)
        #expect(b.chunkBudget == 6_100)
        #expect(b.isUsable)
    }

    @Test func responseIsClamped() {
        #expect(TokenBudget(contextSize: 2048, instructionTokens: 0).responseTokens == 300)   // 256 raised
        #expect(TokenBudget(contextSize: 7200, instructionTokens: 0).responseTokens == 900)
        #expect(TokenBudget(contextSize: 6000, instructionTokens: 0).responseTokens == 750)
        #expect(TokenBudget(contextSize: 32_768, instructionTokens: 0).responseTokens == 900)
    }

    @Test func instructionsTooLongLeaveNoUsableChunk() {
        let b = TokenBudget(contextSize: 4096, instructionTokens: 4000)
        #expect(b.chunkBudget == 0)
        #expect(!b.isUsable)
        #expect(!TokenBudget(contextSize: 4096, instructionTokens: 2_920).isUsable)   // B = 255
        #expect(TokenBudget(contextSize: 4096, instructionTokens: 2_919).isUsable)    // B = 256
    }

    @Test func contextExceededShrinksByAQuarter() {
        #expect(TokenBudget.shrunk(2_900) == 2_175)
        #expect(TokenBudget.shrunk(6_100) == 4_575)
        #expect(TokenBudget.shrunk(3) == 2)
    }
}
