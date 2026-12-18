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

/// What the description writer reads for one tag (`TagDescriber`).
public struct TagDescribeInput: Sendable, Equatable {
    public var tagID: UUID
    public var title: String
    /// The summaries' text (`TagSuggester.summaryText`), newest first, at most `TagDescriber.maxSummaries`.
    public var summaries: [String]
    /// How many of the library's recordings carry the tag and have a ready summary.
    public var summarised: Int
    public var current: TagDescription?
}

public extension LibraryStore {
    /// Descriptions by tag id, for the ids given that have one (cleared ones left out).
    func tagDescriptions(_ ids: Set<UUID>) throws -> [UUID: String] {
        var out: [UUID: String] = [:]
        for (id, tag) in try tagIndex() where ids.contains(id) {
            if let d = tag.tagDescription { out[id] = d }
        }
        return out
    }

    /// The writer's input for a tag (a space included): its title and the summaries of the library's recordings that
    /// carry it, newest first (shared copies are in another store and never read). nil when the tag is gone.
    func describeInput(tagID: UUID) throws -> TagDescribeInput? {
        guard let tag = try tagIndex()[tagID] else { return nil }
        let recordings = try context.fetch(FetchDescriptor<Recording>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
        var texts: [String] = []
        var count = 0
        for r in recordings where tag.isSpace ? r.spaceID == tagID : r.hasTag(tagID) {
            guard case .ready(let s) = r.storedSummary else { continue }
            count += 1
            if texts.count < TagDescriber.maxSummaries { texts.append(TagSuggester.summaryText(s)) }
        }
        return TagDescribeInput(tagID: tagID, title: tag.isSpace ? tag.name : tag.title, summaries: texts,
                                summarised: count, current: tag.storedDescription)
    }

    /// The recording's tags and space: the ones whose description the writer looks at after its summary.
    func describableTags(ofRecording recordingID: UUID) throws -> [UUID] {
        let r = try recording(recordingID)
        let index = try tagIndex()
        var ids = r.effectiveTagIDs.filter { index[$0] != nil }
        if let space = r.spaceID, index[space]?.isSpace == true { ids.append(space) }
        return ids
    }
}

public extension LibraryStore {
    /// The transcript as the section finder reads it: one line per turn with text, its start, its speaker's printed
    /// name (as the summary's inputs name them) and its text with filler words removed.
    func sectionLines(recordingID: UUID) throws -> [SectionFinder.Line] {
        let r = try recording(recordingID)
        let names = SummaryInputs.names(r)
        return (r.transcript?.turns ?? []).compactMap { turn in
            let text = FillerWordFilter.filter(turn.text)
                .split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
            guard !text.isEmpty else { return nil }
            let speaker = turn.effectiveSpeakerKey.flatMap { names[$0] } ?? SummaryInputs.unknownSpeakerName
            return SectionFinder.Line(start: turn.range.start, speaker: speaker, text: text)
        }
    }
}
