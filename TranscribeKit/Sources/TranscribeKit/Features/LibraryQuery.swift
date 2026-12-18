import Foundation
import SwiftData
import TranscribeCore

/// The Library's filter: the iPhone chip bar (All, one chip per tag) and the Mac sidebar. Favourites are gone
/// (redesign round 2, D7; `Recording.isFavourite` stays in the schema and syncs, unseen).
public enum LibraryFilter: Hashable, Sendable {
    case all
    /// Recordings that carry this tag (`Recording.tagIDSet`, so a folder from before V6 counts): the Library's
    /// single-selection tag chip and the Mac sidebar's tag rows.
    case tag(UUID)

    /// The accessibility slug: all | tag (`AX.Library.filter(_:)` for All, `AX.Library.tagFilter(_:)` for a tag chip).
    public var slug: String {
        switch self {
        case .all: "all"
        case .tag: "tag"
        }
    }
}

/// Filter and search over the Library's recordings (§6.1; round 3: people, When and time of day). Pure: it only reads
/// the models it is given. Everything combines with AND: the chip filter, the selected tags, the chosen people, the
/// date range, the time of day and the keyword. Per device, never saved or synced.
public struct LibraryQuery: Equatable, Sendable {
    public var filter: LibraryFilter
    /// The keyword: matched against the title, the transcript text and named speakers' names (`Recording.searchText`)
    /// and the recording's tag names; case and diacritics ignored.
    public var searchText: String
    /// Tags a recording must all carry (AND: each chip narrows the list). Empty means no tag constraint. Combines with
    /// `filter` and the search.
    public var selectedTagIDs: Set<UUID>
    /// People (`VoiceProfile` ids) who must all be in the recording as a named or auto-labelled speaker; a merely
    /// suggested speaker never counts. Empty means no person constraint.
    public var personIDs: Set<UUID>
    /// The recording must start inside this range (`DateRangeFilter.interval(in:)`); nil means any date.
    public var dateRange: DateRangeFilter?
    /// The recording must start at this time of day, in the device's time zone; nil means any time.
    public var timeOfDay: TimeOfDay?

    public init(filter: LibraryFilter = .all, searchText: String = "", selectedTagIDs: Set<UUID> = [],
                personIDs: Set<UUID> = [], dateRange: DateRangeFilter? = nil, timeOfDay: TimeOfDay? = nil) {
        self.filter = filter
        self.searchText = searchText
        self.selectedTagIDs = selectedTagIDs
        self.personIDs = personIDs
        self.dateRange = dateRange
        self.timeOfDay = timeOfDay
    }

    /// The trimmed, lower-cased search term; empty means "no search".
    public var normalisedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// True when a filter, a tag, a person, a date, a time of day or a search term narrows the list (used to choose
    /// "No recordings match").
    public var isNarrowing: Bool {
        filter != .all || hasFilterChips || !normalisedSearch.isEmpty
    }

    /// True when at least one removable chip (person, tag, date, time of day) is active.
    public var hasFilterChips: Bool {
        !selectedTagIDs.isEmpty || !personIDs.isEmpty || dateRange != nil || timeOfDay != nil
    }

    /// Newest first; filtered by the chip, the selected tags, the people, the date range and time of day, then by the
    /// keyword (case and diacritics ignored) in `searchText`, the title or a tag's name (its full name, emoji included,
    /// and so its title too: "work" and "💼 work" both find a recording tagged "💼 Work").
    ///
    /// Everything per recording is resolved once before the loop: `tags` are the library's tags, for matching tag
    /// names (fetched once from the recordings' context when nil and a keyword is set); `profiles` are the chosen
    /// people's profiles or all of them (fetched once when nil and people are chosen), walked once into the set of
    /// recordings each person is named in. No recording's speakers are read inside the loop.
    @MainActor
    public func apply(to recordings: [Recording], tags: [Tag]? = nil, profiles: [VoiceProfile]? = nil,
                      environment: SearchEnvironment = .current) -> [Recording] {
        let prepared = prepare(tags: tags, profiles: profiles, near: recordings, environment: environment)
        return recordings
            .filter { prepared.matches($0) }
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id.uuidString < $1.id.uuidString }
    }

    /// Whether the recording passes the chip, the selected tags, the people, the When filter and the search.
    /// `tagNames` maps tag ids to lower-cased names for the search; when nil, the recording's own tags are resolved
    /// (one fetch). The people are read from the recording's own speakers. For many recordings use `apply`.
    @MainActor
    public func matches(_ recording: Recording, tagNames: [UUID: String]? = nil,
                        environment: SearchEnvironment = .current) -> Bool {
        var prepared = Prepared(query: self, environment: environment)
        if let tagNames { prepared.tagNames = tagNames.mapValues(SearchFold.fold) }
        else if prepared.term != nil {
            prepared.tagNames = Dictionary(recording.tags.map { ($0.id, SearchFold.fold($0.name)) },
                                           uniquingKeysWith: { a, _ in a })
        }
        if !personIDs.isEmpty {
            let named = Set(recording.speakers.filter(\.isNamedPerson).compactMap { $0.profile?.id })
            prepared.peopleIn = Dictionary(uniqueKeysWithValues: personIDs.map {
                ($0, named.contains($0) ? Set([recording.id]) : Set<UUID>())
            })
        }
        return prepared.matches(recording)
    }

    @MainActor
    func prepare(tags: [Tag]?, profiles: [VoiceProfile]?, near recordings: [Recording],
                 environment: SearchEnvironment) -> Prepared {
        var prepared = Prepared(query: self, environment: environment)
        if prepared.term != nil {
            prepared.tagNames = Dictionary((tags ?? Self.fetchTags(near: recordings)).map { ($0.id, SearchFold.fold($0.name)) },
                                           uniquingKeysWith: { a, _ in a })
        }
        if !personIDs.isEmpty {
            let chosen = (profiles ?? Self.fetchProfiles(near: recordings)).filter { personIDs.contains($0.id) }
            var sets = Dictionary(uniqueKeysWithValues: personIDs.map { ($0, Set<UUID>()) })
            for p in chosen { sets[p.id, default: []].formUnion(Self.recordingIDs(namedFor: p)) }
            prepared.peopleIn = sets
        }
        return prepared
    }

    /// The ids of the recordings `profile` is a named or auto-labelled speaker in (one walk of its speakers).
    @MainActor
    static func recordingIDs(namedFor profile: VoiceProfile) -> Set<UUID> {
        Set(profile.speakers.filter(\.isNamedPerson).compactMap { $0.recording?.id })
    }

    /// Everything `matches` needs, resolved once per query.
    struct Prepared {
        let query: LibraryQuery
        let environment: SearchEnvironment
        /// The folded keyword; nil when there is none.
        let term: String?
        let interval: DateInterval?
        /// Folded tag names by id (keyword only).
        var tagNames: [UUID: String] = [:]
        /// For each chosen person, the recordings they are named in.
        var peopleIn: [UUID: Set<UUID>] = [:]

        init(query: LibraryQuery, environment: SearchEnvironment) {
            self.query = query
            self.environment = environment
            let trimmed = query.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            self.term = trimmed.isEmpty ? nil : trimmed
            // A date range that does not resolve (31 November) matches nothing.
            self.interval = query.dateRange.map { $0.interval(in: environment) ?? DateInterval(start: .distantPast, duration: 0) }
        }

        @MainActor
        func matches(_ recording: Recording) -> Bool {
            switch query.filter {
            case .all: break
            case .tag(let id): guard recording.hasTagHereOrInASection(id) else { return false }
            }
            // V13 (`tag-sections.md`): a section's tags count too, so filtering by one finds the recording.
            if !query.selectedTagIDs.isEmpty, !query.selectedTagIDs.isSubset(of: recording.tagIDSetWithSections) {
                return false
            }
            if let interval {
                // With Night, a date means that day's night (22:00 to 5:00 the next morning): the hours before 5:00
                // count for the day before. Intervals are whole days, so testing that day's start is enough.
                let probe = query.timeOfDay == .night ? environment.nightDay(of: recording.createdAt) : recording.createdAt
                guard probe >= interval.start, probe < interval.end else { return false }
            }
            if let time = query.timeOfDay, !time.contains(recording.createdAt, in: environment) { return false }
            for id in query.personIDs where peopleIn[id]?.contains(recording.id) != true { return false }
            guard let term else { return true }
            // searchText holds the lower-cased title, transcript and named speakers' names; the title is checked too so
            // a fresh rename is always found. Tag names are matched here, not stored in searchText, so renaming a tag
            // never rewrites its recordings.
            if SearchFold.contains(recording.searchText, term) { return true }
            if SearchFold.contains(recording.displayTitle, term) { return true }
            let folded = SearchFold.fold(term)
            return recording.effectiveTagIDs.contains { tagNames[$0]?.contains(folded) == true }
        }
    }

    // MARK: Tags

    /// The recordings grouped by tag, for "Group by tag": one section per tag that holds at least one of the
    /// recordings, tags in display order (`Folder.displayOrder`: by name, case-insensitive, localized standard
    /// compare), then "Untagged" (`tag == nil`) last, for recordings with no tag among `tags`. A recording with
    /// several tags appears in each of its sections. Recordings keep their incoming order in every section. Tags with
    /// no recordings are left out, and so is an empty "Untagged".
    @MainActor
    public static func groupedByTag(_ recordings: [Recording], tags: [Tag]) -> [TagSection] {
        let byID = Dictionary(tags.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var members: [UUID: [Recording]] = [:]
        var untagged: [Recording] = []
        for r in recordings {
            let known = Set(r.effectiveTagIDs).filter { byID[$0] != nil }
            if known.isEmpty { untagged.append(r) }
            for id in known { members[id, default: []].append(r) }
        }
        var sections = byID.values.sorted(by: Folder.displayOrder).compactMap { tag in
            members[tag.id].map { TagSection(tag: tag, recordings: $0) }
        }
        if !untagged.isEmpty { sections.append(TagSection(tag: nil, recordings: untagged)) }
        return sections
    }

    /// How many of the recordings carry each tag (written or derived from the folder). Tags no recording carries are
    /// absent (read them as 0).
    @MainActor
    public static func tagCounts(_ recordings: [Recording]) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for r in recordings { for id in r.tagIDSet { counts[id, default: 0] += 1 } }
        return counts
    }

    @MainActor
    static func fetchTags(near recordings: [Recording]) -> [Tag] {
        guard let context = recordings.lazy.compactMap(\.modelContext).first else { return [] }
        return (try? context.fetch(FetchDescriptor<Tag>())) ?? []
    }

    @MainActor
    static func fetchProfiles(near recordings: [Recording]) -> [VoiceProfile] {
        guard let context = recordings.lazy.compactMap(\.modelContext).first else { return [] }
        return (try? context.fetch(FetchDescriptor<VoiceProfile>())) ?? []
    }
}

/// One section of `LibraryQuery.groupedByTag`: a tag and its recordings, or "Untagged" when `tag` is nil.
public struct TagSection: Identifiable {
    /// nil: the "Untagged" section, always last.
    public let tag: Tag?
    public let recordings: [Recording]
    /// The tag's id; nil for "Untagged".
    public var id: UUID? { tag?.id }

    public init(tag: Tag?, recordings: [Recording]) {
        self.tag = tag
        self.recordings = recordings
    }
}

/// Line 2 of a Library row: the preview text, whether it is a secondary-coloured placeholder, and whether it is the
/// summary's overview (O1) rather than the transcript's start.
public struct LibraryCardPreview: Equatable, Sendable {
    public var text: String
    public var isPlaceholder: Bool
    /// The text is the ready summary's overview (O1, 2026-12-03): the row gives it its own accessibility element.
    public var isOverview: Bool

    public init(text: String, isPlaceholder: Bool, isOverview: Bool = false) {
        self.text = text
        self.isPlaceholder = isPlaceholder
        self.isOverview = isOverview
    }

    /// The placeholder of a recording waiting for setup (its pill already says "Waiting for setup").
    public static let waitingForSetupText = "Processed when setup finishes."

    /// - Parameter overview: the ready summary's overview (`SummaryPreviewCache.overview(for:)`, which reads it through
    ///   `SummarySectionModel.overview`), or nil. On a `.ready` recording a non-empty overview replaces the transcript's
    ///   start (O1); otherwise it is ignored, so every placeholder and the transcript start stay as they were.
    public static func make(previewText: String, overview: String? = nil, stage: RecordingStage, noSpeech: Bool,
                            queueReason: QueueReason? = nil,
                            platform: DevicePlatform = .current) -> LibraryCardPreview {
        if stage == .ready, let overview = overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
            return LibraryCardPreview(text: overview, isPlaceholder: false, isOverview: true)
        }
        let trimmed = previewText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return LibraryCardPreview(text: trimmed, isPlaceholder: false) }
        if stage.isProcessing, stage != .capturing, queueReason == .modelsNotReady {
            return LibraryCardPreview(text: waitingForSetupText, isPlaceholder: true)
        }
        switch stage {
        case .capturing: return LibraryCardPreview(text: DeviceCopy(platform: platform).capturingPreview, isPlaceholder: true)
        case .failed: return LibraryCardPreview(text: "Couldn't finish processing this recording.", isPlaceholder: true)
        case .ready: return LibraryCardPreview(text: noSpeech ? "No speech found" : "No transcript", isPlaceholder: true)
        default: return LibraryCardPreview(text: "Transcribing…", isPlaceholder: true)
        }
    }
}
