import Foundation
import Testing
@testable import TranscribeLocalModel

/// The token estimate errs high: a server cuts a prompt over its context without saying so.
@Suite("Local token estimate")
struct LocalTokenEstimateTests {
    @Test func countsASCIIAtOnePerThreeCharactersRoundedUp() {
        #expect(LocalTokenEstimate.tokens("") == 0)
        #expect(LocalTokenEstimate.tokens("a") == 1)
        #expect(LocalTokenEstimate.tokens("abc") == 1)
        #expect(LocalTokenEstimate.tokens("abcd") == 2)
        #expect(LocalTokenEstimate.tokens(String(repeating: "x", count: 300)) == 100)
        #expect(LocalTokenEstimate.tokens(String(repeating: "x", count: 301)) == 101)
    }

    @Test func countsOtherCharactersHigher() {
        #expect(LocalTokenEstimate.tokens("会议") == 3)
        #expect(LocalTokenEstimate.tokens("é") == 2)
        // Each non-ASCII character weighs more than an ASCII one.
        let ascii = LocalTokenEstimate.tokens(String(repeating: "e", count: 60))
        let accented = LocalTokenEstimate.tokens(String(repeating: "é", count: 60))
        let cjk = LocalTokenEstimate.tokens(String(repeating: "会", count: 60))
        #expect(accented > ascii && cjk > ascii)
        #expect(cjk == 90)
    }

    @Test func aMessageAddsTheTemplatesOverhead() {
        #expect(LocalTokenEstimate.message("") == LocalTokenEstimate.perMessage)
        #expect(LocalTokenEstimate.message("abcdef") == 2 + LocalTokenEstimate.perMessage)
        #expect(LocalTokenEstimate.perMessage > 0)
    }

    /// English is about 0.25 tokens a character on the tokenizers local models use: the estimate is never below it.
    @Test func neverBelowTheRoughRealRatioForEnglish() {
        let paragraph = "Priya, Tom and Ana planned the spring launch. They moved the launch from February to March "
            + "because the supplier quote is late. Tom will ask the supplier for the quote by Friday. Ana will update "
            + "the budget once the quote arrives, and they agreed to meet again next Tuesday at 10:30 in room 4B."
        let estimate = LocalTokenEstimate.tokens(paragraph)
        #expect(Double(estimate) >= Double(paragraph.count) * 0.25)
        #expect(Double(estimate) / Double(paragraph.count) > 0.33)
    }
}
