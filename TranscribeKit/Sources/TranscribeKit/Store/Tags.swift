import Foundation
import SwiftData
import TranscribeCore

// Tags (schema V6, folders become tags; option B). The `Folder` model is the tag and `Tag` its alias. A recording's
// tags are `tagIDs` when this device has written them, else its legacy `folder`: right after the V5 → V6 upgrade every
// `tagIDs` is nil, so each recording in folder F reads as tagged F without anything being written or synced.
// `Recording.folder` stays as the primary tag, the one folder builds before V6 show.
//
// These accessors extend the current schema's types: a later schema moves them with the other computed accessors.

public extension TranscribeSchemaV12.Folder {
    /// The longest tag title the store accepts, after trimming and without the emoji (every tag text field cuts input
    /// at this length).
    nonisolated static let maxNameLength = 40

    /// The key two tag names are the same tag by: trimmed and lower-cased. It is the rule `InvariantRepair.folderKey`
    /// uses to merge same-name folders after a fetch, so a local de-duplication and a repair always agree
    /// (`TagStoreTests.nameKeyIsTheRepairKey` pins the two together).
    nonisolated static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The key two tags have the same title by, whatever their emoji: the title (`TagName.split`) trimmed and
    /// lower-cased. "💼 Work", "📁 work" and "Work" share "work". Empty for a name that is only an emoji, which never
    /// matches anything by title. Creating a tag, renaming one and the tag picker use it so that typing "work" reuses
    /// "💼 Work" instead of making a second tag; `nameKey` (the sync repair's key) is unchanged.
    nonisolated static func titleKey(_ name: String) -> String {
        TagName.split(name).title.lowercased()
    }

    /// Whether two names are the same tag for the store: the same `nameKey`, or the same non-empty `titleKey`.
    nonisolated static func sameTag(_ a: String, _ b: String) -> Bool {
        if nameKey(a) == nameKey(b) { return true }
        let ta = titleKey(a)
        return !ta.isEmpty && ta == titleKey(b)
    }

    /// Oldest first at millisecond precision (the precision that syncs), then the smallest `uuidString`: the order
    /// `InvariantRepair` picks a same-name survivor by, so every device picks the same tag.
    nonisolated static func olderFirst(_ a: Folder, _ b: Folder) -> Bool {
        let ma = SyncMillis.millis(a.createdAt), mb = SyncMillis.millis(b.createdAt)
        return ma != mb ? ma < mb : a.id.uuidString < b.id.uuidString
    }

    /// Display order: by title, the emoji ignored (`localizedStandardCompare`, so "Tag 2" sorts before "Tag 10" and
    /// case is ignored), then oldest first, then by id, so equal titles still draw in the same order on every device.
    nonisolated static func displayOrder(_ a: Folder, _ b: Folder) -> Bool {
        switch TagName.split(a.name).title.localizedStandardCompare(TagName.split(b.name).title) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return olderFirst(a, b)
        }
    }

    /// The tag's own emoji, the first character of its name ("💼" of "💼 Work"), or nil (redesign round 2, D2).
    var emoji: String? { TagName.split(name).emoji }

    /// The tag's title: its name without the emoji ("Work"). What text fields edit and lists sort by.
    var title: String { TagName.split(name).title }

    /// The emoji the tag draws: its own, else its default (`TagName.defaultEmoji`, by its title and id). Always one.
    var displayEmoji: String { emoji ?? TagName.defaultEmoji(title: title, id: id) }
}

public extension TranscribeSchemaV12.Recording {
    /// The recording's tag ids: `tagIDs` once written on this device, else the legacy folder's id (every recording a
    /// pre-V6 build wrote), else none. Ids of tags that have not arrived, or were deleted, are included; resolving
    /// them (`tags`, `tags(resolvingIn:)`) skips them.
    var effectiveTagIDs: [UUID] {
        if let tagIDs { return tagIDs }
        return folder.map { [$0.id] } ?? []
    }

    /// `effectiveTagIDs` as a set, for filters and counts.
    var tagIDSet: Set<UUID> { Set(effectiveTagIDs) }

    /// Whether the recording carries the tag (written or derived from its folder).
    func hasTag(_ id: UUID) -> Bool { effectiveTagIDs.contains(id) }

    /// The primary tag: the one folder builds before V6 show the recording in. The store keeps it inside the tag set
    /// whenever it writes tags (`LibraryStore.writeTags`).
    var primaryTag: Folder? { folder }

    /// The recording's tags in display order (`Folder.displayOrder`), resolved against `byID`; ids with no tag in
    /// `byID` are skipped. Use this in lists, with one dictionary built from a `@Query` of the tags.
    ///
    /// V11: a space is never one of a recording's tags (its space is `spaceID`), so a space's id in the list is skipped
    /// too. A build before V11 sees spaces as tags and can put one in `tagIDs` (or make it the legacy folder).
    func tags(resolvingIn byID: [UUID: Folder]) -> [Folder] {
        var seen = Set<UUID>()
        return effectiveTagIDs.compactMap { id in seen.insert(id).inserted ? byID[id] : nil }
            .filter { !$0.isSpace }.sorted(by: Folder.displayOrder)
    }

    /// The recording's tags in display order, resolved in its own model context (one fetch of the tags). Ids with no
    /// tag here are skipped. A recording that has no context (deleted) reads its legacy folder only.
    var tags: [Folder] {
        if tagIDs == nil { return folder.flatMap { $0.isSpace ? nil : [$0] } ?? [] }
        guard !effectiveTagIDs.isEmpty else { return [] }
        guard let context = modelContext, let all = try? context.fetch(FetchDescriptor<Folder>()) else { return [] }
        return tags(resolvingIn: Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
    }
}

public extension TranscribeSchemaV12.VoiceProfile {
    /// The voice's tag ids (V11, `voice-tags.md`): `tagIDs`, nil read as none. Ids of tags that have not arrived, or
    /// were deleted, are included; resolving them (`tags(resolvingIn:)`) skips them.
    var tagIDSet: Set<UUID> { Set(tagIDs ?? []) }

    /// Whether the voice carries the tag.
    func hasTag(_ id: UUID) -> Bool { tagIDs?.contains(id) ?? false }

    /// The voice's tags in display order (`Folder.displayOrder`), resolved against `byID`; ids with no tag in `byID`
    /// are skipped. Use this in lists, with one dictionary built from a `@Query` of the tags.
    func tags(resolvingIn byID: [UUID: Folder]) -> [Folder] {
        // V11: a voice's spaces are in `tagIDs` too (`spaces.md`); they are never shown as its tags.
        tagIDSet.compactMap { byID[$0] }.filter { !$0.isSpace }.sorted(by: Folder.displayOrder)
    }
}
