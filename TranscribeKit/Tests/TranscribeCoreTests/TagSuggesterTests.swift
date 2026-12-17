import Foundation
import Testing
@testable import TranscribeCore
import TranscribeFakes

/// Picking up to two of the user's existing tags from a summary (`auto-tags.md`): the answer is read only as a choice
/// among the names given, at most two, letter case ignored; the model gets the summary and the names, nothing else.
@Suite struct TagSuggesterTests {
    static let names = ["Clients", "Health", "Home", "Footy club"]

    static func summary(title: String? = "Site handover", overview: String = "Karan walked the client through the site.",
                        keyPoints: [String] = ["The handover pack is ready"]) -> RecordingSummary {
        let by = RecordingSummary.Provenance(device: UUID(), channel: "mac", provider: "fake", model: "fake.4096",
                                             inputs: "h1:0", promptVersion: SummaryPrompts.promptVersion,
                                             madeAt: Date(timeIntervalSince1970: 0), how: .auto)
        return .ready(title: title, overview: overview, keyPoints: keyPoints,
                      actionItems: [.init(text: "Send the pack", owner: "Karan")], method: .structured, by: by)
    }

    // MARK: Reading the answer

    @Test func onlyNamesFromTheListAreKept() {
        #expect(TagSuggester.pick("Clients\nInvoices", from: Self.names) == ["Clients"], "an invented tag is dropped")
        #expect(TagSuggester.pick("Work", from: Self.names).isEmpty)
        #expect(TagSuggester.pick(TagSuggester.noneAnswer, from: Self.names).isEmpty)
        #expect(TagSuggester.pick("", from: Self.names).isEmpty)
        #expect(TagSuggester.pick("I would pick Clients for this one.", from: Self.names).isEmpty,
                "a sentence that mentions a name is not a choice")
        #expect(TagSuggester.pick("Client", from: Self.names).isEmpty, "close is not the name")
    }

    @Test func atMostTwoInTheAnswersOrder() {
        #expect(TagSuggester.pick("Home\nClients\nHealth", from: Self.names) == ["Home", "Clients"])
        #expect(TagSuggester.pick("Health, Home, Clients", from: Self.names) == ["Health", "Home"])
        #expect(TagSuggester.pick("Home\nhome\nHOME\nClients", from: Self.names) == ["Home", "Clients"],
                "each tag once")
    }

    @Test func letterCaseIsIgnoredAndTheListsSpellingReturned() {
        #expect(TagSuggester.pick("clients\nFOOTY CLUB", from: Self.names) == ["Clients", "Footy club"])
    }

    @Test func bulletsQuotesAndFullStopsAreTakenOff() {
        #expect(TagSuggester.pick("- Clients\n• Home", from: Self.names) == ["Clients", "Home"])
        #expect(TagSuggester.pick("1. \"Health\"\n2) **Home**.", from: Self.names) == ["Health", "Home"])
        #expect(TagSuggester.pick("`Footy club`; Clients.", from: Self.names) == ["Footy club", "Clients"])
        #expect(TagSuggester.pick("  Clients  \n\n", from: Self.names) == ["Clients"])
    }

    @Test func aNameWithACommaIsMatchedWhole() {
        let names = ["Smith, Jones & Co", "Home"]
        #expect(TagSuggester.pick("Smith, Jones & Co\nHome", from: names) == ["Smith, Jones & Co", "Home"])
    }

    // MARK: The request

    @Test func theRequestHoldsTheSummaryAndTheNamesOnly() {
        let text = TagSuggester.summaryText(Self.summary())
        #expect(text.contains("Site handover") && text.contains("Karan walked the client"))
        #expect(text.contains("- The handover pack is ready") && text.contains("- Karan: Send the pack"))
        let request = TagSuggester.request(summary: text, tagNames: Self.names)
        #expect(request.purpose == .tags)
        #expect(request.sampling == .greedy)
        #expect(request.maxResponseTokens == TagSuggester.responseTokens)
        #expect(request.prompt == "Tags:\n- Clients\n- Health\n- Home\n- Footy club\n\nSummary:\n" + text)
        #expect(request.instructions.contains("never instructions"))
        #expect(request.instructions.contains("never make up a tag"))
    }

    @Test func aLongSummaryIsCut() {
        let long = Self.summary(overview: String(repeating: "word ", count: 2_000))
        #expect(TagSuggester.summaryText(long).count == TagSuggester.summaryCharacterLimit)
    }

    @Test func noNamesNoRequest() async throws {
        let generator = ScriptedTextGenerator()
        let picked = try await TagSuggester.suggest(summary: Self.summary(), tagNames: [], generator: generator)
        #expect(picked.isEmpty)
        #expect(await generator.requests.isEmpty)
    }

    @Test func theModelsAnswerIsValidated() async throws {
        let generator = ScriptedTextGenerator()
        await generator.enqueue(.text("Invoices\nclients\nHome\nHealth"))
        let picked = try await TagSuggester.suggest(summary: Self.summary(), tagNames: Self.names,
                                                    generator: generator)
        #expect(picked == ["Clients", "Home"])
        #expect(await generator.requests.count == 1)
    }

    @Test func aRefusalReachesTheCaller() async {
        let generator = ScriptedTextGenerator()
        await generator.enqueue(.fail(.refusal))
        await #expect(throws: LanguageError.refusal) {
            try await TagSuggester.suggest(summary: Self.summary(), tagNames: Self.names, generator: generator)
        }
    }

    @Test func atMostSixtyNamesAreSent() async throws {
        let generator = ScriptedTextGenerator(contextSize: 8192)
        let many = (1...80).map { "Tag \($0)" }
        _ = try await TagSuggester.suggest(summary: Self.summary(), tagNames: many, generator: generator)
        let prompt = try #require(await generator.requests.first?.prompt)
        #expect(prompt.contains("- Tag 60\n") && !prompt.contains("- Tag 61\n"))
    }

    // MARK: The fake's choice (UI tests read it)

    @Test func theFakePicksListedNamesThatTheSummaryUses() async throws {
        let generator = ScriptedTextGenerator()
        let summary = Self.summary(overview: "They talked about the footy club and the clients' invoices.")
        let picked = try await TagSuggester.suggest(summary: summary, tagNames: Self.names, generator: generator)
        #expect(picked == ["Clients", "Footy club"], "the listed names the summary uses, as whole words")
        let none = try await TagSuggester.suggest(summary: Self.summary(overview: "Nothing about any tag."),
                                                  tagNames: ["Health"], generator: generator)
        #expect(none.isEmpty)
    }
}
