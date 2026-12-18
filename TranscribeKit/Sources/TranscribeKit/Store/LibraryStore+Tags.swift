import Foundation
import SwiftData
import TranscribeCore

/// Tags (schema V6; a tag is a `Folder`). Every method is one transaction with at most one save, like the rest of the
/// store. A recording's tags are its `effectiveTagIDs`: `tagIDs` once written here, else its legacy folder. Writes keep
/// three rules:
///
/// - A recording whose tags were never written here (`tagIDs == nil`, pre-V6 data) keeps nil whenever only its folder
///   needs to change (a merge, a delete, a legacy move), so the upgrade never turns derived tags into written ones
///   behind the user's back. Any other change writes the full set.
/// - `Recording.folder` (the primary tag, the one folder builds before V6 show) always stays inside the written set:
///   the tag the caller prefers, else the current primary, else the oldest tag on this device (`Folder.olderFirst`).
/// - Ids of tags that have not arrived here are kept in a recording's list and skipped when it is shown.
public extension LibraryStore {
    /// See `LibraryStoring.createTag(name:emoji:)`.
    @discardableResult
    func createTag(name: String, emoji: String?) throws -> UUID {
        let full = try Self.validTagName(name, emoji: emoji)
        // V11: tags and spaces share one namespace; a space's name is refused, never reused (`spaces.md`).
        if try existingSpace(named: full, excluding: nil) != nil { throw StoreError.invalidName }
        if let existing = try existingTag(named: full) { return existing.id }
        let tag = Folder(name: full, createdAt: clock.now)
        context.insert(tag)
        try context.save()
        return tag.id
    }

    /// See `LibraryStoring.renameTag(id:name:)`.
    func renameTag(id: UUID, name: String) throws {
        let tag = try folder(id)
        let typed = TagName.split(name)
        let full = try Self.validTagName(typed.title, emoji: typed.emoji ?? tag.emoji)
        if try existingSpace(named: full, excluding: id) != nil { throw StoreError.invalidName }
        guard let survivor = try existingTag(named: full, excluding: id) else {
            guard tag.name != full else { return }
            tag.name = full
            try refreshShareRuleKeys(of: tag)   // V9: its rules follow the name
            try context.save()
            return
        }
        // Merge into the tag that already has the name, as sync's same-name repair would; the survivor keeps its name
        // and the loser's share rules move onto it (`retag`).
        try retag(from: id, to: survivor)
        context.delete(tag)
        try context.save()
    }

    /// See `LibraryStoring.setTagEmoji(id:emoji:)`.
    func setTagEmoji(id: UUID, emoji: String?) throws {
        let tag = try folder(id)
        let title = tag.title
        guard !title.isEmpty else { throw StoreError.invalidName }
        let full = try Self.validTagName(title, emoji: emoji, keepTitleEmoji: false)
        guard tag.name != full else { return }
        tag.name = full
        try refreshShareRuleKeys(of: tag)   // V9: its rules follow the name
        try context.save()
    }

    /// Deletes the tag, takes it off every recording, and deletes the rules that share it (V9), in one save.
    func deleteTag(id: UUID) throws {
        let tag = try folder(id)
        try deleteShareRules(for: .tag(id))
        try removeTagEverywhere(id)
        context.delete(tag)
        try context.save()
    }

    func setTags(recordingID: UUID, tagIDs: Set<UUID>) throws {
        let r = try recording(recordingID)
        let index = try tagIndex()
        let current = currentTagIDs(of: r)
        for id in tagIDs where !current.contains(id) && index[id] == nil { throw StoreError.notFound("tag \(id)") }
        // V11: a space is never one of a recording's tags (`setSpace` places a recording in one).
        for id in tagIDs where index[id]?.isSpace == true { throw StoreError.notFound("tag \(id)") }
        let pending = current.filter { index[$0] == nil }
        if changeTags(of: r, to: tagIDs.union(pending), index: index) { try context.save() }
    }

    func addTag(_ tagID: UUID, toRecording recordingID: UUID) throws {
        let r = try recording(recordingID)
        let index = try tagIndex()
        guard index[tagID] != nil, index[tagID]?.isSpace != true else { throw StoreError.notFound("tag \(tagID)") }
        if changeTags(of: r, to: currentTagIDs(of: r).union([tagID]), index: index) { try context.save() }
    }

    func removeTag(_ tagID: UUID, fromRecording recordingID: UUID) throws {
        let r = try recording(recordingID)
        if changeTags(of: r, to: currentTagIDs(of: r).subtracting([tagID]), index: try tagIndex()) { try context.save() }
    }

    /// See `LibraryStoring.addTag(named:emoji:toRecording:)`.
    @discardableResult
    func addTag(named name: String, emoji: String?, toRecording recordingID: UUID) throws -> UUID {
        let full = try Self.validTagName(name, emoji: emoji)
        if try existingSpace(named: full, excluding: nil) != nil { throw StoreError.invalidName }
        let r = try recording(recordingID)
        var index = try tagIndex()
        var inserted = false
        let tag: Folder
        if let existing = try existingTag(named: full) {
            tag = existing
        } else {
            tag = Folder(name: full, createdAt: clock.now)
            context.insert(tag)
            inserted = true
        }
        index[tag.id] = tag
        let changed = changeTags(of: r, to: currentTagIDs(of: r).union([tag.id]), index: index)
        if changed || inserted { try context.save() }
        return tag.id
    }

    func addTag(_ tagID: UUID, toRecordings recordingIDs: [UUID]) throws {
        let index = try tagIndex()
        guard index[tagID] != nil, index[tagID]?.isSpace != true else { throw StoreError.notFound("tag \(tagID)") }
        var changed = false
        for r in try recordings(recordingIDs) {
            changed = changeTags(of: r, to: currentTagIDs(of: r).union([tagID]), index: index) || changed
        }
        if changed { try context.save() }
    }

    func removeTag(_ tagID: UUID, fromRecordings recordingIDs: [UUID]) throws {
        let index = try tagIndex()
        var changed = false
        for r in try recordings(recordingIDs) {
            changed = changeTags(of: r, to: currentTagIDs(of: r).subtracting([tagID]), index: index) || changed
        }
        if changed { try context.save() }
    }
}

extension LibraryStore {
    /// The folder move from before tags ("Move to folder"): replaces the recording's primary tag with `folderID` (its
    /// other tags stay), or removes the primary tag for nil ("No folder"). A recording whose tags were never written
    /// here (pre-V6 data) just changes its folder, as a build from before tags (0.3.8 and earlier) does. The app no
    /// longer offers it (redesign, 2026-11-30); the sync tests use it to change a folder without writing tags. An
    /// older build's move arriving from the server is translated in `RemoteApplier.reconcileTags`, not here.
    func move(recordingID: UUID, toFolder folderID: UUID?) throws {
        let r = try recording(recordingID)
        let target = try folderID.map { try folder($0) }
        guard let ids = r.tagIDs else {
            guard r.folder?.id != folderID else { return }
            r.folder = target
            try context.save()
            return
        }
        var next = Set(ids)
        if let primary = r.folder?.id { next.remove(primary) }
        if let target { next.insert(target.id) }
        let before = (ids, r.folder?.id)
        writeTags(next, to: r, index: try tagIndex(), preferredPrimary: target?.id)
        if before != (r.tagIDs ?? [], r.folder?.id) { try context.save() }
    }
}

extension LibraryStore {
    /// Every tag on this device by id.
    func tagIndex() throws -> [UUID: Folder] {
        Dictionary(try context.fetch(FetchDescriptor<Folder>()).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// The tag that `name` names (`Folder.sameTag`: the same `nameKey`, or the same title whatever the emoji, so
    /// "work" finds "💼 Work"; the oldest when several do: a library from before tags, or with sync off, can hold two
    /// "Work" folders), other than `excluding`. A tag with exactly the name wins over one with only the title.
    func existingTag(named name: String, excluding: UUID? = nil) throws -> Folder? {
        let key = Folder.nameKey(name)
        let candidates = try context.fetch(FetchDescriptor<Folder>())
            .filter { !$0.isSpace && $0.id != excluding && Folder.sameTag($0.name, name) }
            .sorted(by: Folder.olderFirst)
        return candidates.first { Folder.nameKey($0.name) == key } ?? candidates.first
    }

    /// The stored name for a typed tag name and an optional emoji: the title (the name without a leading emoji,
    /// trimmed) must be 1 to `Folder.maxNameLength` characters, and `emoji`, when given, exactly one emoji
    /// (`StoreError.invalidName` otherwise). `emoji` replaces an emoji typed in `name`; with `keepTitleEmoji` false a
    /// nil `emoji` clears it.
    nonisolated static func validTagName(_ name: String, emoji: String?, keepTitleEmoji: Bool = true) throws -> String {
        let typed = TagName.split(name)
        guard !typed.title.isEmpty, typed.title.count <= Folder.maxNameLength else { throw StoreError.invalidName }
        var chosen = keepTitleEmoji ? typed.emoji : nil
        if let emoji {
            guard let valid = TagName.normalisedEmoji(emoji) else { throw StoreError.invalidName }
            chosen = valid
        }
        return TagName.compose(emoji: chosen, title: typed.title)
    }

    /// The listed recordings that exist; missing ones are skipped.
    func recordings(_ ids: [UUID]) throws -> [Recording] {
        let wanted = Set(ids)
        return try context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { wanted.contains($0.id) }))
    }

    /// The recording's tags as a local edit starts from: `tagIDSet`, plus the folder it was put in elsewhere whose
    /// record has not arrived here yet (kept in its sync row's `unresolvedLinks`, and still sent as its folder). The
    /// sync merge counts that folder as a tag (`RemoteApplier.TagsBefore`), so the store must too: an edit that left it
    /// out would replace the folder on the wire, and the pending link would then be dropped when the folder arrived
    /// (review 2026-11-30).
    func currentTagIDs(of r: Recording) -> Set<UUID> {
        var ids = r.tagIDSet
        if let pending = pendingFolderID(of: r) { ids.insert(pending) }
        return ids
    }

    /// The id of the recording's folder whose record has not arrived (only while `folder` is nil).
    func pendingFolderID(of r: Recording) -> UUID? {
        guard r.folder == nil, let row = syncRow(of: r) else { return nil }
        return row.unresolvedLinks["folderID"].flatMap(UUID.init(uuidString:))
    }

    /// The recording's sync row, when sync has seen it.
    func syncRow(of r: Recording) -> SyncRecordState? {
        let name = SyncRecordID(type: .recording, entityID: r.id).recordName
        return try? context.fetch(FetchDescriptor<SyncRecordState>(predicate: #Predicate { $0.recordName == name })).first
    }

    /// Gives the recording the tag set `next` when it differs from what it has now (`currentTagIDs`). A folder that
    /// has not arrived stays the primary tag while it is in `next` (its link stays pending, so it is still sent as the
    /// folder and resolves when it arrives). Ids with no tag here are noted in the sync row, so they resolve or expire
    /// as fetched ones do (`RemoteApplier.finishFetch`). Returns whether anything changed; does not save.
    @discardableResult
    func changeTags(of r: Recording, to next: Set<UUID>, index: [UUID: Folder]) -> Bool {
        let pending = pendingFolderID(of: r)
        var current = r.tagIDSet
        if let pending { current.insert(pending) }
        guard next != current else { return false }
        writeTags(next, to: r, index: index, pendingPrimary: pending)
        if let row = syncRow(of: r) {
            var links = row.unresolvedLinks
            noteMissingTags(of: r, unresolved: &links)
            if links != row.unresolvedLinks {
                row.unresolvedLinks = links
                row.updatedAt = clock.now   // the missing ids' lifetime starts now
            }
        }
        return true
    }

    /// Writes `ids` as the recording's tags (sorted by `uuidString`, so the list is the same on every device whatever
    /// order they were added in) and keeps its primary tag (`folder`) inside them: `preferredPrimary` when it is in the
    /// set and on this device, else the current primary when still in the set, else the oldest tag in the set that is
    /// on this device (`Folder.olderFirst`, as sync's same-name repair orders tags), else none. Does not save.
    /// `pendingPrimary` is the recording's folder whose record has not arrived (`pendingFolderID`): while it is in the
    /// set and nothing is preferred, the folder stays nil and its pending link is left as it is.
    ///
    /// Sync's apply and merge (and its same-name repair) use this too, so a recording's primary tag follows the same
    /// rule whoever wrote the set.
    func writeTags(_ ids: Set<UUID>, to r: Recording, index: [UUID: Folder], preferredPrimary: UUID? = nil,
                   pendingPrimary: UUID? = nil) {
        let sorted = ids.sorted { $0.uuidString < $1.uuidString }
        if r.tagIDs != sorted { r.tagIDs = sorted }
        let prefersOther = preferredPrimary.map { ids.contains($0) && index[$0] != nil } ?? false
        if let pendingPrimary, r.folder == nil, ids.contains(pendingPrimary), !prefersOther { return }
        let primary = Self.primaryTagID(preferred: preferredPrimary, current: r.folder?.id, among: ids, index: index)
        if r.folder?.id != primary { r.folder = primary.flatMap { index[$0] } }
    }

    /// Takes the tag `id` off every recording and every saved voice (V11) before the tag itself is deleted (here or
    /// by sync): explicit tag lists lose it and get a primary tag inside what is left (`writeTags`), and a recording
    /// whose tags were never written here only loses its folder; a voice's list just loses the id. Recordings and
    /// voices are kept. Does not save.
    ///
    /// The local delete and a delete that arrives from another device (`remoteDelete`) both use it, so every device
    /// strips the id the same way, and the writes sync as ordinary recording and voice edits (a device that fetched
    /// the record with the id before the delete reached it strips it and sends the list again).
    func removeTagEverywhere(_ id: UUID) throws {
        var index = try tagIndex()
        index[id] = nil
        for r in try context.fetch(FetchDescriptor<Recording>()) where r.hasTag(id) || r.folder?.id == id {
            if let ids = r.tagIDs {
                writeTags(Set(ids).subtracting([id]), to: r, index: index)
            } else {
                r.folder = nil
            }
        }
        for p in try voices(withTag: id) { writeVoiceTags(p.tagIDSet.subtracting([id]), to: p) }
        try swapSectionTag(id, for: nil)   // V13: sections lose it too
    }

    /// V13 (`tag-sections.md`): every recording's sections that carry tag `id` swap it for `replacement` (nil = drop
    /// it), de-duplicated and kept to `RecordingSections.maxTags`. Writes only recordings whose sections change. Does
    /// not save.
    func swapSectionTag(_ id: UUID, for replacement: UUID?) throws {
        for r in try context.fetch(FetchDescriptor<Recording>()) where r.sectionsData != nil {
            var value = r.sections
            guard value.allTagIDs.contains(id) else { continue }
            value.sections = value.sections.map { s in
                guard s.tagIDs.contains(id) else { return s }
                var ids = s.tagIDs.filter { $0 != id }
                if let replacement, !ids.contains(replacement) { ids.append(replacement) }
                return RecordingSection(id: s.id, start: s.start, title: s.title,
                                        tagIDs: Array(ids.prefix(RecordingSections.maxTags)), byHand: s.byHand)
            }
            r.sections = value
        }
    }

    /// The older live tag of the same name as `tag`, if there is one: what a same-name merge on another device kept.
    /// Does not save.
    func sameNameSurvivor(of tag: Folder) throws -> Folder? {
        let id = tag.id, key = Folder.nameKey(tag.name)
        return try tagIndex().values
            .filter {
                $0.id != id && !$0.isDeleted && $0.kind == tag.kind && Folder.nameKey($0.name) == key
                    && Folder.olderFirst($0, tag)
            }
            .sorted(by: Folder.olderFirst).first
    }

    /// Moves every recording from tag `loserID` to `survivor`, before the loser is deleted: a rename onto a taken name
    /// here, and sync's same-name repair (`InvariantRepair`), so both reach the same lists. An explicit list swaps the
    /// id (de-duplicated) and keeps the survivor as primary where the loser was; a recording whose tags were never
    /// written here only moves its folder. The loser's share rules move onto the survivor too (V9,
    /// `moveShareRules`), so a merge never stops a share, and every saved voice's list swaps the id too (V11). Does
    /// not save.
    func retag(from loserID: UUID, to survivor: Folder) throws {
        try moveShareRules(fromTag: loserID, to: survivor)
        var index = try tagIndex()
        index[loserID] = nil
        index[survivor.id] = survivor
        for r in try context.fetch(FetchDescriptor<Recording>()) where r.hasTag(loserID) || r.folder?.id == loserID {
            if let ids = r.tagIDs {
                var next = Set(ids)
                next.remove(loserID)
                next.insert(survivor.id)
                writeTags(next, to: r, index: index, preferredPrimary: r.folder?.id == loserID ? survivor.id : nil)
            } else {
                r.folder = survivor
            }
        }
        for p in try voices(withTag: loserID) {
            var next = p.tagIDSet
            next.remove(loserID)
            next.insert(survivor.id)
            writeVoiceTags(next, to: p)
        }
        // V13 (`tag-sections.md`): sections follow the merge, and the survivor keeps its own description, else takes
        // the loser's.
        try swapSectionTag(loserID, for: survivor.id)
        if survivor.storedDescription == nil, let loser = try? folder(loserID), let d = loser.storedDescription {
            survivor.storedDescription = d
        }
    }

    /// The primary-tag rule of `writeTags`, pure.
    nonisolated static func primaryTagID(preferred: UUID?, current: UUID?, among ids: Set<UUID>,
                                         index: [UUID: Folder]) -> UUID? {
        if let preferred, ids.contains(preferred), index[preferred] != nil { return preferred }
        if let current, ids.contains(current), index[current] != nil { return current }
        return ids.compactMap { index[$0] }.sorted(by: Folder.olderFirst).first?.id
    }
}
