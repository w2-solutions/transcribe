import Foundation
import SwiftData
import TranscribeCore

/// Tags on saved voices (schema V11, `voice-tags.md`): the same `Folder` tags recordings use, so renaming, deleting and
/// merging a tag reach voices too (`removeTagEverywhere`, `retag`). Every method is one transaction with at most one
/// save. A voice's list is `VoiceProfile.tagIDs`, sorted by `uuidString`; nil (never written) reads as no tags, and the
/// last tag removed leaves `[]`, a real "no tags" that syncs. Ids of tags that have not arrived here are kept and
/// skipped when shown, as in a recording's list. Tags never affect who is recognised, suggested or auto-labelled.
public extension LibraryStore {
    /// See `LibraryStoring.setVoiceTags(profileID:tagIDs:)`.
    func setVoiceTags(profileID: UUID, tagIDs: Set<UUID>) throws {
        let p = try profile(profileID)
        let index = try tagIndex()
        let current = p.tagIDSet
        for id in tagIDs where !current.contains(id) && index[id] == nil { throw StoreError.notFound("tag \(id)") }
        let pending = current.filter { index[$0] == nil }
        if changeVoiceTags(of: p, to: tagIDs.union(pending)) { try context.save() }
    }

    /// See `LibraryStoring.addTag(_:toVoice:)`.
    func addTag(_ tagID: UUID, toVoice profileID: UUID) throws {
        let p = try profile(profileID)
        guard try tagIndex()[tagID] != nil else { throw StoreError.notFound("tag \(tagID)") }
        if changeVoiceTags(of: p, to: p.tagIDSet.union([tagID])) { try context.save() }
    }

    /// See `LibraryStoring.removeTag(_:fromVoice:)`.
    func removeTag(_ tagID: UUID, fromVoice profileID: UUID) throws {
        let p = try profile(profileID)
        if changeVoiceTags(of: p, to: p.tagIDSet.subtracting([tagID])) { try context.save() }
    }

    /// See `LibraryStoring.addTag(named:emoji:toVoice:)`.
    @discardableResult
    func addTag(named name: String, emoji: String?, toVoice profileID: UUID) throws -> UUID {
        let full = try Self.validTagName(name, emoji: emoji)
        // V11: a space's name is refused, never reused as a tag (`spaces.md`).
        if try existingSpace(named: full, excluding: nil) != nil { throw StoreError.invalidName }
        let p = try profile(profileID)
        var inserted = false
        let tag: Folder
        if let existing = try existingTag(named: full) {
            tag = existing
        } else {
            tag = Folder(name: full, createdAt: clock.now)
            context.insert(tag)
            inserted = true
        }
        let changed = changeVoiceTags(of: p, to: p.tagIDSet.union([tag.id]))
        if changed || inserted { try context.save() }
        return tag.id
    }
}

extension LibraryStore {
    /// Gives the voice the tag set `next` when it differs from what it has now, and notes the ids with no tag here in
    /// its sync row, so they resolve or expire as fetched ones do (`RemoteApplier.finishFetch`). A voice whose tags
    /// were never written keeps nil when `next` is empty. Returns whether anything changed; does not save.
    @discardableResult
    func changeVoiceTags(of p: VoiceProfile, to next: Set<UUID>) -> Bool {
        guard next != p.tagIDSet else { return false }
        writeVoiceTags(next, to: p)
        if let row = syncRow(ofProfile: p) {
            var links = row.unresolvedLinks
            noteMissingTags(of: p, unresolved: &links)
            if links != row.unresolvedLinks {
                row.unresolvedLinks = links
                row.updatedAt = clock.now   // the missing ids' lifetime starts now
            }
        }
        return true
    }

    /// Writes `ids` as the voice's tags, sorted by `uuidString` (the same list on every device whatever order they
    /// were added in). Does not save.
    func writeVoiceTags(_ ids: Set<UUID>, to p: VoiceProfile) {
        let sorted = ids.sorted { $0.uuidString < $1.uuidString }
        if p.tagIDs != sorted { p.tagIDs = sorted }
    }

    /// The voice's sync row, when sync has seen it.
    func syncRow(ofProfile p: VoiceProfile) -> SyncRecordState? {
        let name = SyncRecordID(type: .profile, entityID: p.id).recordName
        return try? context.fetch(FetchDescriptor<SyncRecordState>(predicate: #Predicate { $0.recordName == name })).first
    }

    /// A tag delete arrived from another device. When an older tag of the same name is here, that device merged the two
    /// (the same-name repair; in a fetch the survivor is applied before the delete), so voices move onto it, as `retag`
    /// does. A build before V11 merges recordings only and never sends a voice's new list. Does not save.
    func settleVoiceTags(ofRemovedTag tag: Folder) throws {
        guard let survivor = try sameNameSurvivor(of: tag) else { return }
        for p in try voices(withTag: tag.id) {
            writeVoiceTags(p.tagIDSet.subtracting([tag.id]).union([survivor.id]), to: p)
        }
    }

    /// Every saved voice that carries the tag. Does not save.
    func voices(withTag id: UUID) throws -> [VoiceProfile] {
        try context.fetch(FetchDescriptor<VoiceProfile>()).filter { $0.hasTag(id) }
    }
}
