import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Whether a recording can be summarised (`summaries.md` "Eligibility"): no speech, under 25 words, else eligible.
@Suite("Summary eligibility")
@MainActor
struct SummaryEligibilityTests {
    static func input(words: Int, speaker: String = "Liam") -> SummaryInput {
        SummaryInput.make(turns: [(speaker: speaker, text: (1...max(words, 1)).map { "word\($0)" }.prefix(words)
            .joined(separator: " "))], language: nil)
    }

    @Test func noSpeechWinsOverEverything() {
        #expect(SummaryEligibility.check(noSpeech: true, input: Self.input(words: 200)) == .noSpeech)
        #expect(SummaryEligibility.check(noSpeech: true, input: SummaryInput(lines: [], language: nil)) == .noSpeech)
    }

    @Test func underTwentyFiveWordsIsTooShort() {
        #expect(SummaryEligibility.minimumWords == 25)
        #expect(SummaryEligibility.check(noSpeech: false, input: Self.input(words: 24)) == .tooShort)
        #expect(SummaryEligibility.check(noSpeech: false, input: Self.input(words: 25)) == .eligible)
        #expect(SummaryEligibility.check(noSpeech: false, input: SummaryInput(lines: [], language: nil)) == .tooShort)
        #expect(SummaryEligibility.eligible.isEligible && !SummaryEligibility.tooShort.isEligible)
    }

    @Test func fillersPunctuationAndNamesDoNotCount() {
        // 24 real words, plus fillers, a lone dash and a long speaker name: still too short.
        let text = "Um, " + (1...24).map { "w\($0)" }.joined(separator: " ") + " uh — erm."
        let input = SummaryInput.make(turns: [(speaker: "Speaker With A Very Long Name", text: text)], language: nil)
        #expect(input.wordCount == 24)
        #expect(SummaryEligibility.check(noSpeech: false, input: input) == .tooShort)
        // Words across turns add up.
        let split = SummaryInput.make(turns: [(speaker: "A", text: (1...12).map { "a\($0)" }.joined(separator: " ")),
                                             (speaker: "B", text: (1...13).map { "b\($0)" }.joined(separator: " "))],
                                      language: nil)
        #expect(split.wordCount == 25)
        #expect(SummaryEligibility.check(noSpeech: false, input: split) == .eligible)
    }

    @Test func aRecordingIsCheckedFromItsSyncedData() throws {
        let short = try SummaryInputTests.Fixture()
        #expect(SummaryInputs.eligibility(short.recording) == .tooShort)
        short.recording.noSpeech = true
        #expect(SummaryInputs.eligibility(short.recording) == .noSpeech)

        let long = try SummaryInputTests.Fixture(turns: [
            SummaryInputTests.t(0, "S1", "We looked at the launch plan and the dates for the beta, then the budget."),
            SummaryInputTests.t(1, "S2", "Right, so Friday works if the notes are written by Thursday and the build is green."),
        ])
        #expect(SummaryInputs.eligibility(long.recording) == .eligible)
    }
}
