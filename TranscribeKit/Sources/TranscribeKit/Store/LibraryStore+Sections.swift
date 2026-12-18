import Foundation
import SwiftData
import TranscribeCore

/// A recording's sections and a tag's description (schema V13, `tag-sections.md`). One save per call, as the rest of
/// the store; every write goes through `Recording.sections` / `Folder.storedDescription`, which store a value even for
/// "none", so a clear syncs.
public extension LibraryStore {
    @discardableResult
    func addSection(recordingID: UUID, start: Double, title: String) throws -> UUID {
        let r = try recording(recordingID)
        guard start.isFinite, start >= 0, start <= max(r.duration, start) else { throw StoreError.invariant("section start") }
        var value = r.sections
        let trimmed = Self.sectionTitle(title)
        if let i = value.sections.firstIndex(where: { $0.start == start }) {
            value.sections[i].title = trimmed
            value.sections[i].byHand = true
            r.sections = value
            try context.save()
            return value.sections[i].id
        }
        let section = RecordingSection(start: start, title: trimmed, byHand: true)
        value.sections.append(section)
        r.sections = value
        try context.save()
        return section.id
    }

    func updateSection(recordingID: UUID, sectionID: UUID, title: String?, tagIDs: [UUID]?) throws {
        let r = try recording(recordingID)
        var value = r.sections
        guard let i = value.sections.firstIndex(where: { $0.id == sectionID }) else {
            throw StoreError.notFound("section \(sectionID)")
        }
        var s = value.sections[i]
        if let title { s.title = Self.sectionTitle(title) }
        if let tagIDs {
            let index = try tagIndex()
            for id in tagIDs where index[id] == nil || index[id]?.isSpace == true { throw StoreError.notFound("tag \(id)") }
            guard Set(tagIDs).count <= RecordingSections.maxTags else { throw StoreError.invariant("section tags") }
            s = RecordingSection(id: s.id, start: s.start, title: s.title, tagIDs: tagIDs, byHand: true)
        }
        s.byHand = true
        guard s != value.sections[i] else { return }
        value.sections[i] = s
        r.sections = value
        try context.save()
    }

    func removeSection(recordingID: UUID, sectionID: UUID) throws {
        let r = try recording(recordingID)
        var value = r.sections
        guard value.sections.contains(where: { $0.id == sectionID }) else { return }
        value.sections.removeAll { $0.id == sectionID }
        if value.sections.allSatisfy(\.byHand) { value.foundBy = nil }
        r.sections = value
        try context.save()
    }

    func removeAllSections(recordingID: UUID) throws {
        let r = try recording(recordingID)
        guard r.sectionsData != nil else { return }
        r.sections = RecordingSections(sections: [], foundBy: nil, aiDone: true)
        try context.save()
    }

    func applyFoundSections(recordingID: UUID, found: [RecordingSection], foundBy: String) throws {
        let r = try recording(recordingID)
        let current = r.sections
        r.sections = Self.merged(current: current, found: found, foundBy: foundBy, tagIndex: try tagIndex())
        try context.save()
    }

    func setTagDescription(id: UUID, text: String) throws {
        let tag = try folder(id)
        let typed = TagDescription(text: text, byHand: true, updatedAt: clock.now)
        if let old = tag.storedDescription, old.byHand, old.text == typed.text { return }
        tag.storedDescription = typed
        try context.save()
    }

    @discardableResult
    func writeTagDescriptionByAI(id: UUID, text: String, basedOn: Int, replacingHand: Bool) throws -> Bool {
        let tag = try folder(id)
        if let old = tag.storedDescription, old.byHand, !replacingHand { return false }
        let written = TagDescription(text: text, byHand: false, updatedAt: clock.now, basedOn: basedOn)
        guard !written.isEmpty else { return false }
        tag.storedDescription = written
        try context.save()
        return true
    }

    /// Trimmed, one line, at most 60 characters.
    nonisolated static func sectionTitle(_ title: String) -> String {
        let line = title.split(whereSeparator: \.isNewline).joined(separator: " ")
        return String(line.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    }

    /// The AI's sections laid over the current ones: sections made by hand stay as they are; earlier AI sections are
    /// replaced; a found section starting within `RecordingSections.minAISectionSeconds` of a hand section, or naming a
    /// tag that is not an ordinary tag here, loses it (the tag) or is dropped (the section). Pure, for tests.
    static func merged(current: RecordingSections, found: [RecordingSection], foundBy: String,
                       tagIndex: [UUID: Folder]) -> RecordingSections {
        do {
            let hand = current.sections.filter(\.byHand)
            var out = hand
            for s in found.sorted(by: { $0.start < $1.start }) {
                guard !hand.contains(where: { abs($0.start - s.start) < RecordingSections.minAISectionSeconds }) else { continue }
                let tags = s.tagIDs.filter { tagIndex[$0] != nil && tagIndex[$0]?.isSpace != true }
                out.append(RecordingSection(id: s.id, start: s.start, title: sectionTitle(s.title),
                                            tagIDs: Array(tags.prefix(RecordingSections.maxTags)), byHand: false))
            }
            return RecordingSections(sections: out, foundBy: foundBy, aiDone: true).normalised()
        }
    }
}
