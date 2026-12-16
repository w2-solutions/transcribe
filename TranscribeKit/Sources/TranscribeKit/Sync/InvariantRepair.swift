import Foundation
import SwiftData
import TranscribeCore

/// Deterministic repairs after a fetch (§8.4 flow 4, decision D14). Every write is ordinary local data, so it syncs
/// like a user edit, and every device computes the same result from the same data (dates compare at millisecond
/// precision, the precision that syncs, and ties go to the smallest `uuidString`).
@MainActor
enum InvariantRepair {
    struct Result: Equatable {
        /// Saved voices that share a name (case-insensitively): the duplicate banner's names. Never merged here.
        var duplicateNames: [String] = []
        var changed = false
    }

    static func run(_ store: LibraryStore, touchedRecordings: Set<UUID>) throws -> Result {
        let context = store.context
        var result = Result()

        // 1. At most one "me": the oldest keeps it.
        let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
        let mes = profiles.filter(\.isMe).sorted(by: older)
        for p in mes.dropFirst() {
            p.isMe = false
            result.changed = true
        }

        // 2. Folders (tags) of the same kind whose names match case-insensitively merge into the oldest. Every
        //    recording's tag list swaps the loser for the survivor, and its primary tag follows (`LibraryStore.retag`,
        //    which a rename onto a taken name uses too), so lists written on any device reach the same result; voices'
        //    lists and share rules move too. A space and an ordinary tag of the same name (V11, `spaces.md`) never
        //    merge: they are different things, and merging would turn a space into a tag or the other way round.
        //    Two spaces of the same name (made on two devices at once) merge like tags, and also: every recording in
        //    the loser moves to the survivor (`retag` never touches `spaceID`), keeping whether it was set by hand,
        //    and the survivor takes both spaces' rules (`mergedSpaceRules`).
        let folders = try context.fetch(FetchDescriptor<Folder>())
        let byName = Dictionary(grouping: folders) { mergeKey($0) }
        var spaceMoves: [UUID: UUID] = [:]   // loser space id → survivor space id
        for (_, group) in byName where group.count > 1 {
            let sorted = group.sorted(by: older)
            let survivor = sorted[0]
            if survivor.isSpace {
                let rules = mergedSpaceRules(sorted.map(\.spaceRules))
                if survivor.spaceRules != rules { survivor.spaceRules = rules }
            }
            for loser in sorted.dropFirst() {
                try store.retag(from: loser.id, to: survivor)
                for r in Array(loser.recordings) { r.folder = survivor }
                if survivor.isSpace { spaceMoves[loser.id] = survivor.id }
                context.delete(loser)
                result.changed = true
            }
        }
        if !spaceMoves.isEmpty {
            for r in try context.fetch(FetchDescriptor<Recording>()) {
                guard let from = r.spaceID, let to = spaceMoves[from] else { continue }
                r.setSpace(to, byHand: r.isSpaceSetByHand)
            }
        }

        // 2b. Share rules (V9): a tag rule takes its tag's current name key. (A rule whose tag another device deleted
        //     was settled when that delete arrived, `LibraryStore.settleShareRules(ofRemovedTag:)`.)
        if try store.repairShareRules() { result.changed = true }

        // 3. Search text for recordings whose transcript, title or speaker names changed.
        if !touchedRecordings.isEmpty {
            let ids = Array(touchedRecordings)
            for r in try context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { ids.contains($0.id) })) {
                store.rebuildSearchText(r)
            }
        }

        // 4. Duplicate voice names: reported, never merged (two people can share a name).
        var seen: [String: [VoiceProfile]] = [:]
        for p in profiles where !p.isDeleted { seen[folderKey(p.name), default: []].append(p) }
        result.duplicateNames = seen.values.filter { $0.count > 1 }
            .map { $0.sorted(by: older)[0].name }
            .sorted()
        return result
    }

    static func folderKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The key folders merge by: the kind (a space never merges with an ordinary tag) and `folderKey` of the name.
    static func mergeKey(_ folder: Folder) -> String {
        folder.kind.rawValue + "|" + folderKey(folder.name)
    }

    /// The rules of spaces merged into one: every device either listed (`filingDeviceIDs`, unioned; `encoded()` sorts
    /// them), and Claude reads the merged space only when it could read every one of them (a switch turned off stays
    /// off). The same on every device, whatever the order.
    static func mergedSpaceRules(_ rules: [SpaceRules]) -> SpaceRules {
        SpaceRules(filingDeviceIDs: Array(Set(rules.flatMap(\.filingDeviceIDs))).sorted(),
                   claudeCanRead: rules.allSatisfy(\.claudeCanRead))
    }

    static func older(_ a: VoiceProfile, _ b: VoiceProfile) -> Bool {
        older(SyncValue.millis(a.createdAt), a.id, SyncValue.millis(b.createdAt), b.id)
    }

    static func older(_ a: Folder, _ b: Folder) -> Bool {
        older(SyncValue.millis(a.createdAt), a.id, SyncValue.millis(b.createdAt), b.id)
    }

    private static func older(_ ma: Int64, _ ia: UUID, _ mb: Int64, _ ib: UUID) -> Bool {
        ma != mb ? ma < mb : ia.uuidString < ib.uuidString
    }
}
