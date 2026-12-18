import Foundation
import Testing
@testable import TranscribeCore

@Suite("Tag descriptions: writer and policy (V13)")
struct TagDescriberTests {
    let now = Date(timeIntervalSince1970: 1_766_000_000)

    @Test func promptListsTheTagAndTheSummaries() {
        let p = TagDescriber.prompt(tagTitle: "Clients", summaries: ["Call with Acme about the launch.", "Invoice review."])
        #expect(p.hasPrefix("Tag: Clients\n\nSummaries:\n- Call with Acme"))
        #expect(p.contains("- Invoice review."))
        let many = TagDescriber.prompt(tagTitle: "x", summaries: Array(repeating: "s", count: 20))
        #expect(many.split(separator: "\n").filter { $0.hasPrefix("- ") }.count == TagDescriber.maxSummaries)
    }

    @Test func theAnswerIsCleanedToOneLine() {
        #expect(TagDescriber.clean("Description: \"Client calls and project planning.\"") == "Client calls and project planning.")
        #expect(TagDescriber.clean("Line one.\nLine two.") == "Line one. Line two.")
        #expect(TagDescriber.clean("NONE") == nil)
        #expect(TagDescriber.clean("   ") == nil)
        let long = TagDescriber.clean(String(repeating: "word ", count: 100))
        #expect((long?.count ?? 0) <= TagDescription.maxLength)
    }

    @Test func thePolicyWaitsForEnoughRecordingsAndNeverTouchesOneTypedByHand() {
        #expect(!TagDescriptionPolicy.writes(current: nil, summarised: 2, now: now, switchOn: true))
        #expect(TagDescriptionPolicy.writes(current: nil, summarised: 3, now: now, switchOn: true))
        #expect(!TagDescriptionPolicy.writes(current: nil, summarised: 9, now: now, switchOn: false))
        let byHand = TagDescription(text: "Mine", byHand: true, updatedAt: now.addingTimeInterval(-90 * 86_400))
        #expect(!TagDescriptionPolicy.writes(current: byHand, summarised: 50, now: now, switchOn: true))
        let ai = TagDescription(text: "AI", byHand: false, updatedAt: now.addingTimeInterval(-2 * 86_400), basedOn: 3)
        #expect(!TagDescriptionPolicy.writes(current: ai, summarised: 7, now: now, switchOn: true))
        #expect(TagDescriptionPolicy.writes(current: ai, summarised: 8, now: now, switchOn: true))
        let fresh = TagDescription(text: "AI", byHand: false, updatedAt: now.addingTimeInterval(-3_600), basedOn: 3)
        #expect(!TagDescriptionPolicy.writes(current: fresh, summarised: 20, now: now, switchOn: true))
    }

    @Test func descriptionsGoUnderTheirNamesInTheTagPrompt() {
        let p = TagSuggester.prompt(summary: "s", tagNames: ["Work", "Home"], descriptions: ["Work": "Client calls."])
        #expect(p.contains("- Work\n  About: Client calls.\n- Home\n"))
        #expect(TagSuggester.prompt(summary: "s", tagNames: ["Work"]) == "Tags:\n- Work\n\nSummary:\ns")
    }
}
