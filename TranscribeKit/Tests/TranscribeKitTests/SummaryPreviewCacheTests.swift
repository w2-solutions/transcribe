import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The overviews Library rows show (O1, 2026-12-03 at Liam's request; `summaries-ui.md`): read through
/// `SummarySectionModel.overview`, decoded once per stored summary, an LRU like `KeywordExcerptCache`.
@Suite("SummaryPreviewCache: the rows' overviews")
@MainActor
struct SummaryPreviewCacheTests {
    static let by = RecordingSummary.Provenance(device: UUID(uuidString: "E0000000-0000-4000-8000-000000000001")!,
                                                channel: CaptureChannel.mac, provider: "apple",
                                                model: "apple.coreAdvanced3", inputs: "h1:0", promptVersion: 1,
                                                madeAt: Date(timeIntervalSince1970: 1_795_000_000), how: .auto)

    static func ready(_ overview: String, points: [String] = []) throws -> Data {
        try RecordingSummary.ready(title: "Weekly sync", overview: overview, keyPoints: points, method: .structured,
                                   by: by).encode()
    }

    /// The `summaries` seed: A ready, B none, C a typed title and a stale ready summary, D declined, E newer.
    func summariesSeed() throws -> (ModelContainer, [UUID: Recording], AppPaths) {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("overview-\(UUID().uuidString)", isDirectory: true))
        try Seeds.apply(.summaries, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        let all = try container.mainContext.fetch(FetchDescriptor<Recording>())
        return (container, Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) }), paths)
    }

    /// A ready summary gives its overview, stale or not, the same text the Summary section shows; none, declined,
    /// newer and unreadable give nil, so the row keeps the transcript's start.
    @Test func readyOverviewOnlyAsTheSectionReadsIt() throws {
        let (container, all, paths) = try summariesSeed()
        defer { withExtendedLifetime(container) { try? FileManager.default.removeItem(at: paths.root) } }
        let cache = SummaryPreviewCache()
        let a = try #require(all[Seeds.ID.recordingA])
        #expect(cache.overview(for: a) == "Liam and Karan checked whether the app remembers who is speaking.")
        #expect(cache.overview(for: a) == SummarySectionModel.overview(a.storedSummary))
        let c = try #require(all[Seeds.ID.recordingC])
        #expect(cache.overview(for: c) == "Liam went through last week's list.", "A stale summary still shows")
        for id in [Seeds.ID.recordingB, Seeds.ID.recordingD, Seeds.ID.recordingE] {
            #expect(cache.overview(for: try #require(all[id])) == nil)
        }
        #expect(cache.overview(id: UUID(), data: Data("{not json".utf8)) == nil, "Unreadable")
        #expect(cache.overview(id: UUID(), data: try Self.ready("   ")) == nil, "An empty overview")
        #expect(cache.overview(id: UUID(), data: try Self.ready("  Spaced out.  ")) == "Spaced out.")

        // In a row: A's line 2 is the overview, B's the transcript's start.
        let rowA = LibraryCardPreview.make(previewText: a.previewText, overview: cache.overview(for: a),
                                           stage: a.stage, noSpeech: a.noSpeech)
        #expect(rowA.isOverview && rowA.text == "Liam and Karan checked whether the app remembers who is speaking.")
        let b = try #require(all[Seeds.ID.recordingB])
        let rowB = LibraryCardPreview.make(previewText: b.previewText, overview: cache.overview(for: b),
                                           stage: b.stage, noSpeech: b.noSpeech)
        #expect(!rowB.isOverview && !b.previewText.isEmpty && rowB.text == b.previewText)
    }

    /// The same bytes decode once; a summary made again decodes once more, even at the same size with the same first
    /// bytes (the hash covers every byte); a summary removed is forgotten.
    @Test func decodesOncePerStoredSummary() throws {
        let cache = SummaryPreviewCache()
        let id = UUID()
        let first = try Self.ready("The supplier quote comes on Friday. Plan A.")
        #expect(cache.overview(id: id, data: first) == "The supplier quote comes on Friday. Plan A.")
        #expect(cache.overview(id: id, data: first) == "The supplier quote comes on Friday. Plan A.")
        #expect(cache.decodeCount == 1)

        let again = try Self.ready("The supplier quote comes on Friday. Plan B.")
        #expect(again.count == first.count && again.prefix(80) == first.prefix(80) && again != first)
        #expect(cache.overview(id: id, data: again) == "The supplier quote comes on Friday. Plan B.")
        #expect(cache.decodeCount == 2)
        _ = cache.overview(id: id, data: again)
        #expect(cache.decodeCount == 2)

        #expect(cache.overview(id: id, data: nil) == nil, "Removed: no overview")
        #expect(cache.overview(id: id, data: again) != nil)
        #expect(cache.decodeCount == 3, "Forgotten when removed")

        // A recording whose summary arrives later (a row drawn before it) reads it then.
        let (container, all, paths) = try summariesSeed()
        defer { withExtendedLifetime(container) { try? FileManager.default.removeItem(at: paths.root) } }
        let b = try #require(all[Seeds.ID.recordingB])
        #expect(cache.overview(for: b) == nil)
        b.storeSummaryData(first)
        #expect(cache.overview(for: b) == "The supplier quote comes on Friday. Plan A.")
    }

    /// The most recently asked-about recordings stay; the oldest goes first; `removeAll` empties it.
    @Test func keepsTheMostRecentRecordings() throws {
        let cache = SummaryPreviewCache(capacity: 2)
        let ids = [UUID(), UUID(), UUID()]
        let data = try ids.indices.map { try Self.ready("Overview \($0).") }
        for i in ids.indices { _ = cache.overview(id: ids[i], data: data[i]) }
        #expect(cache.decodeCount == 3)
        _ = cache.overview(id: ids[2], data: data[2])   // still cached
        _ = cache.overview(id: ids[1], data: data[1])   // still cached
        #expect(cache.decodeCount == 3)
        _ = cache.overview(id: ids[0], data: data[0])   // evicted
        #expect(cache.decodeCount == 4)
        _ = cache.overview(id: ids[1], data: data[1])   // the most recent before 0: still cached
        #expect(cache.decodeCount == 4)
        cache.removeAll()
        _ = cache.overview(id: ids[1], data: data[1])
        #expect(cache.decodeCount == 5)
    }
}
