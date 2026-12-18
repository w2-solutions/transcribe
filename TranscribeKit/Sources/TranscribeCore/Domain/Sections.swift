import Foundation

/// One section of a recording (schema V13, `tag-sections.md`): the part of the transcript from `start` up to the next
/// section's start (or the end). It has a short title and up to `RecordingSections.maxTags` ordinary tags of its own,
/// which are never the recording's tags (filtering by one finds the recording and opens it at the section).
public struct RecordingSection: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// Seconds from the start of the recording: the start of the section's first turn. Times, not turn ids, so a
    /// section survives separating the voices again (turns are rebuilt then).
    public var start: Double
    public var title: String
    /// Ordinary tags (`Folder` ids), sorted and unique. Never a space.
    public var tagIDs: [UUID]
    /// Made or last changed by the user. The AI never changes or removes such a section.
    public var byHand: Bool

    public init(id: UUID = UUID(), start: Double, title: String, tagIDs: [UUID] = [], byHand: Bool) {
        self.id = id; self.start = start; self.title = title
        self.tagIDs = Array(Set(tagIDs)).sorted { $0.uuidString < $1.uuidString }
        self.byHand = byHand
    }

    private enum CodingKeys: String, CodingKey { case id, start, title, tagIDs, byHand }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        start = max(0, (try? c.decode(Double.self, forKey: .start)) ?? 0)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        let ids = (try? c.decodeIfPresent([String].self, forKey: .tagIDs)) ?? []
        tagIDs = Array(Set(ids.compactMap(UUID.init(uuidString:)))).sorted { $0.uuidString < $1.uuidString }
        byHand = (try? c.decodeIfPresent(Bool.self, forKey: .byHand)) ?? true
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(start, forKey: .start)
        try c.encode(title, forKey: .title)
        try c.encode(tagIDs.map(\.uuidString), forKey: .tagIDs)
        try c.encode(byHand, forKey: .byHand)
    }
}

/// A recording's sections (schema V13, `tag-sections.md`), stored as JSON in `Recording.sectionsData` (nil = none, never
/// looked for). Synced as one value (the `sections` group), never shared.
///
/// - `sections`: in start order, starts unique.
/// - `foundBy`: the model that found the AI sections (a model list row's display name), nil when none were found by AI.
/// - `aiDone`: the AI already looked (or the user removed what it found), so it never looks again by itself. Find
///   Sections asks again.
///
/// Decoding is tolerant (as `SpaceRules`): unreadable bytes read as no sections, unknown keys are dropped.
public struct RecordingSections: Codable, Equatable, Sendable {
    public static let maxSections = 12
    public static let maxTags = 2
    public static let maxTitleWords = 6
    /// The AI's shortest section, in seconds.
    public static let minAISectionSeconds: Double = 120
    /// The AI does not look at recordings shorter than this, in seconds.
    public static let minAIRecordingSeconds: Double = 600

    public var sections: [RecordingSection]
    public var foundBy: String?
    public var aiDone: Bool

    public init(sections: [RecordingSection] = [], foundBy: String? = nil, aiDone: Bool = false) {
        self.sections = sections; self.foundBy = foundBy; self.aiDone = aiDone
    }

    private enum CodingKeys: String, CodingKey { case sections, foundBy, aiDone }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sections = (try? c.decodeIfPresent([RecordingSection].self, forKey: .sections)) ?? []
        foundBy = try? c.decodeIfPresent(String.self, forKey: .foundBy)
        aiDone = (try? c.decodeIfPresent(Bool.self, forKey: .aiDone)) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sections, forKey: .sections)
        try c.encodeIfPresent(foundBy, forKey: .foundBy)
        try c.encode(aiDone, forKey: .aiDone)
    }

    /// The sections stored in `data`: none for nil, empty or unreadable bytes.
    public static func decode(_ data: Data?) -> RecordingSections {
        guard let data, !data.isEmpty, let value = try? JSONDecoder().decode(RecordingSections.self, from: data) else {
            return RecordingSections()
        }
        return value.normalised()
    }

    /// In start order with unique starts (the later of two at one start is dropped), titles trimmed.
    public func normalised() -> RecordingSections {
        var seen = Set<Double>()
        var out: [RecordingSection] = []
        for s in sections.sorted(by: { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) })
        where seen.insert(s.start).inserted {
            var t = s
            t.title = s.title.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(t)
        }
        return RecordingSections(sections: out, foundBy: foundBy, aiDone: aiDone)
    }

    /// The stored form: normalised, JSON with sorted keys, so equal sections are equal bytes (one sync hash). Written
    /// whole even when empty: once written, nil is never sent, so removing the last section has to be a value.
    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(normalised())) ?? Data("{}".utf8)
    }

    /// The section that holds `time` (the last one starting at or before it), nil before the first.
    public func section(at time: Double) -> RecordingSection? {
        sections.last { $0.start <= time }
    }

    /// Every tag any section carries.
    public var allTagIDs: Set<UUID> { Set(sections.flatMap(\.tagIDs)) }

    /// The first section carrying `tag`, for opening a recording found by a section's tag.
    public func firstSection(tagged tag: UUID) -> RecordingSection? {
        sections.first { $0.tagIDs.contains(tag) }
    }
}

/// A tag's description (schema V13, `tag-sections.md`), stored as JSON in `Folder.descriptionData` (nil = none). It
/// tells the models that pick tags, sections and spaces what the tag is for. Written by the user (`byHand`) or by the
/// model for tags and spaces from the tag's recordings; a description written by hand is never replaced by the AI.
/// Synced, never shared.
public struct TagDescription: Codable, Equatable, Sendable {
    /// The longest description, in characters.
    public static let maxLength = 300

    public var text: String
    public var byHand: Bool
    public var updatedAt: Date
    /// How many recordings carried the tag when the AI last wrote it (0 when written by hand): the writer waits for
    /// `TagDescriptionPolicy.rewriteAfter` more before it writes again.
    public var basedOn: Int

    public init(text: String, byHand: Bool, updatedAt: Date, basedOn: Int = 0) {
        self.text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        self.byHand = byHand; self.updatedAt = updatedAt; self.basedOn = max(0, basedOn)
    }

    private enum CodingKeys: String, CodingKey { case text, byHand, updatedAt, basedOn }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        byHand = (try? c.decodeIfPresent(Bool.self, forKey: .byHand)) ?? true
        let millis = (try? c.decodeIfPresent(Double.self, forKey: .updatedAt)) ?? 0
        updatedAt = Date(timeIntervalSince1970: millis / 1000)
        basedOn = (try? c.decodeIfPresent(Int.self, forKey: .basedOn)) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(text, forKey: .text)
        try c.encode(byHand, forKey: .byHand)
        // Whole milliseconds, as every synced date, so the bytes are the same after a round trip.
        try c.encode((updatedAt.timeIntervalSince1970 * 1000).rounded(), forKey: .updatedAt)
        try c.encode(basedOn, forKey: .basedOn)
    }

    /// The description stored in `data`: nil for nil, empty or unreadable bytes. A cleared description (an empty
    /// text) is returned too: read `isEmpty` before showing it.
    public static func decode(_ data: Data?) -> TagDescription? {
        guard let data, !data.isEmpty, let value = try? JSONDecoder().decode(TagDescription.self, from: data) else {
            return nil
        }
        return value
    }

    public var isEmpty: Bool { text.isEmpty }

    /// The stored form, JSON with sorted keys. A cleared description is stored as an empty text written by hand (a
    /// value, so the clear syncs, and the AI does not write one again until the user asks).
    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }
}
