import Foundation
import os
import SwiftData
import TranscribeCore

/// The V11 space backfill, the recordings' half of catch-up `"spaces.v11"` (`schema-v11.md`), built as
/// `RecordingFieldsBackfill` is.
///
/// A device that fetched recordings on a build before V11 holds no space for them, with base hashes that agree with the
/// server (no `space` group), and nothing fetches those records again until they change. After the catch-up has
/// refetched every `Folder` (so spaces are known here), this reads only `spaceID` and `spaceSetByHand` of those
/// recordings by id (`SyncTransport.fetchFields`) and applies them:
///
/// - Nothing is read while no space exists here: a recording can only be in a space, so there is nothing to bring.
/// - Candidates are recordings whose `rec.` row has system fields and no pending delete, whose `space` base is nil and
///   whose `spaceID` and `spaceSetByHand` are both nil (the space unknown here).
/// - A partial record is never run through the merge. The `space` group is written only when the partial holds it, and
///   its base becomes the partial's hash of that group; a record without it leaves everything as it was, so nothing is
///   queued. The conditions are checked again at apply time, so a full fetch that applied the record in between wins.
/// - Nothing else moves: not the row's system fields, its pending state, the engine state or a change token.
///
/// Applied in chunks of 100 records, one save each, each only while the run that read them is still the current one.
@MainActor
struct SpaceFieldsBackfill {
    /// The fields read: the recording's `space` group.
    static let keys = ["spaceID", "spaceSetByHand"]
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

    /// Whether any tag here is a space.
    func anySpace() throws -> Bool {
        try context.fetch(FetchDescriptor<Folder>()).contains { $0.kind == .space }
    }

    /// Whether this device does not know the recording's space, by its row and its values now.
    static func needs(_ r: Recording, row: SyncRecordState) -> Bool {
        guard row.systemFields != nil, row.pending != .delete, row.pending != .parkedDelete else { return false }
        return row.baseHashes[SyncSchema.Group.space] == nil && r.spaceID == nil && r.spaceSetByHand == nil
    }

    /// The `rec.` ids to read, sorted by record name.
    func candidates() throws -> [SyncRecordID] {
        let rows = try detector.stateRows(type: .recording).filter { $0.systemFields != nil }
        guard !rows.isEmpty else { return [] }
        let recordings = Dictionary(try context.fetch(FetchDescriptor<Recording>()).map { ($0.id, $0) },
                                    uniquingKeysWith: { a, _ in a })
        return rows.compactMap { row -> SyncRecordID? in
            guard let id = row.recordID, let r = recordings[id.entityID], Self.needs(r, row: row) else { return nil }
            return id
        }.sorted { $0.recordName < $1.recordName }
    }

    /// Writes the spaces the partial records hold where this device still does not know them; returns how many it
    /// wrote. `stillCurrent` is asked before every chunk; when it says no, nothing more is written and this throws
    /// `CancellationError`.
    func apply(_ partials: [SyncRecord], stillCurrent: () -> Bool = { true }) async throws -> Int {
        var written = 0
        let records = partials.filter { $0.id.type == .recording }.sorted { $0.id.recordName < $1.id.recordName }
        var start = 0
        while start < records.count {
            guard stillCurrent() else {
                log.notice("Space backfill stopped: sync stopped or started again during it")
                throw CancellationError()
            }
            let chunk = Array(records[start..<min(start + Self.chunkSize, records.count)])
            let rows = try detector.stateRows(named: chunk.map(\.id.recordName))
            for partial in chunk {
                guard let row = rows[partial.id.recordName], let r = try? store.recording(partial.id.entityID),
                      Self.needs(r, row: row) else { continue }
                let hashes = SyncSchema.hashes(partial.fields, type: .recording)
                guard let hash = hashes[SyncSchema.Group.space] else { continue }
                var unresolved = row.unresolvedLinks
                store.remoteApply(group: SyncSchema.Group.space, of: partial, to: .recording(r), unresolved: &unresolved)
                var base = row.baseHashes
                base[SyncSchema.Group.space] = hash
                row.baseHashes = base
                row.updatedAt = clock.now
                written += 1
            }
            if context.hasChanges { try context.save() }
            start += Self.chunkSize
            await Task.yield()
        }
        log.notice("Space backfill wrote \(written, privacy: .public) spaces from \(records.count, privacy: .public) records")
        return written
    }
}
