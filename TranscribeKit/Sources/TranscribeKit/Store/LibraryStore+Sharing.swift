import Foundation
import SwiftData
import TranscribeCore

/// One share rule as it counts here: its person exists, its level and kind are known, and its target exists here (a
/// recording or a live tag, by id). Rules that do not resolve are inactive: kept, synced as they are, never cleared on
/// the server (`sharing.md` "Plain ids, never links").
public struct ActiveShareRule: Hashable, Sendable {
    public let id: UUID
    public let personID: UUID
    public let target: ShareTarget
    public let level: ShareLevel
}

/// People, share rules and received summaries (schema V9, `sharing.md`). Every method is one transaction with at most
/// one save, like the rest of the store. Rules name their person and target by plain id; deleting a person, a recording
/// or a tag deletes its rules in the same save (`deletePerson`, `delete(id:)`, `deleteTag(id:)`), and a tag merge moves
/// them (`retag`).
public extension LibraryStore {
    /// The longest person label or sender name the store accepts, after trimming.
    nonisolated static let maxShareNameLength = 40

    // MARK: People

    /// Every person, oldest first (then by id), so lists draw in the same order on every device.
    func people() throws -> [SharePerson] {
        try context.fetch(FetchDescriptor<SharePerson>()).sorted {
            let a = SyncMillis.millis($0.createdAt), b = SyncMillis.millis($1.createdAt)
            return a != b ? a < b : $0.id.uuidString < $1.id.uuidString
        }
    }

    func person(_ id: UUID) throws -> SharePerson {
        guard let p = try context.fetch(FetchDescriptor<SharePerson>(predicate: #Predicate { $0.id == id })).first else {
            throw StoreError.notFound("person \(id)")
        }
        return p
    }

    /// Adds a person: `label` is the name only the owner sees, `senderName` the owner's name as that person sees it.
    /// Both are trimmed, made one line, and must be 1 to `maxShareNameLength` characters (`StoreError.invalidName`).
    @discardableResult
    func createPerson(label: String, senderName: String) throws -> UUID {
        let label = try Self.validShareName(label), sender = try Self.validShareName(senderName)
        let p = SharePerson(label: label, senderName: sender, createdAt: clock.now)
        context.insert(p)
        try context.save()
        return p.id
    }

    func renamePerson(id: UUID, label: String) throws {
        let p = try person(id)
        let label = try Self.validShareName(label)
        guard p.label != label else { return }
        p.label = label
        try context.save()
    }

    func setSenderName(personID: UUID, _ name: String) throws {
        let p = try person(personID)
        let name = try Self.validShareName(name)
        guard p.senderName != name else { return }
        p.senderName = name
        try context.save()
    }

    /// Deletes the person and every rule that names them, in one save.
    func deletePerson(id: UUID) throws {
        let p = try person(id)
        for r in try shareRules() where r.personID == id { context.delete(r) }
        context.delete(p)
        try context.save()
    }

    // MARK: Rules

    /// Every rule, active or not, oldest first (then by id).
    func shareRules() throws -> [ShareRule] {
        try context.fetch(FetchDescriptor<ShareRule>()).sorted {
            let a = SyncMillis.millis($0.createdAt), b = SyncMillis.millis($1.createdAt)
            return a != b ? a < b : $0.id.uuidString < $1.id.uuidString
        }
    }

    /// The rules that count here (`ActiveShareRule`), oldest first. Duplicates stay apart: the highest level of a
    /// (person, target) wins where they are read.
    func activeShareRules() throws -> [ActiveShareRule] {
        let people = Set(try context.fetch(FetchDescriptor<SharePerson>()).map(\.id))
        let tags = try tagIndex()
        var ids = FetchDescriptor<Recording>()
        ids.propertiesToFetch = [\.id]
        let recordings = Set(try context.fetch(ids).map(\.id))
        return try shareRules().compactMap { rule in
            guard people.contains(rule.personID), let level = rule.level,
                  let target = resolvedTarget(of: rule, tags: tags) else { return nil }
            if case .recording(let id) = target, !recordings.contains(id) { return nil }
            return ActiveShareRule(id: rule.id, personID: rule.personID, target: target, level: level)
        }
    }

    /// Shares `target` with the person at `level`, or stops sharing it with them (nil). Duplicate rules for the pair
    /// (two devices shared it at once) all take the level; nil deletes every one of them. A new rule gets a random id
    /// and, for a tag, the tag's `nameKey`. Throws `notFound` for a missing person, recording or tag.
    func setShare(personID: UUID, target: ShareTarget, level: ShareLevel?) throws {
        _ = try person(personID)
        let tags = try tagIndex()
        var tagNameKey: String?
        switch target {
        case .recording(let id): _ = try recording(id)
        case .tag(let id):
            guard let tag = tags[id] else { throw StoreError.notFound("tag \(id)") }
            tagNameKey = Folder.nameKey(tag.name)
        }
        let existing = try shareRules().filter { $0.personID == personID && resolvedTarget(of: $0, tags: tags) == target }
        guard let level else {
            guard !existing.isEmpty else { return }
            for r in existing { context.delete(r) }
            try context.save()
            return
        }
        if existing.isEmpty {
            context.insert(ShareRule(personID: personID, targetKindRaw: target.kind.rawValue, targetID: target.id,
                                     tagNameKey: tagNameKey, levelRaw: level.rawValue, createdAt: clock.now))
            try context.save()
            return
        }
        var changed = false
        for r in existing where r.levelRaw != level.rawValue {
            r.levelRaw = level.rawValue
            changed = true
        }
        if changed { try context.save() }
    }

    /// The level each person gets `recordingID` at: the highest of their active rules whose target is the recording or
    /// one of its tags. Empty for a recording that is not ready (only ready recordings are shared) or does not exist.
    func effectiveShares(recordingID: UUID) throws -> [UUID: ShareLevel] {
        guard let r = try? recording(recordingID), r.stage == .ready else { return [:] }
        let tags = r.tagIDSet
        var out: [UUID: ShareLevel] = [:]
        for rule in try activeShareRules() {
            switch rule.target {
            case .recording(let id): guard id == recordingID else { continue }
            case .tag(let id): guard tags.contains(id) else { continue }
            }
            out[rule.personID] = max(out[rule.personID] ?? rule.level, rule.level)
        }
        return out
    }

    // MARK: Received summaries

    /// The recipient's own summary of the owner's recording, if one is here.
    func receivedSummary(ownerKey: String, recordingID: UUID) throws -> ReceivedSummary? {
        let id = ReceivedSummaryID.id(ownerKey: ownerKey, recordingID: recordingID)
        return try context.fetch(FetchDescriptor<ReceivedSummary>(predicate: #Predicate { $0.id == id })).first
    }

    /// The received summary of (owner, recording) was removed and a new one must wait (`sharing.md` rule 1): its `rsm.`
    /// state row is a pending or parked delete (the delete is queued, and the derived id makes a new summary the
    /// deleted record, so the delete would go after it), or sync is paused for the mass-delete breaker while the row
    /// still knows the server (system fields or a base) with no summary here (the held delete is the user's to confirm
    /// or restore, and a restore takes the server's copy over a new one; the pause shows in Settings).
    ///
    /// A delete not marked yet in any other state never refuses (review 2026-12-04): the change detector flushes a
    /// second after the save while sync runs, and marks nothing while sync is off or paused for an account change,
    /// which can last for good. A summary written over it is an edit of the old record (the row keeps its system
    /// fields), and a late delete or an `unknownItem` never removes such a summary (`RemoteApplier.applyDeletion`).
    func receivedSummaryDeletePending(ownerKey: String, recordingID: UUID) -> Bool {
        let id = ReceivedSummaryID.id(ownerKey: ownerKey, recordingID: recordingID)
        let name = SyncRecordID(type: .receivedSummary, entityID: id).recordName
        guard let row = try? context.fetch(FetchDescriptor<SyncRecordState>(predicate: #Predicate { $0.recordName == name })).first
        else { return false }
        if row.pending == .delete || row.pending == .parkedDelete { return true }
        guard !row.isFresh, SyncCoordinator.accountRow(context, create: false)?.pausedReason == .massDelete else { return false }
        var d = FetchDescriptor<ReceivedSummary>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return ((try? context.fetchCount(d)) ?? 0) == 0
    }

    /// Writes the recipient's own summary of (owner, recording), a compare-and-set as `writeSummary`: nothing is written
    /// and false is returned when the stored bytes are not `expected` (one arrived by sync while the model ran), or
    /// while an earlier one's delete must go first (`receivedSummaryDeletePending`). The bytes are the limited JSON
    /// (`RecordingSummary.encode`).
    @discardableResult
    func writeReceivedSummary(_ summary: RecordingSummary, ownerKey: String, recordingID: UUID, expected: Data?) throws -> Bool {
        guard !receivedSummaryDeletePending(ownerKey: ownerKey, recordingID: recordingID) else { return false }
        let existing = try receivedSummary(ownerKey: ownerKey, recordingID: recordingID)
        guard existing?.summaryData == expected else { return false }
        let data = try summary.encode()
        if let existing {
            guard existing.summaryData != data else { return true }
            existing.summaryData = data
            existing.madeAt = clock.now
        } else {
            context.insert(ReceivedSummary(id: ReceivedSummaryID.id(ownerKey: ownerKey, recordingID: recordingID),
                                           ownerKey: ownerKey, recordingID: recordingID, summaryData: data, madeAt: clock.now))
        }
        try context.save()
        return true
    }

    /// Deletes the recipient's own summary of (owner, recording), as when its last copy is withdrawn. Nothing to do
    /// when there is none.
    func deleteReceivedSummary(ownerKey: String, recordingID: UUID) throws {
        guard let r = try receivedSummary(ownerKey: ownerKey, recordingID: recordingID) else { return }
        context.delete(r)
        try context.save()
    }
}

extension LibraryStore {
    /// A person label or sender name as stored: line breaks and space runs made one space, trimmed, 1 to
    /// `maxShareNameLength` characters.
    nonisolated static func validShareName(_ name: String) throws -> String {
        let flat = name.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard !flat.isEmpty, flat.count <= maxShareNameLength else { throw StoreError.invalidName }
        return flat
    }

    /// What `rule` shares: its target when the tag is here (by id), or a recording (not looked up here); nil for a tag
    /// that is not here, or a kind this build does not know. There is no fallback by `tagNameKey` (review 2026-12-04):
    /// a merge is settled when the loser's delete arrives (`settleShareRules(ofRemovedTag:)`), and a later match by
    /// name would let a tag renamed or made with the name of a deleted tag share what the user never chose.
    func resolvedTarget(of rule: ShareRule, tags: [UUID: Folder]) -> ShareTarget? {
        guard let target = rule.target else { return nil }
        guard case .tag(let id) = target else { return target }
        return tags[id] != nil ? target : nil
    }

    /// A tag deleted on another device (`remoteDelete`, before the tag goes) whose rules are still here. That device
    /// deleted no rule with it: it was a same-name merge by a build that knows no rules, or the rules had not reached
    /// it. Decided now, while what was here when the delete arrived is known:
    ///
    /// - a live tag of the same name (`Folder.nameKey`), older than the deleted one, is the merge survivor (the
    ///   same-name repair keeps the oldest, and in a fetch the survivor is applied before the delete): the rules move
    ///   onto it, as `retag` does;
    /// - otherwise the tag was really deleted, and its rules are deleted too, as `deleteTag` does. A tag renamed or
    ///   made with that name later finds no rule to bring back. When this device has not received the survivor yet,
    ///   the share stops (a share lost, never one made).
    ///
    /// Every device holding the rules makes the same decision from the same tags. Does not save.
    func settleShareRules(ofRemovedTag tag: Folder) throws {
        let kind = ShareTarget.Kind.tag.rawValue, id = tag.id
        let rules = try shareRules().filter { $0.targetKindRaw == kind && $0.targetID == id }
        guard !rules.isEmpty else { return }
        let key = Folder.nameKey(tag.name)
        let survivor = try tagIndex().values
            .filter { $0.id != id && !$0.isDeleted && Folder.nameKey($0.name) == key && Folder.olderFirst($0, tag) }
            .sorted(by: Folder.olderFirst).first
        if let survivor {
            try moveShareRules(fromTag: id, to: survivor)
        } else {
            for r in rules { context.delete(r) }
        }
    }

    /// Deletes every rule whose target is `target` (by id). Does not save.
    func deleteShareRules(for target: ShareTarget) throws {
        let tags = try tagIndex()
        for r in try shareRules() where resolvedTarget(of: r, tags: tags) == target { context.delete(r) }
    }

    /// Moves the rules of tag `loserID` onto `survivor` (a merge): target and name key. A person with rules on both now
    /// has both, so their effective level is the higher. Does not save.
    func moveShareRules(fromTag loserID: UUID, to survivor: Folder) throws {
        let key = Folder.nameKey(survivor.name)
        for r in try shareRules() where r.targetKindRaw == ShareTarget.Kind.tag.rawValue && r.targetID == loserID {
            r.targetID = survivor.id
            if r.tagNameKey != key { r.tagNameKey = key }
        }
    }

    /// Writes a tag's current `nameKey` into its rules (a rename). Does not save.
    func refreshShareRuleKeys(of tag: Folder) throws {
        let key = Folder.nameKey(tag.name)
        for r in try shareRules() where r.targetKindRaw == ShareTarget.Kind.tag.rawValue && r.targetID == tag.id
            && r.tagNameKey != key {
            r.tagNameKey = key
        }
    }

    /// The repair after a fetch (`InvariantRepair`): a tag rule whose tag is here takes its current name key. A rule
    /// whose tag is gone is left as it is (inactive). Every device computes the same values. Returns whether anything
    /// changed; does not save.
    func repairShareRules() throws -> Bool {
        let tags = try tagIndex()
        var changed = false
        for r in try shareRules() where r.targetKindRaw == ShareTarget.Kind.tag.rawValue {
            guard let tag = tags[r.targetID] else { continue }
            let key = Folder.nameKey(tag.name)
            if r.tagNameKey != key { r.tagNameKey = key; changed = true }
        }
        return changed
    }
}
