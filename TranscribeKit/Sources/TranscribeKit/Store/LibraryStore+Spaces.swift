import Foundation
import SwiftData
import TranscribeCore

// Spaces in the store (redesign of 2026-12-16, `spaces.md` "Store API"; tranche 1.3): create, rename, reorder and
// delete a space (its recordings and people stay), set a recording's space, the people in a space and its rules. A
// space is a `Folder` of kind space (V11, `schema-v11.md`). Every method is one transaction with at most one save, and
// none when nothing changed, like the tag methods: the change detector finds the changed `Folder`, `Recording` and
// `VoiceProfile` rows from the save and queues them for sync (`ChangeDetector`), so nothing here queues by hand.
// Nothing deletes a recording, a voice or audio. The requirements are in `LibraryStoring` ("Spaces").
public extension LibraryStore {
    /// See `LibraryStoring.createSpace(name:)`. The name follows the tag rules (`Spaces.checkName`); a tag's or another
    /// space's name is refused (`StoreError.invalidName`), never reused. The space goes last (`spaceOrder` = the
    /// highest order + 1, 0 for the first) with the default rules (`spaceRulesData` nil).
    @discardableResult
    func createSpace(name: String) throws -> UUID {
        let folders = try context.fetch(FetchDescriptor<Folder>())
        guard let stored = Spaces.checkName(name, among: folders).name else { throw StoreError.invalidName }
        let space = Folder(name: stored, createdAt: clock.now)
        space.kind = .space
        space.spaceOrder = (folders.filter(\.isSpace).compactMap(\.spaceOrder).max() ?? -1) + 1
        context.insert(space)
        try context.save()
        return space.id
    }

    /// See `LibraryStoring.renameSpace(id:name:)`. A name another tag or space has is refused (never a merge, unlike a
    /// tag rename); the same name in another case is a rename. Share rules on the space take its new name key.
    func renameSpace(id: UUID, name: String) throws {
        let space = try spaceFolder(id)
        let check = Spaces.checkName(name, among: try context.fetch(FetchDescriptor<Folder>()), excluding: id)
        guard let stored = check.name else { throw StoreError.invalidName }
        guard space.name != stored else { return }
        space.name = stored
        try refreshShareRuleKeys(of: space)   // V9: rules follow the name, as a tag's do
        try context.save()
    }

    /// See `LibraryStoring.reorderSpaces(_:)`. Every space gets `spaceOrder` 0, 1, 2…: those listed in `ids` first, in
    /// that order (ids that name no space, a tag included, and repeats are skipped), then any space not listed, in
    /// its current order (one that arrived from another device while the list was open stays). Writes only the
    /// orders that change.
    func reorderSpaces(_ ids: [UUID]) throws {
        let current = Spaces.ordered(try context.fetch(FetchDescriptor<Folder>()))
        let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<UUID>(), next: [Folder] = []
        for id in ids { if let space = byID[id], seen.insert(id).inserted { next.append(space) } }
        next += current.filter { !seen.contains($0.id) }
        var changed = false
        for (order, space) in next.enumerated() where space.spaceOrder != order {
            space.spaceOrder = order
            changed = true
        }
        if changed { try context.save() }
    }

    /// See `LibraryStoring.deleteSpace(id:)`. In one save: the share rules on the space are deleted (the caller confirms
    /// first, as for a tag); every recording in it is put in no space with `spaceSetByHand` false, so a later naming
    /// may file it again; the id leaves every voice's `tagIDs` (and any recording's tag list, which should never hold
    /// it); then the `Folder` goes. No recording, voice or audio is deleted. Another device that holds the space only
    /// strips it from voices when the delete arrives (`removeTagEverywhere`); its recordings' cleared spaces arrive as
    /// recording edits from this device, and until then a `spaceID` naming no space reads as no space.
    func deleteSpace(id: UUID) throws {
        let space = try spaceFolder(id)
        try deleteShareRules(for: .tag(id))
        for r in try context.fetch(FetchDescriptor<Recording>()) where r.spaceID == id {
            r.setSpace(nil, byHand: false)
        }
        try removeTagEverywhere(id)
        context.delete(space)
        try context.save()
    }

    /// See `LibraryStoring.setSpace(_:for:byHand:)`. `spaceID` must name a space here (`StoreError.notFound`
    /// otherwise; nil is no space). By the user (`byHand`) it always applies and marks the recording as set by hand.
    /// By filing (`byHand` false) it never changes a recording whose space was set by hand: decision 2 ("a space set
    /// by hand is never changed by filing"), kept here as well as in `SpaceFiling`. Saves only when something changed.
    func setSpace(_ spaceID: UUID?, for recordingID: UUID, byHand: Bool) throws {
        let r = try recording(recordingID)
        if let spaceID { _ = try spaceFolder(spaceID) }
        if !byHand && r.isSpaceSetByHand { return }
        guard r.spaceID != spaceID || r.spaceSetByHand != byHand else { return }
        r.setSpace(spaceID, byHand: byHand)
        try context.save()
    }

    /// See `LibraryStoring.setPeople(_:inSpace:)`. Afterwards exactly `profileIDs` carry the space in their `tagIDs`:
    /// the others lose it, and each voice keeps its other tags and spaces. Every id must name a saved voice here
    /// (`StoreError.notFound`, before anything is written). The user's own voice can be in a space (filing ignores
    /// it). Never changes matching.
    func setPeople(_ profileIDs: Set<UUID>, inSpace spaceID: UUID) throws {
        _ = try spaceFolder(spaceID)
        let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
        let here = Set(profiles.map(\.id))
        if let missing = profileIDs.first(where: { !here.contains($0) }) { throw StoreError.notFound("profile \(missing)") }
        var changed = false
        for p in profiles {
            let wanted = profileIDs.contains(p.id)
            guard wanted != p.hasTag(spaceID) else { continue }
            let next = wanted ? p.tagIDSet.union([spaceID]) : p.tagIDSet.subtracting([spaceID])
            changed = changeVoiceTags(of: p, to: next) || changed
        }
        if changed { try context.save() }
    }

    /// See `LibraryStoring.setRules(_:forSpace:)`. Stores `SpaceRules.encoded()` (`Folder.spaceRules`). Rules equal to
    /// what the space reads now (device ids compared as stored: sorted, without repeats) write nothing (so the defaults on a space never given rules leave `spaceRulesData`
    /// nil).
    func setRules(_ rules: SpaceRules, forSpace spaceID: UUID) throws {
        let space = try spaceFolder(spaceID)
        guard space.spaceRules != SpaceRules.decode(rules.encoded()) else { return }   // compared as stored (ids sorted)
        space.spaceRules = rules
        try context.save()
    }

    /// See `LibraryStoring.spaces()`: every space here in switcher order (`Spaces.ordered`).
    func spaces() throws -> [Tag] {
        Spaces.ordered(try context.fetch(FetchDescriptor<Folder>()))
    }

    /// See `LibraryStoring.spaceCounts()`: for every space here, the library recordings whose `spaceID` is it and the
    /// saved voices whose `tagIDs` hold it ("You" included). Every space has an entry, zeros included.
    func spaceCounts() throws -> [UUID: SpaceCounts] {
        var out: [UUID: SpaceCounts] = [:]
        for space in try spaces() { out[space.id] = SpaceCounts() }
        var ids = FetchDescriptor<Recording>()
        ids.propertiesToFetch = [\.id, \.spaceID]
        for r in try context.fetch(ids) {
            if let space = r.spaceID, out[space] != nil { out[space]?.recordings += 1 }
        }
        for p in try context.fetch(FetchDescriptor<VoiceProfile>()) {
            for id in p.tagIDSet where out[id] != nil { out[id]?.people += 1 }
        }
        return out
    }

    /// See `LibraryStoring.noSpaceCount()`: library recordings in no space, counting a `spaceID` that names no space
    /// here (deleted on another device, or not arrived yet) as none, so it and `spaceCounts()` add up to every
    /// recording.
    func noSpaceCount() throws -> Int {
        let spaceIDs = Set(try spaces().map(\.id))
        var ids = FetchDescriptor<Recording>()
        ids.propertiesToFetch = [\.id, \.spaceID]
        return try context.fetch(ids).filter { r in r.spaceID.map { !spaceIDs.contains($0) } ?? true }.count
    }
}

extension LibraryStore {
    /// The space `id` names: a `Folder` of kind space. `StoreError.notFound` for a missing folder or an ordinary tag.
    func spaceFolder(_ id: UUID) throws -> Folder {
        let f = try folder(id)
        guard f.isSpace else { throw StoreError.notFound("space \(id)") }
        return f
    }

    /// A space delete arrived from another device. When an older space of the same name is here, that device merged
    /// the two (the same-name repair, `InvariantRepair`), so this device's recordings in the removed space move to the
    /// survivor, keeping whether they were set by hand, as the repair moves them. Without this, a recording this device
    /// put in the loser (which the merging device never saw) would be left naming a space that is gone. A plain delete
    /// (no survivor) leaves `spaceID` as it is: the deleting device's cleared recordings arrive as edits. Does not save.
    func settleRecordingSpaces(ofRemovedSpace space: Folder) throws {
        guard space.isSpace, let survivor = try sameNameSurvivor(of: space) else { return }
        let id = space.id
        for r in try context.fetch(FetchDescriptor<Recording>()) where r.spaceID == id {
            r.setSpace(survivor.id, byHand: r.isSpaceSetByHand)
        }
    }

    /// The space that `name` names (`Folder.sameTag`, as `existingTag(named:)` matches tags), other than `excluding`;
    /// nil when no space does. For the tag methods, which must refuse a space's name (`spaces.md`: one name space).
    func existingSpace(named name: String, excluding: UUID? = nil) throws -> Folder? {
        try context.fetch(FetchDescriptor<Folder>())
            .filter { $0.isSpace && $0.id != excluding && Folder.sameTag($0.name, name) }
            .sorted(by: Folder.olderFirst).first
    }
}
