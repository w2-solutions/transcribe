import Foundation
import SwiftData
import TranscribeCore

// Accessors for the fields the redesign adds to schema V11 (`schema-v11.md`): spaces, Discard Voice, a person you share
// with joined to their voice. Read and write the fields through these, never raw: each keeps a written value that means
// "none" distinct from nil ("never written"), because sync never sends a nil added field (`SyncSchema.addedFields`),
// so a clear has to be a value to reach the other devices. Feature logic (filing, creating spaces, discarding) lives in
// the feature's own store file; these only read and write one row.

public extension TranscribeSchemaV13.Folder {
    /// What the tag is: `kindRaw` read as `TagKind`; nil and values this build does not know read as `.tag`. Setting
    /// writes the raw value (never nil), and writes nothing when it is already that value.
    var kind: TagKind {
        get { kindRaw.flatMap(TagKind.init(rawValue:)) ?? .tag }
        set { if kindRaw != newValue.rawValue { kindRaw = newValue.rawValue } }
    }

    /// Whether this tag is a space.
    var isSpace: Bool { kind == .space }

    /// The space's rules: `spaceRulesData` decoded, the defaults when nil or unreadable. Setting stores
    /// `SpaceRules.encoded()` (always a value, the defaults included), and writes nothing when the bytes are the same.
    var spaceRules: SpaceRules {
        get { SpaceRules.decode(spaceRulesData) }
        set {
            let data = newValue.encoded()
            if spaceRulesData != data { spaceRulesData = data }
        }
    }
}

public extension TranscribeSchemaV13.Recording {
    /// The user chose this recording's space (or chose no space): filing never changes it.
    var isSpaceSetByHand: Bool { spaceSetByHand ?? false }

    /// Puts the recording in `space` (a space's `Folder.id`; nil = in no space), by the user (`byHand`) or by filing.
    /// Always writes `spaceSetByHand` too, so the `space` group is written and a recording taken out of its space
    /// syncs as a clear. Writes nothing that is already so. Filing must check `isSpaceSetByHand` first.
    func setSpace(_ space: UUID?, byHand: Bool) {
        if spaceID != space { spaceID = space }
        if spaceSetByHand != byHand { spaceSetByHand = byHand }
    }
}

public extension TranscribeSchemaV13.RecordingSpeaker {
    /// `discardedAt` of a discard that was undone: a value at 1970, so the undo syncs (a nil is never sent).
    nonisolated static let discardUndone = Date(timeIntervalSince1970: 0)

    /// Discard Voice is in force: discarded, not undone, and the voice has no name. Only a voice without a name is
    /// discarded (`discardSpeaker`), and naming one undoes its discard, so a name beside a discard comes only from two
    /// devices meeting in sync (one discarded while the other named it: the `discard` and `label` groups merge apart).
    /// The name wins there, so a named person is never left out of filing, sharing or the lists as discarded.
    var isDiscarded: Bool {
        guard let at = discardedAt, at > Self.discardUndone else { return false }
        return !hasName
    }

    /// Discards the voice at `date` (keeps "Speaker N", learns nothing, never asks again).
    func markDiscarded(at date: Date) {
        if discardedAt != date { discardedAt = date }
    }

    /// Undoes a discard: writes `discardUndone`. A voice never discarded is left nil.
    func undoDiscard() {
        guard discardedAt != nil, discardedAt != Self.discardUndone else { return }
        discardedAt = Self.discardUndone
    }
}

public extension TranscribeSchemaV13.SharePerson {
    /// `voiceProfileID` of a person whose link to a voice was removed: all zeros (`SyncSchema.clearedID`), a value so
    /// the unlink syncs (a nil is never sent). Names no voice.
    nonisolated static let unlinkedVoice = SyncSchema.clearedID

    /// The saved voice this person is joined to, or nil. Setting nil on a person that was linked writes
    /// `unlinkedVoice`; on one never linked it stays nil. Writes nothing that is already so.
    var linkedVoiceProfileID: UUID? {
        get {
            guard let id = voiceProfileID, id != Self.unlinkedVoice else { return nil }
            return id
        }
        set {
            let stored: UUID? = newValue ?? (voiceProfileID == nil ? nil : Self.unlinkedVoice)
            if voiceProfileID != stored { voiceProfileID = stored }
        }
    }
}

// MARK: - V13 (`tag-sections.md`): sections and tag descriptions

public extension TranscribeSchemaV13.Recording {
    /// The recording's sections: `sectionsData` decoded (none when nil or unreadable). Setting stores
    /// `RecordingSections.encoded()` (always a value, so removing the last section syncs), and writes nothing when the
    /// bytes are the same.
    var sections: RecordingSections {
        get { RecordingSections.decode(sectionsData) }
        set {
            let data = newValue.encoded()
            if sectionsData != data { sectionsData = data }
        }
    }
}

public extension TranscribeSchemaV13.Folder {
    /// The tag's description as stored, a cleared one (empty text) included; nil = never written.
    var storedDescription: TagDescription? {
        get { TagDescription.decode(descriptionData) }
        set {
            let data = newValue?.encoded()
            if descriptionData != data, let data { descriptionData = data }
        }
    }

    /// The description to show and to give the models: nil when none or cleared.
    var tagDescription: String? {
        guard let d = storedDescription, !d.isEmpty else { return nil }
        return d.text
    }
}

public extension TranscribeSchemaV13.Recording {
    /// The recording's own tags and every section's (V13): what a tag filter matches.
    var tagIDSetWithSections: Set<UUID> {
        guard sectionsData != nil else { return tagIDSet }
        return tagIDSet.union(sections.allTagIDs)
    }

    /// Whether the recording or one of its sections carries `id`.
    func hasTagHereOrInASection(_ id: UUID) -> Bool {
        hasTag(id) || (sectionsData != nil && sections.allTagIDs.contains(id))
    }

    /// Where to open the recording for a tag filter: the first section carrying one of `tagIDs` when the recording itself
    /// carries none of them; nil = from the top.
    func openingSectionStart(forTags tagIDs: Set<UUID>) -> Double? {
        guard !tagIDs.isEmpty, tagIDs.isDisjoint(with: tagIDSet), sectionsData != nil else { return nil }
        return sections.sections.first { !Set($0.tagIDs).isDisjoint(with: tagIDs) }?.start
    }
}
