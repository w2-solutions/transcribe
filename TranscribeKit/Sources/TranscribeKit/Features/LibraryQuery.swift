import Foundation
import SwiftData
import TranscribeCore

/// The Library filter chips (§6.1).
public enum LibraryFilter: Hashable, Sendable {
    case all
    case favourites
    /// Recordings that carry this tag (a folder before V6: `Recording.tagIDSet`, so the legacy folder counts).
    /// Kept for the app's folder UI; new code uses `LibraryQuery.selectedTagIDs`, which combines with every filter.
    case folder(UUID)
    /// Recordings that carry this tag: the Library's single-selection tag chip and the Mac sidebar's tag rows.
    case tag(UUID)
    case unnamed

    /// The accessibility slug used by `AX.Library.filter(_:)`: all | favourites | folders | tag | unnamed.
    public var slug: String {
        switch self {
        case .all: "all"
        case .favourites: "favourites"
        case .folder: "folders"
        case .tag: "tag"
        case .unnamed: "unnamed"
        }
    }
}

/// Filter and search over the Library's recordings (§6.1). Pure: it only reads the models it is given.
public struct LibraryQuery: Equatable, Sendable {
    public var filter: LibraryFilter
    public var searchText: String
    /// Tags a recording must all carry (AND: each chip narrows the list). Empty means no tag constraint. Combines with
    /// `filter` and the search.
    public var selectedTagIDs: Set<UUID>

    public init(filter: LibraryFilter = .all, searchText: String = "", selectedTagIDs: Set<UUID> = []) {
        self.filter = filter
        self.searchText = searchText
        self.selectedTagIDs = selectedTagIDs
    }

    /// The trimmed, lower-cased search term; empty means "no search".
    public var normalisedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// True when a filter, a tag or a search term narrows the list (used to choose "No recordings match").
    public var isNarrowing: Bool { filter != .all || !selectedTagIDs.isEmpty || !normalisedSearch.isEmpty }

    /// Newest first; filtered by the chip and the selected tags, then by a case-insensitive `contains` on
    /// `searchText`, the title or a tag's name. `tags` are the library's tags, for matching tag names; when nil and a
    /// search term is set, they are fetched once from the recordings' context.
    @MainActor
    public func apply(to recordings: [Recording], tags: [Tag]? = nil) -> [Recording] {
        let names = normalisedSearch.isEmpty ? [:] : Self.lowercasedNames(tags ?? Self.fetchTags(near: recordings))
        return recordings
            .filter { matches($0, tagNames: names) }
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id.uuidString < $1.id.uuidString }
    }

    /// Whether the recording passes the chip, the selected tags and the search. `tagNames` maps tag ids to
    /// lower-cased names for the search; when nil, the recording's own tags are resolved (one fetch).
    @MainActor
    public func matches(_ recording: Recording, tagNames: [UUID: String]? = nil) -> Bool {
        switch filter {
        case .all: break
        case .favourites: guard recording.isFavourite else { return false }
        case .folder(let id), .tag(let id): guard recording.hasTag(id) else { return false }
        case .unnamed: guard !recording.speakersNeedingName.isEmpty else { return false }
        }
        if !selectedTagIDs.isEmpty, !selectedTagIDs.isSubset(of: recording.tagIDSet) { return false }
        let term = normalisedSearch
        guard !term.isEmpty else { return true }
        // searchText is stored lower-cased; the title is checked too so a fresh rename is always found. Tag names are
        // matched here, not stored in searchText, so renaming a tag never rewrites its recordings.
        if recording.searchText.contains(term) { return true }
        if recording.displayTitle.lowercased().contains(term) { return true }
        if let tagNames {
            return recording.effectiveTagIDs.contains { tagNames[$0]?.contains(term) == true }
        }
        return recording.tags.contains { $0.name.lowercased().contains(term) }
    }

    /// The Folders chip title: the selected folder's name, else "Folders".
    public static func folderChipTitle(filter: LibraryFilter, folders: [(id: UUID, name: String)]) -> String {
        if case .folder(let id) = filter, let folder = folders.first(where: { $0.id == id }) { return folder.name }
        return "Folders"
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
    static func lowercasedNames(_ tags: [Tag]) -> [UUID: String] {
        Dictionary(tags.map { ($0.id, $0.name.lowercased()) }, uniquingKeysWith: { a, _ in a })
    }

    @MainActor
    static func fetchTags(near recordings: [Recording]) -> [Tag] {
        guard let context = recordings.lazy.compactMap(\.modelContext).first else { return [] }
        return (try? context.fetch(FetchDescriptor<Tag>())) ?? []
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

/// What the right-hand side of a Library card's first row shows (§6.1, `RecordingCard` row 1).
public enum LibraryCardStatus: Equatable, Sendable {
    /// "✓ Voices recognised" (accent pill).
    case recognised
    /// The recording is still being captured.
    case recording
    /// "<activeTitle>… <n>/<total>", "Waiting for setup" or "Setup couldn't finish" (progress pill).
    case processing(text: String, fraction: Double)
    /// "Couldn't process" (failed pill).
    case failed
    /// The duration in mono ("0:20").
    case duration(String)

    public static let recognisedText = "Voices recognised"
    public static let recordingText = "Recording"
    public static let failedText = "Couldn't process"

    /// - Parameter setupFailed: `ModelManager.hasFailed`.
    public static func make(stage: RecordingStage, queueReason: QueueReason?, hasUnseenResult: Bool,
                            duration: TimeInterval, snapshot: ProcessingSnapshot?,
                            setupFailed: Bool = false) -> LibraryCardStatus {
        if stage == .capturing { return .recording }
        if stage == .failed { return .failed }
        if stage.isProcessing {
            let state = ProcessingViewState(stage: stage, queueReason: queueReason, snapshot: snapshot,
                                            setupFailed: setupFailed)
            return .processing(text: state.cardText, fraction: state.overall)
        }
        if hasUnseenResult { return .recognised }
        return .duration(DisplayFormat.duration(duration))
    }

    /// The text a test or VoiceOver reads.
    public var text: String {
        switch self {
        case .recognised: Self.recognisedText
        case .recording: Self.recordingText
        case .processing(let text, _): text
        case .failed: Self.failedText
        case .duration(let d): d
        }
    }
}

/// Row 3 of a Library card: the preview line and whether it is a secondary-coloured placeholder.
public struct LibraryCardPreview: Equatable, Sendable {
    public var text: String
    public var isPlaceholder: Bool

    public init(text: String, isPlaceholder: Bool) {
        self.text = text
        self.isPlaceholder = isPlaceholder
    }

    /// The placeholder of a recording waiting for setup (its pill already says "Waiting for setup").
    public static let waitingForSetupText = "Processed when setup finishes."

    public static func make(previewText: String, stage: RecordingStage, noSpeech: Bool,
                            queueReason: QueueReason? = nil,
                            platform: DevicePlatform = .current) -> LibraryCardPreview {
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
