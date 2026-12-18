import Foundation
import SwiftData
import TranscribeCore

/// Points where a test can make the coordinator "crash": everything written since the last save is rolled back.
public enum SyncFaultPoint: Sendable, Equatable {
    /// After a chunk of fetched records is applied, before it is saved.
    case beforeChunkSave
    /// After a send result is applied, before it is saved.
    case beforeSendResultSave
}

struct SyncCrash: Error {}

/// Applies fetched records and merges server copies (§8.4 flows 2 and 3).
///
/// A fetched modification and a `serverRecordChanged` copy go through the same three-way merge. A fetch is applied
/// in chunks of 100 records, modifications first (folders, profiles, recordings, speakers, samples, negatives, group
/// labels, dictation words, devices) and
/// deletions last, each chunk committing the entity writes and their state rows in one save.
@MainActor
final class RemoteApplier {
    static let chunkSize = 100
    /// A link whose target is still missing this long after it was recorded is dropped.
    static let unresolvedLinkLifetime: TimeInterval = 7 * 24 * 3600

    struct Effects {
        var saves: [SyncRecordID] = []
        var deletes: [SyncRecordID] = []
        var touchedProfiles: Set<UUID> = []
        var touchedRecordings: Set<UUID> = []
        var otherModelKey = false
    }

    let store: LibraryStore
    let detector: ChangeDetector
    let clock: AppClock
    /// The embedding model key of this build, when known: a fetched voice on another key means another device runs a
    /// different build.
    let modelKey: String?
    var fault: ((SyncFaultPoint) throws -> Void)?
    var context: ModelContext { store.context }
    private var projector: RecordProjector {
        RecordProjector(context: context, localDeviceID: store.deviceRecordID, joiningAccount: store.joiningAccountHash)
    }

    init(store: LibraryStore, detector: ChangeDetector, clock: AppClock, modelKey: String?) {
        self.store = store; self.detector = detector; self.clock = clock; self.modelKey = modelKey
    }

    // MARK: Fetch

    /// Applies one fetched batch. Throws `SyncCrash` when a fault is injected (nothing of that chunk is saved).
    func applyFetched(modifications: [SyncRecord], deletions: [SyncRecordID], effects: inout Effects) async throws {
        let mods = modifications.sorted {
            $0.id.type.applyOrder != $1.id.type.applyOrder ? $0.id.type.applyOrder < $1.id.type.applyOrder
                : $0.id.recordName < $1.id.recordName
        }
        var start = 0
        while start < mods.count {
            let chunk = Array(mods[start..<min(start + Self.chunkSize, mods.count)])
            let rows = try detector.stateRows(named: chunk.map(\.id.recordName))
            let before = effects.touchedRecordings
            for record in chunk { merge(server: record, state: rows[record.id.recordName], effects: &effects) }
            refreshSearchText(effects.touchedRecordings.subtracting(before))
            try fault?(.beforeChunkSave)
            try context.save()
            start += Self.chunkSize
            await Task.yield()   // each chunk is saved: let the app breathe between chunks
        }
        let dels = deletions.sorted {
            $0.type.applyOrder != $1.type.applyOrder ? $0.type.applyOrder > $1.type.applyOrder : $0.recordName < $1.recordName
        }
        start = 0
        while start < dels.count {
            let chunk = Array(dels[start..<min(start + Self.chunkSize, dels.count)])
            let rows = try detector.stateRows(named: chunk.map(\.recordName))
            for id in chunk { applyDeletion(id, state: rows[id.recordName], effects: &effects) }
            try fault?(.beforeChunkSave)
            try context.save()
            start += Self.chunkSize
            await Task.yield()
        }
    }

    // MARK: Merge

    /// The V11 groups made only of added fields that a server copy without them never clears (`schema-v11.md`): a
    /// space's kind, order and rules, a recording's space, a speaker's discard, a person's voice.
    static func keptWhenServerLacks(_ type: SyncRecordType, group g: String) -> Bool {
        typealias G = SyncSchema.Group
        switch type {
        case .folder: return g == G.kind || g == G.spaceOrder || g == G.spaceRules || g == G.description   // V11, V13
        case .recording: return g == G.space || g == G.sections   // V11, V13
        case .speaker: return g == G.discard
        case .sharePerson: return g == G.voice
        case .profile: return g == G.contact   // V12
        default: return false
        }
    }

    /// The three-way merge of a server copy into the local entity (or a new local entity).
    ///
    /// - The entity's recording is being processed here: skipped, base unchanged. The row keeps its (now old) system
    ///   fields, is marked must-merge and pending a save, so once the recording is ready it is sent even if processing
    ///   changed nothing; that save meets `serverRecordChanged` and merges then (the fetch token has moved on, so
    ///   nothing else would bring the skipped change back), or `unknownItem` if the record was deleted meanwhile.
    /// - The entity is gone here but the row knows the server: delete wins, the delete is (re)queued. Except for a
    ///   received summary whose server copy changed since this device last agreed with it (`remadeElsewhere`).
    /// - Otherwise each group is merged (`MergePolicy`); the new base is the server's hashes, except that applied
    ///   groups take the local re-projection (so an applied value never echoes back).
    func merge(server: SyncRecord, state: SyncRecordState?, effects: inout Effects) {
        let id = server.id
        noteModelKey(server, effects: &effects)
        let serverHashes = SyncSchema.hashes(server)
        if let e = projector.entity(id) {
            if e.isProcessingLocally {
                if let row = state, row.pending == .none || row.pending == .save {
                    row.markMustMergeWithServer()   // keeps the old change tag: see `mustMergeWithServer`
                    row.pending = .save
                    row.updatedAt = clock.now
                }
                return
            }
            let row = state ?? newRow(id)
            var unresolved = row.unresolvedLinks
            let local = RecordProjector.hashes(e, unresolved: unresolved)
            var ownDevice = false
            if case .device(_, let isLocal, _) = e { ownDevice = isLocal }
            var actions = MergePolicy.decide(type: id.type, local: local, base: row.baseHashes, server: serverHashes,
                                             ownDevice: ownDevice)
            // V11 (decision 2): filing never moves a recording whose space was set by hand, on any device. Both sides
            // changed the space, this device by filing and the server by hand (another device's choice this device
            // had not seen when it filed): the hand choice wins, not the device saving now.
            if case .recording(let r) = e, actions[SyncSchema.Group.space] == .keepLocal, r.spaceSetByHand != true,
               server.fields["spaceSetByHand"]?.boolValue == true {
                actions[SyncSchema.Group.space] = .takeServer
            }
            let tagsBefore = TagsBefore(e, unresolved: unresolved)
            var applied: Set<String> = []
            for g in SyncSchema.groupNames(id.type) {
                switch actions[g] ?? .same {
                case .takeServer:
                    // V8: a summary the server lacks (a record an older build created) is unknown, never a clear, and
                    // a ready summary beats a declined one for the same inputs. Either way the local summary is kept,
                    // and leaving the group's base at the server's hash sends it back.
                    if g == SyncSchema.Group.summary, case .recording(let r) = e,
                       Self.keepsLocalSummary(local: r.summaryData, server: server.fields["summary"]?.bytesValue) {
                        touch(e, effects: &effects)
                        continue
                    }
                    store.remoteApply(group: g, of: server, to: e, unresolved: &unresolved)
                    // A speaker source the server lacks (a record an older build created) is kept here, not
                    // cleared; leaving the group's base at the server's hash sends it back to the server.
                    if g == SyncSchema.Group.stats, case .speaker(let s) = e, s.captureSource != nil,
                       server.fields["captureSource"]?.stringValue == nil {
                        touch(e, effects: &effects)
                        continue
                    }
                    // The same for a recording's tag list (V6): a record without the field is unknown, never a clear
                    // (a clear is `SyncSchema.noTagsMarker`), so the list is kept and sent back.
                    if g == SyncSchema.Group.tags, case .recording(let r) = e, r.tagIDs != nil, serverHashes[g] == nil {
                        touch(e, effects: &effects)
                        continue
                    }
                    // And for a saved voice's (V11): a record a V10 build created has no list.
                    if g == SyncSchema.Group.tags, case .profile(let p) = e, p.tagIDs != nil, serverHashes[g] == nil {
                        touch(e, effects: &effects)
                        continue
                    }
                    // And for the V11 space, discard and voice groups (`schema-v11.md`): a record without the group (one
                    // a build before V11 created) is unknown, never a clear; `remoteApply` left the value here as it
                    // was, and leaving the base at the server's sends it back.
                    if Self.keptWhenServerLacks(id.type, group: g), local[g] != nil, serverHashes[g] == nil {
                        touch(e, effects: &effects)
                        continue
                    }
                    applied.insert(g)
                    touch(e, effects: &effects)
                case .union:
                    if case .speaker(let s) = e {
                        let theirs = (server.fields["rejectedProfileIDs"]?.stringsValue ?? []).compactMap(UUID.init(uuidString:))
                        s.rejectedProfileIDs = LibraryStore.sortedIDs(s.rejectedProfileIDs + theirs)
                    } else if case .recording(let r) = e {
                        // V6 tags: both sides' sets (this device's derived one too, when it never wrote one). The
                        // primary tag stays inside the union, since each side's primary is in its own set.
                        let theirs = (server.fields["tagIDs"]?.stringsValue ?? []).compactMap(UUID.init(uuidString:))
                        r.tagIDs = LibraryStore.sortedIDs(tagsBefore.tags + theirs)
                    } else if case .profile(let p) = e {
                        // V11: both sides' tags on the voice (the marker is not an id, so a clear adds nothing).
                        let theirs = (server.fields["tagIDs"]?.stringsValue ?? []).compactMap(UUID.init(uuidString:))
                        p.tagIDs = LibraryStore.sortedIDs((p.tagIDs ?? []) + theirs)
                    }
                case .keepLocalJoinSource:
                    if case .speaker(let s) = e {
                        s.captureSource = MergePolicy.joinedSource(local: s.captureSource,
                                                                   server: server.fields["captureSource"]?.stringValue)
                    }
                case .mergeWord:
                    if case .dictationWord(let w) = e { store.remoteMerge(w, with: server) }
                case .same, .keepLocal:
                    break
                }
            }
            if case .recording(let r) = e {
                reconcileTags(r, before: tagsBefore, actions: actions, server: server, serverHashes: serverHashes,
                              base: row.baseHashes, unresolved: &unresolved)
            }
            if case .profile(let p) = e { store.noteMissingTags(of: p, unresolved: &unresolved) }
            // V10 (D29): this device's own record, kept as it is here (a row written before the fetch of a join, as at
            // a reinstall or a join again), still brings the account's copy of its choices, which the send then
            // carries back with the rest of the row. It is merged by stamps, never taken outright: outside a join the
            // server's copy is often an older save of this device's own (an echo after a send that did not fetch).
            if case .device(let d, true, let account) = e, actions[SyncSchema.Group.body] == .keepLocal {
                LibraryStore.adoptOwnChoices(server.fields["choices"]?.bytesValue, to: d, account: account)
            }
            row.unresolvedLinks = unresolved
            let after = RecordProjector.hashes(e, unresolved: unresolved)
            var base = serverHashes
            for g in applied { base[g] = after[g] }
            row.baseHashes = base
            row.systemFields = server.systemFields
            row.updatedAt = clock.now
            switch row.pending {
            case .delete, .parkedDelete:
                break
            case .none, .save:
                if after != base {
                    row.pending = .save
                    effects.saves.append(id)
                } else {
                    row.pending = .none
                }
            }
            return
        }
        var remade = false
        if let row = state, row.pending == .delete || row.pending == .parkedDelete || !row.isFresh {
            remade = Self.remadeElsewhere(id, row: row, server: serverHashes)
        }
        if let row = state, row.pending == .delete || row.pending == .parkedDelete || !row.isFresh, !remade {
            // Deleted on this device after it last agreed with the server: delete wins. A delete already confirmed
            // here is queued again. One not yet confirmed (made while sync was not running, so no scan has counted
            // it) is left to the full scan that follows every fetch, so the mass-delete breaker counts it and can
            // hold it with the others; sending it now would get past "Restore them from iCloud".
            row.systemFields = server.systemFields
            if row.pending == .delete {
                effects.deletes.append(id)
            }
            row.updatedAt = clock.now
            return
        }
        let e = store.remoteInsert(server)
        var unresolved: [String: String] = [:]
        for g in SyncSchema.groupNames(id.type) { store.remoteApply(group: g, of: server, to: e, unresolved: &unresolved) }
        if case .recording(let r) = e {
            reconcileTags(r, before: TagsBefore(), actions: [:], server: server, serverHashes: serverHashes, base: [:],
                          unresolved: &unresolved)
        }
        let row = state ?? newRow(id)
        row.unresolvedLinks = unresolved
        row.baseHashes = RecordProjector.hashes(e, unresolved: unresolved)
        row.systemFields = server.systemFields
        row.pending = .none
        row.updatedAt = clock.now
        // A received summary made again elsewhere (`remadeElsewhere`): its delete may already be queued in the
        // transport. Queuing a save takes that delete out (both transports drop a pending delete of a record queued
        // to save), and the save itself is skipped, since nothing is pending (`provide` returns nil).
        if remade { effects.saves.append(id) }
        touch(e, effects: &effects)
    }

    // MARK: Received summaries (V9)

    /// A received summary deleted here (its delete pending, parked, held by the breaker or not marked yet) whose server
    /// copy differs from the one this device last agreed with is a summary another of the user's devices made again
    /// after a new share of the recording, under the same derived id (`sharing.md` "Decisions: data"). The local delete
    /// was about the old summary, so it is dropped and the server copy is taken. A received summary is only ever
    /// deleted because its share was withdrawn, and every device of the recipient sees that withdrawal itself, so a
    /// summary still due to go is deleted by the device that holds its copy. With no agreed base nothing tells the two
    /// apart, and delete wins as for every other type.
    static func remadeElsewhere(_ id: SyncRecordID, row: SyncRecordState, server: [String: String]) -> Bool {
        id.type == .receivedSummary && !row.baseHashes.isEmpty && server != row.baseHashes
    }

    /// A received summary written here since this device last agreed with the server (its hashes differ from a
    /// non-empty base): a summary made again after a new share, over a delete that was never marked (sync was off,
    /// paused, or the flush had not run). A delete that arrives for it, by fetch or as `unknownItem` when its save goes
    /// out, was about the old summary: it stays and goes out as new. Every device of the recipient sees a withdrawal
    /// itself, so a summary whose share is really gone is deleted by the device that holds it (rule 3's reasoning).
    func changedHere(_ id: SyncRecordID, _ e: SyncEntity, row: SyncRecordState) -> Bool {
        id.type == .receivedSummary && !row.baseHashes.isEmpty
            && RecordProjector.hashes(e, unresolved: row.unresolvedLinks) != row.baseHashes
    }

    // MARK: Summary (V8)

    /// Whether a recording keeps its own summary where the merge would otherwise take the server's (`summaries.md`
    /// "Decisions: sync"):
    ///
    /// - the server's copy has no summary: a missing field is unknown (a record an older build created), never a clear;
    ///   nothing legitimately clears a summary, a remake replaces it;
    /// - the local summary is ready and the server's is declined, both made from the same inputs (`by.inputs`): a refusal
    ///   by one model never replaces a summary another model made of the same text. The declined side then meets the
    ///   ready copy on the server and takes it, so the devices converge.
    ///
    /// In every other case the server's copy wins (the first to reach iCloud is kept); with different inputs too, since
    /// the declined one may be the remake of newer inputs.
    static func keepsLocalSummary(local: Data?, server: Data?) -> Bool {
        guard let local else { return false }
        guard let server else { return true }
        guard case .ready(let mine) = RecordingSummary.read(local),
              case .declined(let theirs) = RecordingSummary.read(server) else { return false }
        return mine.by.inputs == theirs.by.inputs
    }

    // MARK: Tags (V6)

    /// A recording's tags as the merge found them: whether this device had written them (`tagIDs` non-nil), and its
    /// primary tag (the folder, or the id of one that has not arrived).
    struct TagsBefore {
        var explicit = false
        var primary: UUID?
        var tags: [UUID] = []

        init() {}

        init(_ e: SyncEntity, unresolved: [String: String]) {
            guard case .recording(let r) = e else { return }
            explicit = r.tagIDs != nil
            primary = r.folder?.id ?? unresolved["folderID"].flatMap(UUID.init(uuidString:))
            tags = r.tagIDs ?? (primary.map { [$0] } ?? [])
        }
    }

    /// Keeps a recording's tag list and its primary tag (`folder`, the one folder builds before V6 read and write)
    /// together after a merge, so the folder is always one of the tags:
    ///
    /// - **A folder move alone** (the server's `folder` group changed and its `tags` group did not, and this device
    ///   takes the folder): an older build's "Move to folder". A V6 device never sends that alone, since its primary
    ///   tag is part of the list's value (`SyncValue.tagList`). On a recording whose tags were written here it
    ///   replaces the previous primary tag with the new folder and keeps the others; "No folder" removes only the
    ///   primary. When the new folder is already one of the tags, nothing is removed and only the primary changes:
    ///   the older build may have moved from a primary this device no longer has (its save met a V6 change of the
    ///   primary, kept its own folder and re-sent it), and removing this device's primary would then drop a tag
    ///   nobody removed (review 2026-11-30). The cost is that such a move keeps its old folder as a tag here (a tag
    ///   kept, never one lost). The list then differs from the server's and is sent, so the other V6 devices get it
    ///   explicitly (each makes the same translation, so it converges). A recording whose tags were never written
    ///   here needs nothing: its tags follow the folder.
    /// - **Otherwise a folder outside the list** (the server's list and folder come from different writers, or this
    ///   device's own folder move meets a new server list) is added to the list, so it shows as a tag. When this device
    ///   moved its own folder since it last agreed with the server and keeps that move, the server's folder leaves the
    ///   list (the move replaces it, as above). With no agreed base (a join, an account merge, a restore) nothing here
    ///   was moved, so both sides' tags are kept (review 2026-11-30: a derived list used to lose the server's primary).
    ///   As the tags group was applied, this is not sent by itself: the device that wrote the list sends the
    ///   translated one.
    ///
    /// It also notes the list's ids whose tag has not arrived (`noteMissingTags`).
    private func reconcileTags(_ r: Recording, before: TagsBefore, actions: [String: MergePolicy.Action], server: SyncRecord,
                               serverHashes: [String: String], base: [String: String], unresolved: inout [String: String]) {
        typealias G = SyncSchema.Group
        let serverFolder = server.fields["folderID"]?.stringValue.flatMap(UUID.init(uuidString:))
        let primary = r.folder?.id ?? unresolved["folderID"].flatMap(UUID.init(uuidString:))
        if before.explicit, actions[G.folder] == .takeServer, serverHashes[G.tags] == base[G.tags], let ids = r.tagIDs {
            var next = Set(ids)
            if serverFolder.map({ !next.contains($0) }) ?? true {
                if let old = before.primary { next.remove(old) }
                if let serverFolder { next.insert(serverFolder) }
            }
            let sorted = LibraryStore.sortedIDs(Array(next))
            if sorted != ids { r.tagIDs = sorted }
        } else if let ids = r.tagIDs, let primary, !ids.contains(primary) {
            var next = Set(ids)
            // keepLocal against an agreed base means this device moved the folder since then.
            if actions[G.folder] == .keepLocal, !base.isEmpty, let serverFolder { next.remove(serverFolder) }
            next.insert(primary)
            r.tagIDs = LibraryStore.sortedIDs(Array(next))
        }
        store.noteMissingTags(of: r, unresolved: &unresolved)
    }

    private func newRow(_ id: SyncRecordID) -> SyncRecordState {
        let row = SyncRecordState(recordName: id.recordName, type: id.type, entityID: id.entityID, now: clock.now)
        context.insert(row)
        return row
    }

    private func touch(_ e: SyncEntity, effects: inout Effects) {
        switch e {
        case .recording(let r): effects.touchedRecordings.insert(r.id)
        case .speaker(let s): if let r = s.recording { effects.touchedRecordings.insert(r.id) }
        case .profile(let p):
            effects.touchedProfiles.insert(p.id)
            for s in p.speakers { if let r = s.recording { effects.touchedRecordings.insert(r.id) } }   // names in search text
        case .sample(let s): if let p = s.profile { effects.touchedProfiles.insert(p.id) }
        case .negative(let n): if let p = n.profile { effects.touchedProfiles.insert(p.id) }
        case .folder, .groupLabel: break   // a label changes no profile state: its group is worked out when drawn
        case .dictationWord: break         // the engine reads the list when a dictation starts
        case .device: break                // the device directory reads the rows when it is asked
        case .sharePerson, .shareRule, .receivedSummary: break   // sharing reads its rows when it next runs
        }
    }

    private func noteModelKey(_ record: SyncRecord, effects: inout Effects) {
        guard let modelKey else { return }
        switch record.id.type {
        case .profile, .sample, .negative:
            if let key = record.fields["embeddingModelKey"]?.stringValue, key != modelKey { effects.otherModelKey = true }
        default:
            break
        }
    }

    // MARK: Delete

    /// A delete from the server: delete wins over any local edit. An entity whose recording is being processed here
    /// waits as a parked delete, applied once the recording is ready.
    ///
    /// One exception, for the two types with derived ids, dictation words and received summaries (V9): an entity this
    /// device has never had acknowledged by the server (its row has no system fields, or there is no row yet) is this
    /// device's own. Its record name is derived (from the word, or from the owner and the recording), so an older
    /// delete of another device's copy names it too, such as a late delete of a withdrawn summary made again here
    /// after a new share, but that delete was never about this copy. The entity stays and goes out as new (its row,
    /// when there is one, is pending a save), so the record comes back. Other types keep delete wins: their ids are
    /// random, so the delete is always of this entity. A received summary acknowledged before but written here since
    /// (`changedHere`) stays too and goes out as new.
    func applyDeletion(_ id: SyncRecordID, state: SyncRecordState?, effects: inout Effects) {
        if let e = projector.entity(id) {
            if id.type == .dictationWord || id.type == .receivedSummary, state?.systemFields == nil {
                if let state {
                    if state.pending != .save {
                        state.pending = .save
                        state.updatedAt = clock.now
                    }
                    effects.saves.append(id)
                }
                return
            }
            if let state, changedHere(id, e, row: state) {
                // Sent again as new: the server's record is gone, so the row forgets it.
                state.systemFields = nil
                state.baseHashes = [:]
                state.pending = .save
                state.updatedAt = clock.now
                effects.saves.append(id)
                return
            }
            if e.isProcessingLocally {
                let row = state ?? newRow(id)
                row.pending = .parkedDelete
                row.updatedAt = clock.now
                return
            }
            switch e {
            case .sample(let s): if let p = s.profile { effects.touchedProfiles.insert(p.id) }
            case .negative(let n): if let p = n.profile { effects.touchedProfiles.insert(p.id) }
            case .speaker(let s): if let r = s.recording { effects.touchedRecordings.insert(r.id) }
            default: break
            }
            store.remoteDelete(e)
        }
        if let state { context.delete(state) }
    }

    /// Rebuilds the search text of recordings whose transcript, title or speaker names may have changed.
    func refreshSearchText(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let wanted = Array(ids)
        for r in (try? context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { wanted.contains($0.id) }))) ?? [] {
            store.rebuildSearchText(r)
        }
    }

    // MARK: Fetch finished

    /// Resolves links whose targets have arrived (or drops ones missing for 7 days) and recomputes `needsResample`.
    /// Returns the recordings whose speakers gained a link (their search text names those speakers).
    @discardableResult
    func finishFetch(touchedProfiles: Set<UUID>) throws -> Set<UUID> {
        var linked: Set<UUID> = []
        let rows = try context.fetch(FetchDescriptor<SyncRecordState>(predicate: #Predicate { $0.unresolvedLinksJSON != nil }))
        for row in rows {
            guard let id = row.recordID, let e = projector.entity(id) else { continue }
            var links = row.unresolvedLinks
            for (field, raw) in links.sorted(by: { $0.key < $1.key }) {
                if field == LibraryStore.missingTagsKey {
                    // V6: tag ids with no tag here. Forget the ones that arrived; drop the rest from the list once
                    // they have been missing as long as a link may be (the write syncs like an edit). V11: a saved
                    // voice's list the same way.
                    let missing: [UUID]
                    switch e {
                    case .recording(let r): missing = store.missingTagIDs(of: r)
                    case .profile(let p): missing = store.missingTagIDs(of: p)
                    default: links.removeValue(forKey: field); continue
                    }
                    if missing.isEmpty {
                        links.removeValue(forKey: field)
                    } else if clock.now.timeIntervalSince(row.updatedAt) >= Self.unresolvedLinkLifetime {
                        if case .recording(let r) = e {
                            store.writeTags(Set(r.tagIDs ?? []).subtracting(missing), to: r,
                                            index: (try? store.tagIndex()) ?? [:])
                        } else if case .profile(let p) = e {
                            store.writeVoiceTags(p.tagIDSet.subtracting(missing), to: p)
                        }
                        links.removeValue(forKey: field)
                    } else {
                        links[field] = missing.map(\.uuidString).joined(separator: ",")
                    }
                    continue
                }
                if LibraryStore.linkIsSet(field: field, on: e) {
                    links.removeValue(forKey: field)
                } else if let target = UUID(uuidString: raw), store.resolveLink(field: field, targetID: target, on: e) {
                    links.removeValue(forKey: field)
                    if case .speaker(let s) = e, let r = s.recording { linked.insert(r.id) }
                } else if clock.now.timeIntervalSince(row.updatedAt) >= Self.unresolvedLinkLifetime {
                    links.removeValue(forKey: field)
                }
            }
            if links != row.unresolvedLinks { row.unresolvedLinks = links }
        }
        if !touchedProfiles.isEmpty {
            let ids = Array(touchedProfiles)
            for p in try context.fetch(FetchDescriptor<VoiceProfile>(predicate: #Predicate { ids.contains($0.id) })) {
                store.recomputeNeedsResample(p)
            }
        }
        return linked
    }
}
