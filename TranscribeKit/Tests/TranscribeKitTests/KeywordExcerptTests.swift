import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// A result row's keyword excerpt: about 90 characters around the first match, word-aligned, "…" where cut.
@Suite("Search: keyword excerpt")
@MainActor
struct KeywordExcerptTests {
    static let long = """
        Morning. Before we start, can we go through what's left on the list from last week? Sure. The supplier quotes \
        came back on Friday, so that item is done. Good. What about the site photos for the client report? They're \
        uploaded, but two of them need captions before we send it.
        """

    @Test func aShortTextIsWholeWithTheMatchMarked() throws {
        let e = try #require(KeywordExcerpt.make(in: "Thanks, Karan. Appreciate that.", keyword: "karan"))
        #expect(e.text == "Thanks, Karan. Appreciate that.")
        #expect(String(e.text[e.matchRange]) == "Karan")
        #expect(e.parts.before == "Thanks, " && e.parts.match == "Karan" && e.parts.after == ". Appreciate that.")
    }

    @Test func aLongTextIsCutAtWordsWithEllipses() throws {
        let e = try #require(KeywordExcerpt.make(in: Self.long, keyword: "FRIDAY"))
        #expect(e.text.hasPrefix("…") && e.text.hasSuffix("…"))
        #expect(String(e.text[e.matchRange]) == "Friday")   // the text's own case
        let inner = e.text.dropFirst().dropLast()
        #expect(Self.long.contains(inner))                   // cut from the text, nothing invented
        #expect(inner.count <= KeywordExcerpt.targetLength && inner.count >= 60)
        // Word-aligned: it starts and ends on whole words.
        let start = try #require(Self.long.range(of: inner)).lowerBound
        #expect(Self.long[Self.long.index(before: start)] == " ")
        let end = try #require(Self.long.range(of: inner)).upperBound
        #expect(Self.long[end] == " ")
        // About 30 characters lead in.
        let lead = e.text.distance(from: e.text.startIndex, to: e.matchRange.lowerBound)
        #expect((15...32).contains(lead))
        #expect(e.text == "…supplier quotes came back on Friday, so that item is done. Good. What about the site…")
    }

    @Test func aMatchAtTheStartHasNoLeadingEllipsis() throws {
        let e = try #require(KeywordExcerpt.make(in: Self.long, keyword: "morning"))
        #expect(e.text.hasPrefix("Morning. Before") && e.text.hasSuffix("…"))
        #expect(e.matchRange.lowerBound == e.text.startIndex)
    }

    @Test func aMatchAtTheEndHasNoTrailingEllipsis() throws {
        let e = try #require(KeywordExcerpt.make(in: Self.long, keyword: "send it."))
        #expect(e.text.hasSuffix("send it.") && e.text.hasPrefix("…"))
    }

    @Test func caseAndDiacriticsAreIgnored() throws {
        let e = try #require(KeywordExcerpt.make(in: "We met at the Café Sydney on Tuesday.", keyword: " cafe "))
        #expect(String(e.text[e.matchRange]) == "Café")
        #expect(KeywordExcerpt.make(in: "We met at the cafe.", keyword: "CAFÉ") != nil)
    }

    @Test func lineBreaksBetweenTurnsBecomeSpaces() throws {
        let e = try #require(KeywordExcerpt.make(in: "Thanks.\nOh yeah,  uh thanks.\n\nYou're welcome.", keyword: "uh"))
        #expect(e.text == "Thanks. Oh yeah, uh thanks. You're welcome.")
        #expect(String(e.text[e.matchRange]) == "uh")
    }

    @Test func noMatchOrNoKeywordIsNil() {
        #expect(KeywordExcerpt.make(in: Self.long, keyword: "zebra") == nil)
        #expect(KeywordExcerpt.make(in: Self.long, keyword: "  ") == nil)
        #expect(KeywordExcerpt.make(in: "", keyword: "a") == nil)
    }

    @Test func aKeywordLongerThanTheExcerptIsKeptWhole() throws {
        let keyword = String(Self.long.dropFirst(9).prefix(120))
        let e = try #require(KeywordExcerpt.make(in: Self.long, keyword: keyword))
        #expect(String(e.text[e.matchRange]) == keyword)
    }

    @Test func aWordLongerThanTheWindowDoesNotBreakTheCut() throws {
        let text = String(repeating: "x", count: 200) + " needle " + String(repeating: "y", count: 200)
        let e = try #require(KeywordExcerpt.make(in: text, keyword: "needle"))
        #expect(e.text == "…needle…")
        #expect(String(e.text[e.matchRange]) == "needle")
        #expect(!e.text.contains("x") && !e.text.contains("y"))
    }

    // MARK: Per recording

    func librarySeed() throws -> (ModelContainer, [Recording], AppPaths) {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("excerpt-\(UUID().uuidString)", isDirectory: true))
        try Seeds.apply(.library, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        return (container, try container.mainContext.fetch(FetchDescriptor<Recording>()), paths)
    }

    @Test func aRecordingDecodesItsTranscriptOnlyWhenThePreviewCannotServe() throws {
        let (container, all, paths) = try librarySeed()
        defer { withExtendedLifetime(container) { try? FileManager.default.removeItem(at: paths.root) } }
        let c = try #require(all.first { $0.id == Seeds.ID.recordingC })
        let cache = KeywordExcerptCache(capacity: 4)

        // In the preview: cut from it, nothing decoded.
        let morning = try #require(cache.excerpt(for: c, keyword: "morning"))
        #expect(morning.text.hasPrefix("Morning. Before we start"))
        #expect(cache.decodeCount == 0)

        // Past the preview: decoded once, then served from the cache.
        let safety = try #require(cache.excerpt(for: c, keyword: "safety checklist"))
        #expect(String(safety.text[safety.matchRange]) == "safety checklist")
        #expect(safety.text.hasPrefix("…"))
        _ = cache.excerpt(for: c, keyword: "checklist")
        #expect(cache.decodeCount == 1)

        // The text it reads is the transcript's plain text.
        #expect(cache.transcriptText(of: c) == c.transcript?.plainText)
    }

    @Test func aMatchOutsideTheTranscriptHasNoExcerpt() throws {
        let (container, all, paths) = try librarySeed()
        defer { withExtendedLifetime(container) { try? FileManager.default.removeItem(at: paths.root) } }
        let b = try #require(all.first { $0.id == Seeds.ID.recordingB })
        let c = try #require(all.first { $0.id == Seeds.ID.recordingC })
        let cache = KeywordExcerptCache()
        // A tag name: not in searchText, so nothing is decoded.
        #expect(cache.excerpt(for: b, keyword: "ideas") == nil)
        #expect(cache.decodeCount == 0)
        // A named speaker's name only (C's transcript never says "Liam"): no excerpt.
        #expect(LibraryQuery(searchText: "liam").matches(c))
        #expect(cache.excerpt(for: c, keyword: "liam") == nil)
        // An empty keyword.
        #expect(cache.excerpt(for: c, keyword: " ") == nil)
    }

    @Test func theCacheKeepsTheMostRecentRecordings() throws {
        let (container, all, paths) = try librarySeed()
        defer { withExtendedLifetime(container) { try? FileManager.default.removeItem(at: paths.root) } }
        let cache = KeywordExcerptCache(capacity: 2)
        for r in all { _ = cache.transcriptText(of: r) }
        #expect(cache.decodeCount == 3)
        _ = cache.transcriptText(of: all[2])   // still cached
        #expect(cache.decodeCount == 3)
        _ = cache.transcriptText(of: all[0])   // evicted
        #expect(cache.decodeCount == 4)
        cache.removeAll()
        _ = cache.transcriptText(of: all[2])
        #expect(cache.decodeCount == 5)
    }
    // MARK: Agreeing with Find in transcript

    /// A recording whose turns are `turns`, stored as the store writes it (preview and search text from the turns).
    func recording(_ turns: [String], in container: ModelContainer) throws -> Recording {
        var t = 0.0
        let docTurns = turns.enumerated().map { i, text -> Turn in
            let words = text.split(separator: " ").map { w -> TimedWord in
                defer { t += 0.5 }
                return TimedWord(text: String(w), range: TimeRange(start: t, end: t + 0.4))
            }
            return Turn(id: Turn.stableID(index: i), speakerKey: "S\(i % 2 + 1)",
                        range: TimeRange(start: words.first?.range.start ?? 0, end: words.last?.range.end ?? 0), words: words)
        }
        let doc = TranscriptDocument(words: docTurns.flatMap(\.words), turns: docTurns, asrModelID: "test")
        let r = Recording(id: UUID(), createdAt: Date(), audioFileName: "a.wav", source: .microphone)
        container.mainContext.insert(r)
        r.stage = .ready
        r.transcriptData = try doc.encoded()
        r.previewText = String(doc.turns.map(\.text).joined(separator: " ").prefix(200))
        r.searchText = doc.plainText.lowercased()
        return r
    }

    /// An excerpt shows exactly when Find in transcript has a match: fillers hidden or shown, phrases inside a turn or
    /// across two, in the preview or past it.
    @Test func anExcerptShowsExactlyWhenFindHasAMatch() throws {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let short = try recording(["So um the budget is done, uh, mostly.", "Next quarter we plan the launch.",
                                   "Um, right.", "We say thanks, um. Then the um budget."], in: container)
        let long = try recording([Self.long, "Um so the budget, erm, needs another look.", "Agreed. The budget is fine."],
                                 in: container)
        let keywords = ["um", "uh", "erm", "budget", "the budget", "mostly. next", "done, mostly", "done, uh,",
                        "mostly. Next quarter", "launch. um", "plan", "another look", "Agreed. The", "captions",
                        "send it. um", "zebra", "UM", "thanks.", "the budget.", "Then the budget", "So the budget"]
        for r in [short, long] {
            let state = TranscriptViewState(recording: r, document: r.transcript, profileNames: [:])
            for hide in [false, true] {
                let cache = KeywordExcerptCache()
                for k in keywords {
                    let hits = state.searchHits(k, removeFillers: hide)
                    let excerpt = cache.excerpt(for: r, keyword: k, hideFillers: hide)
                    #expect((excerpt != nil) == !hits.isEmpty, "\(k), fillers hidden: \(hide)")
                    #expect(cache.findWillMatch(r, keyword: k, hideFillers: hide) == !hits.isEmpty)
                    if let excerpt, let first = hits.first {
                        // The marked words are Find's first match.
                        let text = state.displayText(first.turnIndex, removeFillers: hide)
                        let lo = text.index(text.startIndex, offsetBy: first.range.lowerBound)
                        let hi = text.index(text.startIndex, offsetBy: first.range.upperBound)
                        #expect(SearchFold.fold(String(excerpt.text[excerpt.matchRange])) == SearchFold.fold(String(text[lo..<hi])))
                    }
                }
            }
        }
        // The cases the review found: a filler with fillers hidden, and words across a change of speaker.
        let cache = KeywordExcerptCache()
        #expect(cache.excerpt(for: short, keyword: "um", hideFillers: false) != nil)
        #expect(cache.excerpt(for: short, keyword: "um", hideFillers: true) == nil)
        #expect(cache.excerpt(for: short, keyword: "mostly. next") == nil)
        // With fillers hidden, words the filter joins up are found as Find finds them.
        #expect(cache.excerpt(for: short, keyword: "So the budget", hideFillers: true) != nil)
        #expect(cache.excerpt(for: short, keyword: "So the budget", hideFillers: false) == nil)
    }

    /// With fillers hidden the excerpt is the text the transcript shows (fillers left out), decoded once.
    @Test func withFillersHiddenTheExcerptLeavesThemOut() throws {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let r = try recording(["So um the budget is done, uh, mostly."], in: container)
        let cache = KeywordExcerptCache()
        let shown = try #require(cache.excerpt(for: r, keyword: "budget"))
        #expect(shown.text == "So um the budget is done, uh, mostly.")
        #expect(cache.decodeCount == 0)
        let hidden = try #require(cache.excerpt(for: r, keyword: "budget", hideFillers: true))
        #expect(hidden.text == FillerWordFilter.filter("So um the budget is done, uh, mostly."))
        #expect(!hidden.text.contains("um ") && !hidden.text.contains("uh"))
        _ = cache.excerpt(for: r, keyword: "done", hideFillers: true)
        #expect(cache.decodeCount == 1)
    }
}
