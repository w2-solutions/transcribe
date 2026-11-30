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
}
