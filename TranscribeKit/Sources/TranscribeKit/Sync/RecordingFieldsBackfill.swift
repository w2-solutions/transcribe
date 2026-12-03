import Foundation
import os
import SwiftData
import TranscribeCore

/// The late-upgrade backfill (catch-up `"recordingFields.v8"`, `summaries.md` "Decisions: sync").
///
/// A device that fetched recordings on a build that did not know a field (0.4.3 and `summary`, 0.3.8 and `tagIDs`)
/// holds nil with base hashes that agree with the server, and nothing fetches those records again until they change.
/// Once per run, after a fetch that went through, `SyncCoordinator.runCatchUpsIfNeeded` reads only `summary`,
/// `tagIDs` and `folderID` of those recordings by id (`SyncTransport.fetchFields`) and this applies them:
///
/// - Candidates are `.ready` recordings whose `rec.` row has system fields (the server has acknowledged them) and no
///   pending delete, where the summary is unknown here (`base[summary] == nil` and `summaryData == nil`) or the tag list
///   is (`base[tags] == nil` and `tagIDs == nil`).
/// - A partial record is never run through the merge. Each group is written alone, and only when the partial holds a
///   value: its base becomes the partial's hash of that group (`SyncSchema.hashes(partial)[group]`), and a missing value
///   leaves the base nil, so a server record with no summary queues nothing. `tags` is written only when the partial's
///   `folderID` hashes to the row's `folder` base and is the primary tag this device holds now (the list and the
///   primary tag belong together; a folder change still waiting to go leaves the tags unknown), and notes tags that
///   have not arrived (`noteMissingTags`, through `remoteApply`). As on a fetch (`RemoteApplier.reconcileTags`), a list
///   without the primary tag gets it added; that list then differs from its base and is sent like a fetch's would be.
/// - The conditions are checked again at apply time, so a full fetch that applied the record in between wins.
/// - A summary written here also writes `autoTitle` and rebuilds the recording's search text, in the same save.
/// - Nothing else moves: not the row's system fields (the change tag stays the one the fields it read were agreed
///   with), not its pending state, not the engine state or a change token. A recording's first summary still goes out
///   as a forced create (`SyncCoordinator.forcesCreate`), so an incomplete backfill can never replace the server's.
///
/// Applied in chunks of 100 records, one save each, each only while the run that read them is still the current one.
@MainActor
struct RecordingFieldsBackfill {
    /// The fields read: the two added fields and the primary tag the tag list must agree with.
    static let keys = ["summary", "tagIDs", "folderID"]
    static let chunkSize = 100

    let store: LibraryStore
    let detector: ChangeDetector
    let clock: AppClock
    private let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "sync")

    init(store: LibraryStore, detector: ChangeDetector, clock: AppClock) {
        self.store = store
        self.detector = detector
        self.clock = clock
    }

    var context: ModelContext { store.context }

    struct Outcome: Equatable {
        var summaries = 0
        var tagLists = 0
    }

    /// What this device does not know of a recording, by its row and its values now.
    private struct Needs {
        var summary: Bool
        var tags: Bool
        var any: Bool { summary || tags }

        init(_ r: Recording, row: SyncRecordState) {
            guard r.stage == .ready, row.systemFields != nil, row.pending != .delete, row.pending != .parkedDelete else {
                summary = false
                tags = false
                return
            }
            let base = row.baseHashes
            summary = base[SyncSchema.Group.summary] == nil && r.summaryData == nil
            tags = base[SyncSchema.Group.tags] == nil && r.tagIDs == nil
        }
    }

    /// The `rec.` ids to read, sorted by record name.
    func candidates() throws -> [SyncRecordID] {
        let rows = try detector.stateRows(type: .recording).filter { $0.systemFields != nil }
        guard !rows.isEmpty else { return [] }
        let recordings = Dictionary(try context.fetch(FetchDescriptor<Recording>()).map { ($0.id, $0) },
                                    uniquingKeysWith: { a, _ in a })
        return rows.compactMap { row -> SyncRecordID? in
            guard let id = row.recordID, let r = recordings[id.entityID], Needs(r, row: row).any else { return nil }
            return id
        }.sorted { $0.recordName < $1.recordName }
    }

    /// Writes what the partial records hold where this device still does not know it. `stillCurrent` is asked before
    /// every chunk (the first included, so after the read's await too); when it says no, nothing more is written and
    /// this throws `CancellationError` (the chunks already saved were checked like any other).
    func apply(_ partials: [SyncRecord], stillCurrent: () -> Bool = { true }) async throws -> Outcome {
        var outcome = Outcome()
        let records = partials.filter { $0.id.type == .recording }.sorted { $0.id.recordName < $1.id.recordName }
        var start = 0
        while start < records.count {
            guard stillCurrent() else {
                log.notice("Backfill stopped: sync stopped or started again during it")
                throw CancellationError()
            }
            let chunk = Array(records[start..<min(start + Self.chunkSize, records.count)])
            let rows = try detector.stateRows(named: chunk.map(\.id.recordName))
            for partial in chunk {
                guard let row = rows[partial.id.recordName], let r = try? store.recording(partial.id.entityID) else { continue }
                apply(partial, to: r, row: row, outcome: &outcome)
            }
            if context.hasChanges { try context.save() }
            start += Self.chunkSize
            await Task.yield()
        }
        log.notice("Backfill wrote \(outcome.summaries, privacy: .public) summaries and \(outcome.tagLists, privacy: .public) tag lists from \(records.count, privacy: .public) records")
        return outcome
    }

    private func apply(_ partial: SyncRecord, to r: Recording, row: SyncRecordState, outcome: inout Outcome) {
        typealias G = SyncSchema.Group
        let needs = Needs(r, row: row)
        guard needs.any else { return }
        let hashes = SyncSchema.hashes(partial.fields, type: .recording)
        var base = row.baseHashes
        var unresolved = row.unresolvedLinks
        let e = SyncEntity.recording(r)
        var wroteSummary = false, wroteTags = false
        if needs.summary, let hash = hashes[G.summary] {
            store.remoteApply(group: G.summary, of: partial, to: e, unresolved: &unresolved)
            base[G.summary] = hash
            wroteSummary = true
        }
        if needs.tags, let hash = hashes[G.tags], hashes[G.folder] == base[G.folder],
           Self.primaryTag(of: r, unresolved: unresolved) == Self.folderID(of: partial) {
            store.remoteApply(group: G.tags, of: partial, to: e, unresolved: &unresolved)
            base[G.tags] = hash
            // The primary tag stays inside the list, as `RemoteApplier.reconcileTags` keeps it on a fetch: a list an
            // older build left without the folder it moved the recording to gets it back, and goes out again.
            if let ids = r.tagIDs, let primary = Self.primaryTag(of: r, unresolved: unresolved), !ids.contains(primary) {
                r.tagIDs = LibraryStore.sortedIDs(ids + [primary])
                store.noteMissingTags(of: r, unresolved: &unresolved)
            }
            wroteTags = true
        }
        guard wroteSummary || wroteTags else { return }
        if wroteSummary {
            store.rebuildSearchText(r)
            outcome.summaries += 1
        }
        if wroteTags { outcome.tagLists += 1 }
        row.baseHashes = base
        if unresolved != row.unresolvedLinks { row.unresolvedLinks = unresolved }
        row.updatedAt = clock.now
    }

    /// The primary tag this device holds now: the linked folder, or one that has not arrived yet.
    static func primaryTag(of r: Recording, unresolved: [String: String]) -> UUID? {
        r.folder?.id ?? unresolved["folderID"].flatMap(UUID.init(uuidString:))
    }

    /// The primary tag the partial record holds.
    static func folderID(of partial: SyncRecord) -> UUID? {
        partial.fields["folderID"]?.stringValue.flatMap(UUID.init(uuidString:))
    }
}
