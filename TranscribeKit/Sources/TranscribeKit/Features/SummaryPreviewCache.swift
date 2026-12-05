import Foundation
import TranscribeCore

/// The overviews Library rows show on line 2 (O1, decided 2026-12-03 at Liam's request; `summaries-ui.md`), kept for the
/// most recent recordings asked about, so a row never decodes its summary's JSON on every render.
///
/// Follows `KeywordExcerptCache`: an LRU of `capacity` entries, keyed by recording id and checked against the stored
/// bytes' count and a hash of all of them (a summary made again, or one that arrived through sync, decodes once more;
/// `Data`'s own hash reads only its first bytes, so the hash here covers the whole value). The overview is read through
/// `SummarySectionModel.overview`, the one place the Summary section reads it too, so a row and the section never
/// disagree: a ready summary's trimmed overview, nil for none, declined, newer, unreadable or empty.
@MainActor
public final class SummaryPreviewCache {
    public static let shared = SummaryPreviewCache()

    public let capacity: Int
    private var entries: [UUID: Entry] = [:]
    private var order: [UUID] = []
    /// How many stored summaries were decoded (tests).
    public private(set) var decodeCount = 0

    private struct Entry {
        let size: Int
        let hash: Int
        let overview: String?
    }

    public init(capacity: Int = 128) { self.capacity = Swift.max(1, capacity) }

    /// The overview of `recording`'s ready summary, or nil. Reads `summaryData`, so a row that calls it from its body
    /// draws again when the summary changes.
    public func overview(for recording: Recording) -> String? {
        overview(id: recording.id, data: recording.summaryData)
    }

    /// The overview of the summary stored as `data` for the recording `id`, or nil.
    public func overview(id: UUID, data: Data?) -> String? {
        guard let data else {
            forget(id)
            return nil
        }
        let hash = Self.contentHash(data)
        if let hit = entries[id], hit.size == data.count, hit.hash == hash {
            touch(id)
            return hit.overview
        }
        decodeCount += 1
        let overview = SummarySectionModel.overview(RecordingSummary.read(data))
        entries[id] = Entry(size: data.count, hash: hash, overview: overview)
        touch(id)
        while order.count > capacity { entries[order.removeFirst()] = nil }
        return overview
    }

    /// Forgets every cached overview.
    public func removeAll() {
        entries = [:]
        order = []
    }

    /// A hash of every byte (a few KB at most: far cheaper than decoding the JSON).
    private static func contentHash(_ data: Data) -> Int {
        var hasher = Hasher()
        data.withUnsafeBytes { hasher.combine(bytes: $0) }
        return hasher.finalize()
    }

    private func forget(_ id: UUID) {
        guard entries[id] != nil else { return }
        entries[id] = nil
        order.removeAll { $0 == id }
    }

    private func touch(_ id: UUID) {
        if order.last == id { return }
        order.removeAll { $0 == id }
        order.append(id)
    }
}
