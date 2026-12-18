import Foundation
import Testing
@testable import TranscribeCore

@Suite("Section finder (V13)")
struct SectionFinderTests {
    /// 40 turns, one every 30 s.
    let lines = (0..<40).map { SectionFinder.Line(start: Double($0) * 30, speaker: "Speaker 1", text: "turn \($0)") }

    @Test func thePromptNumbersEveryTurnWithItsTime() {
        let p = SectionFinder.prompt(lines: Array(lines.prefix(3)), tagNames: ["Budget"], descriptions: ["Budget": "Money."])
        #expect(p.contains("Tags:\n- Budget\n  About: Money."))
        #expect(p.contains("[0] 0:00 Speaker 1: turn 0\n[1] 0:30 Speaker 1: turn 1"))
    }

    @Test func aGoodAnswerIsRead() {
        let answer = "[0] | Introductions | \n- 10 | Budget review for next quarter planning | Budget, Nope\n20 | Hiring | People"
        let found = SectionFinder.parse(answer, lines: lines, tagNames: ["Budget", "People"])
        #expect(found.map(\.start) == [0, 300, 600])
        #expect(found[1].title == "Budget review for next quarter planning".split(separator: " ").prefix(6).joined(separator: " "))
        #expect(found[1].tagNames == ["Budget"])
        #expect(found[2].tagNames == ["People"])
    }

    @Test func badLinesAreDropped() {
        // Out of order, too close (2 turns = 60 s), past the end, no title.
        let answer = "0 | Start\n12 | Later\n5 | Back\n13 | Too close\n99 | Past\n30 |  "
        let found = SectionFinder.parse(answer, lines: lines, tagNames: [])
        #expect(found.map(\.start) == [0, 360])
        #expect(SectionFinder.parse("NONE", lines: lines, tagNames: []).isEmpty)
        #expect(SectionFinder.parse("0 | Only one", lines: lines, tagNames: []).isEmpty, "one section is none")
    }
}
