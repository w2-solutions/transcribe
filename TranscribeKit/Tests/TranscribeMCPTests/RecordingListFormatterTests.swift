import Foundation
import Testing
@testable import TranscribeMCP

@Suite("MCP: recording list text")
struct RecordingListFormatterTests {
    let tz = Fixture.sydney

    func summary(_ i: Int, snippet: MCPSnippet? = nil, tags: [String] = ["Clients", "Work"]) -> MCPRecordingSummary {
        MCPRecordingSummary(id: Fixture.id, title: "Team sync", createdAt: Fixture.created, duration: 768, tags: tags,
                            language: "en", device: "Mac",
                            speakers: [Fixture.liam, Fixture.karan,
                                       MCPSpeaker(key: "S3", ordinal: 3, name: "Speaker 3", status: .suggested, suggestedName: "Priya")],
                            snippet: snippet)
    }

    func args(_ a: JSONValue = [:]) throws -> ListArguments { try ListArguments(a, timeZone: tz) }

    @Test func isoDateUsesGivenTimeZone() throws {
        let page = MCPRecordingPage(items: [summary(0)], total: 1)
        let text = RecordingListFormatter.text(page, args: try args(), timeZone: tz)
        #expect(text == """
        1 recording (1 shown). Times are in the user's time zone.

        1. Team sync
           id: 7D1C0A2E-6F7B-4C55-9B1A-2E0F1D3C4B5A
           recorded: 2026-11-18T14:31:00+11:00 · length 12:48 · on Mac · tags: Clients, Work · language: en
           speakers: Liam [the user, named] · Karan [recognised automatically, not confirmed] · Speaker 3 [unnamed, Transcribe guesses Priya]
        """)
        let utc = RecordingListFormatter.text(page, args: try args(), timeZone: TimeZone(identifier: "UTC")!)
        #expect(utc.contains("recorded: 2026-11-18T03:31:00+00:00 ·"))
    }

    @Test func nextCursorOnlyWhenMore() throws {
        let three = (0..<3).map { summary($0) }
        let more = RecordingListFormatter.text(MCPRecordingPage(items: three, total: 7), args: try args(["limit": 3]), timeZone: tz)
        #expect(more.hasPrefix("7 recordings (1–3 shown)."))
        #expect(more.hasSuffix("\n\nnext_cursor: o3 (call list_recordings again with this cursor)"))
        let second = RecordingListFormatter.text(MCPRecordingPage(items: three, total: 7),
                                                 args: try args(["limit": 3, "cursor": "o3"]), timeZone: tz)
        #expect(second.hasPrefix("7 recordings (4–6 shown).") && second.contains("\n4. Team sync"))
        #expect(second.hasSuffix("next_cursor: o6 (call list_recordings again with this cursor)"))
        let last = RecordingListFormatter.text(MCPRecordingPage(items: [summary(0)], total: 7),
                                               args: try args(["limit": 3, "cursor": "o6"]), timeZone: tz)
        #expect(last.hasPrefix("7 recordings (7 shown).") && !last.contains("next_cursor"))
    }

    @Test func snippetShownOnlyWithQuery() throws {
        let snippet = MCPSnippet(start: 192.4, speaker: "Karan (auto)", text: "…we should move the budget review to Friday…")
        let page = MCPRecordingPage(items: [summary(0, snippet: snippet)], total: 1)
        let with = RecordingListFormatter.text(page, args: try args(["query": "budget"]), timeZone: tz)
        #expect(with.hasSuffix("\n   match: [3:12] Karan (auto): \"…we should move the budget review to Friday…\""))
        let without = RecordingListFormatter.text(page, args: try args(), timeZone: tz)
        #expect(!without.contains("match:"))
    }

    @Test func emptyResultText() throws {
        #expect(RecordingListFormatter.text(MCPRecordingPage(items: [], total: 0), args: try args(), timeZone: tz)
                == "No finished recordings match.")
    }

    @Test func missingFieldsOmitted() throws {
        let bare = MCPRecordingSummary(id: Fixture.id, title: "Wed 18 Nov · 2:31 pm", createdAt: Fixture.created, duration: 3_723)
        let text = RecordingListFormatter.text(MCPRecordingPage(items: [bare], total: 1), args: try args(), timeZone: tz)
        #expect(text.contains("\n   recorded: 2026-11-18T14:31:00+11:00 · length 1:02:03\n") || text.hasSuffix("length 1:02:03"))
        #expect(!text.contains("tags:") && !text.contains("folder:") && !text.contains("language:") && !text.contains(" on ") && !text.contains("speakers:"))
    }

    // MARK: Tags

    /// With a tag the first line names it, so Claude can tell the filter was applied: an app from before tags ignores
    /// the argument and answers with the plain line (and `folder:` fields), which Claude can see is unfiltered.
    @Test func aTaggedListSaysWhichTag() throws {
        let page = MCPRecordingPage(items: [summary(0)], total: 1)
        let text = RecordingListFormatter.text(page, args: try args(["tag": "  work "]), timeZone: tz)
        #expect(text.hasPrefix("1 recording with the tag \"work\" (1 shown). Times are in the user's time zone.\n"))
        #expect(text.contains("· tags: Clients, Work ·"))
        let plain = RecordingListFormatter.text(page, args: try args(), timeZone: tz)
        #expect(plain.hasPrefix("1 recording (1 shown)."))
    }

    /// A tag that exists but is on no finished recording is the ordinary empty answer.
    @Test func aKnownTagWithNoRecordingsIsTheEmptyText() throws {
        #expect(RecordingListFormatter.text(MCPRecordingPage(items: [], total: 0), args: try args(["tag": "Work"]), timeZone: tz)
                == "No finished recordings match.")
    }

    /// A tag that names no tag is answered in plain text, never as an error, with the tags there are.
    @Test func anUnknownTagListsTheTags() throws {
        let unknown = MCPRecordingPage(items: [], total: 0, knownTags: ["Clients", "Work"])
        #expect(RecordingListFormatter.text(unknown, args: try args(["tag": "Wrok"]), timeZone: tz)
                == "No tag is called \"Wrok\", so no recordings match. The tags are: Clients, Work.")
        let none = MCPRecordingPage(items: [], total: 0, knownTags: [])
        #expect(RecordingListFormatter.text(none, args: try args(["tag": "Work"]), timeZone: tz)
                == "No tag is called \"Work\", so no recordings match. There are no tags yet.")
        let lots = MCPRecordingPage(items: [], total: 0, knownTags: (1...60).map { "Tag \($0)" })
        let text = RecordingListFormatter.text(lots, args: try args(["tag": "x"]), timeZone: tz)
        #expect(text.hasSuffix("Tag 49, Tag 50 and 10 more."))
        // The name Claude sent comes back on one line and cut short.
        let odd = RecordingListFormatter.text(none, args: try args(["tag": .string("A\nB" + String(repeating: "c", count: 100))]),
                                              timeZone: tz)
        #expect(odd.hasPrefix("No tag is called \"A B" + String(repeating: "c", count: 37) + "…\", so"))
    }

    /// Past `listTagLimit` a list item shows how many more tags there are; names are cut to `tagNameLimit`.
    @Test func manyTagsAreCounted() throws {
        let tags = (1...25).map { "T\($0)" } + [String(repeating: "Long ", count: 20)]
        let text = RecordingListFormatter.text(MCPRecordingPage(items: [summary(0, tags: tags)], total: 1), args: try args(),
                                               timeZone: tz)
        #expect(text.contains("· tags: T1, T2, T3, ") && text.contains(", T20 (+6 more) · language: en"))
        #expect(RecordingListFormatter.tagsField(["Work", String(repeating: "y", count: 50)], limit: 10)
                == "tags: Work, " + String(repeating: "y", count: 40) + "…")
        #expect(RecordingListFormatter.tagsField([], limit: 10) == nil)
    }

    // MARK: Summaries

    /// The overview on one line under the speakers, cut to 240 characters with "…"; none without a ready summary or
    /// with an empty overview.
    @Test func aSummaryLineIsOneShortLine() throws {
        var r = summary(0)
        r.generated = MCPGeneratedSummary(overview: "Liam and Karan\nplanned  the budget review.", madeOn: "Mac")
        let text = RecordingListFormatter.text(MCPRecordingPage(items: [r], total: 1), args: try args(), timeZone: tz)
        #expect(text.hasSuffix("""
           speakers: Liam [the user, named] · Karan [recognised automatically, not confirmed] · Speaker 3 [unnamed, Transcribe guesses Priya]
           summary: Liam and Karan planned the budget review.
        """))
        // Before the match line when there is one.
        r.snippet = MCPSnippet(start: 3, speaker: "Liam", text: "budget")
        let matched = RecordingListFormatter.text(MCPRecordingPage(items: [r], total: 1), args: try args(["query": "budget"]),
                                                  timeZone: tz)
        #expect(matched.contains("\n   summary: Liam and Karan planned the budget review.\n   match: [0:03] Liam: \"budget\""))
        // An out-of-date summary says so on its line.
        var stale = r
        stale.snippet = nil
        stale.generated?.outOfDate = true
        #expect(RecordingListFormatter.text(MCPRecordingPage(items: [stale], total: 1), args: try args(), timeZone: tz)
                .hasSuffix("\n   summary (out of date): Liam and Karan planned the budget review."))
        // A long overview is cut to 240 characters.
        r.generated = MCPGeneratedSummary(overview: String(repeating: "word ", count: 200))
        let long = RecordingListFormatter.text(MCPRecordingPage(items: [r], total: 1), args: try args(), timeZone: tz)
        let line = try #require(long.split(separator: "\n").first { $0.hasPrefix("   summary: ") })
        let overview = line.dropFirst("   summary: ".count)
        #expect(overview.count == RecordingListFormatter.summaryLineLimit && overview.hasSuffix("…"))
        #expect(!overview.contains("\n"))
        // None without a summary, or with an empty overview.
        r.generated = MCPGeneratedSummary(overview: "  \n ")
        #expect(!RecordingListFormatter.text(MCPRecordingPage(items: [r], total: 1), args: try args(), timeZone: tz).contains("summary:"))
        #expect(!RecordingListFormatter.text(MCPRecordingPage(items: [summary(0)], total: 1), args: try args(), timeZone: tz)
                .contains("summary:"))
    }

    @Test func anAutoTitleIsMarked() throws {
        var auto = summary(0)
        auto.title = "Weekly sync"
        auto.titleIsAuto = true
        let typed = summary(1)
        let text = RecordingListFormatter.text(MCPRecordingPage(items: [auto, typed], total: 2), args: try args(), timeZone: tz)
        #expect(text.contains("\n1. Weekly sync (auto title)\n   id: "))
        #expect(text.contains("\n2. Team sync\n   id: "))
    }
}
