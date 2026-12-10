import Foundation
import SwiftData
import TranscribeCore
import TranscribeKit
import TranscribeMCP
#if canImport(Darwin)
import Darwin
#endif

/// The library as the MCP tools see it (D12): finished recordings only, as Sendable DTOs.
///
/// A plain actor, not `@ModelActor`: a `@ModelActor` made from `@MainActor` code can end up running on the main
/// queue. Its own `ModelContext` is created lazily inside the actor, so it is never made on (or used from) the main
/// thread. It only reads, never saves, and so sees what the app has saved (`LibraryStore` saves after every change).
/// No `@Model` object leaves the actor.
public actor LibraryReader: MCPLibrary {
    private let container: ModelContainer
    private var context: ModelContext?
    /// For `fetchRunsOffMainThread`: whether the context was created on the main thread.
    private(set) var contextMadeOnMainThread: Bool?

    public init(container: ModelContainer) { self.container = container }

    public func recordings(_ q: MCPRecordingQuery) async throws -> MCPRecordingPage {
        let context = readContext()
        let profiles = try profileNames(context)
        let tags = try tagIndex(context)
        let speakerNeedle = q.speaker.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        // A tag name matches every tag with the same key (two same-name tags only exist until a sync repairs them), and
        // every tag with the same title whatever its emoji ("work" and "💼 Work" both find "💼 Work"; `Tag.sameTag`).
        var wanted: Set<UUID>?
        if let tag = q.tag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            let ids = Set(tags.values.filter { Tag.sameTag($0.name, tag) }.map(\.id))
            guard !ids.isEmpty else { return MCPRecordingPage(items: [], total: 0, knownTags: Self.names(Array(tags.values))) }
            wanted = ids
        }
        let matches = try readyRecordings(context).filter { r in
            if let wanted, wanted.isDisjoint(with: r.tagIDSet) { return false }
            if let from = q.from, r.createdAt < from { return false }
            if let to = q.to, r.createdAt >= to { return false }
            if !q.terms.isEmpty {
                let title = r.displayTitle.lowercased()
                guard q.terms.allSatisfy({ r.searchText.contains($0) || title.contains($0) }) else { return false }
            }
            if let speakerNeedle {
                let spoke = r.speakers.contains { s in
                    (s.label == .named || s.label == .autoLabelled)
                        && s.displayName.range(of: speakerNeedle, options: .caseInsensitive) != nil
                }
                guard spoke else { return false }
            }
            return true
        }
        let offset = max(0, q.offset), limit = max(0, q.limit)
        let pageItems = offset < matches.count ? Array(matches[offset..<min(matches.count, offset + limit)]) : []
        let items = pageItems.map { r in
            // Decoded at most once, and only when needed: for a ready summary's inputs, or for a match line.
            var decoded: TranscriptDocument??
            let document = { () -> TranscriptDocument? in
                if let decoded { return decoded }
                let d = r.transcript
                decoded = .some(d)
                return d
            }
            var summary = Self.summary(r, profiles: profiles, tags: tags, document: document)
            if !q.terms.isEmpty, let doc = document() {
                let byKey = Dictionary(summary.speakers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
                summary.snippet = Snippet.first(in: doc, terms: q.terms, speakers: byKey)
            }
            return summary
        }
        return MCPRecordingPage(items: items, total: matches.count)
    }

    public func transcript(id: UUID) async throws -> MCPTranscript? {
        let context = readContext()
        var descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let r = try context.fetch(descriptor).first, r.stage == .ready else { return nil }
        let decoded = r.transcript
        let document = decoded ?? TranscriptDocument(words: [], turns: [], asrModelID: r.asrModelID ?? "")
        return MCPTranscript(summary: Self.summary(r, profiles: try profileNames(context), tags: try tagIndex(context),
                                                   document: { decoded }),
                             document: document)
    }

    // MARK: Reading

    private func readContext() -> ModelContext {
        if let context { return context }
        let made = ModelContext(container)
        made.autosaveEnabled = false
        contextMadeOnMainThread = _isOnMainThread()
        context = made
        return made
    }

    /// `.ready` recordings, newest first; equal dates are ordered by id so pages are stable.
    private func readyRecordings(_ context: ModelContext) throws -> [Recording] {
        let ready = RecordingStage.ready.rawValue
        let descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.stageRaw == ready },
                                                    sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return try context.fetch(descriptor).sorted { a, b in
            a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.id.uuidString < b.id.uuidString
        }
    }

    /// One fetch for every saved voice: names for suggestions ("Transcribe guesses Priya").
    private func profileNames(_ context: ModelContext) throws -> [UUID: (name: String, isMe: Bool)] {
        var names: [UUID: (name: String, isMe: Bool)] = [:]
        for p in try context.fetch(FetchDescriptor<VoiceProfile>()) { names[p.id] = (p.name, p.isMe) }
        return names
    }

    /// One fetch for every tag, by id: what a recording's tag ids resolve against (ids of tags that have not arrived
    /// are skipped, as in the app).
    private func tagIndex(_ context: ModelContext) throws -> [UUID: Tag] {
        Dictionary(try context.fetch(FetchDescriptor<Tag>()).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Tag names (with their emoji, as stored: "💼 Work") in display order, one per tag as the store matches them
    /// (`Tag.sameTag`): two same-name or same-title tags read as one, the oldest's name.
    static func names(_ tags: [Tag]) -> [String] {
        var kept: [Tag] = []
        for tag in tags.sorted(by: Tag.olderFirst) where !kept.contains(where: { Tag.sameTag($0.name, tag.name) }) {
            kept.append(tag)
        }
        return kept.sorted(by: Tag.displayOrder).map(\.name)
    }

    /// `document` gives the decoded transcript (nil when there is none or it does not decode); it is asked only for a
    /// recording with a ready summary.
    private static func summary(_ r: Recording, profiles: [UUID: (name: String, isMe: Bool)],
                                tags: [UUID: Tag], document: () -> TranscriptDocument?) -> MCPRecordingSummary {
        MCPRecordingSummary(id: r.id, title: r.displayTitle, titleIsAuto: r.isTitleAuto, createdAt: r.createdAt,
                            duration: r.duration, tags: names(r.tags(resolvingIn: tags)), language: r.languageRaw,
                            device: DevicePlatform(channel: r.captureChannel)?.noun,
                            speakers: r.sortedSpeakers.map { speaker($0, profiles: profiles) },
                            generated: generated(r, document: document))
    }

    /// The recording's ready summary as Claude reads it; nil for none, a declined summary, one from a newer build
    /// and one that does not decode (`StoredSummary`).
    ///
    /// The recording's current summary inputs are rebuilt from `document` exactly as the app builds them
    /// (`SummaryInputs`), so that `outOfDate` follows the app's own rule (`SummaryPlanner.isStale`, with no input
    /// change seen: a summary from another input rendering is never marked) and `autoNames` holds only the
    /// auto-labelled speakers with a line in those inputs.
    static func generated(_ r: Recording, document: () -> TranscriptDocument?) -> MCPGeneratedSummary? {
        guard case .ready(let s) = r.storedSummary else { return nil }
        let transcript = document()
        let inputs = SummaryInputs.make(transcript, language: r.languageRaw, names: SummaryInputs.names(r))
        let spoken = spokenKeys(transcript)
        // The speaker that names each key, as in the summary's inputs (`Recording.speaker(_:)`: the smallest id).
        var autoNames: [String] = []
        for key in r.sortedSpeakers.map(\.key) {
            guard spoken.contains(key), let named = r.speaker(key), named.label == .autoLabelled,
                  !autoNames.contains(named.displayName) else { continue }
            autoNames.append(named.displayName)
        }
        return MCPGeneratedSummary(overview: s.overview, keyPoints: s.keyPoints,
                                   keyPointDetails: s.keyPointDetails ?? [], decisions: s.decisions,
                                   actionItems: s.actionItems.map { MCPActionItem(text: $0.text, owner: $0.owner) },
                                   actionGroups: (s.actionGroups ?? []).map { MCPActionGroup(title: $0.title, count: $0.count) },
                                   madeOn: DevicePlatform(channel: s.by.channel)?.noun, autoNames: autoNames,
                                   outOfDate: SummaryPlanner.isStale(s, currentHash: inputs.hash, changeSeen: false),
                                   partial: s.partial ?? false)
    }

    /// The keys of the turns that keep a line in the summary inputs (`SummaryInput.make`: filler words removed, empty
    /// turns left out), worked out by the same function so the two always agree.
    static func spokenKeys(_ document: TranscriptDocument?) -> Set<SpeakerKey> {
        let turns = (document?.turns ?? []).compactMap { turn -> (speaker: String, text: String)? in
            turn.effectiveSpeakerKey.map { (speaker: $0, text: turn.text) }
        }
        return Set(SummaryInput.make(turns: turns, language: nil).lines.map(\.speaker))
    }

    private static func speaker(_ s: RecordingSpeaker, profiles: [UUID: (name: String, isMe: Bool)]) -> MCPSpeaker {
        let status: MCPNameStatus = switch s.label {
        case .named: .named
        case .autoLabelled: .autoLabelled
        case .suggested: .suggested
        case .unnamed: .unnamed
        }
        let suggested = status == .suggested ? s.suggestedProfileID.flatMap { profiles[$0]?.name } : nil
        return MCPSpeaker(key: s.key, ordinal: s.ordinal, name: s.displayName, status: status, suggestedName: suggested,
                          isUser: s.profile?.isMe ?? false)
    }

    /// For the test that the reader never runs on the main thread.
    internal func _isOnMainThread() -> Bool { pthread_main_np() != 0 }
}
