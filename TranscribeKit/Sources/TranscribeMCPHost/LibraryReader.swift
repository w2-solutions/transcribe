import Foundation
import os
import SwiftData
import TranscribeCore
import TranscribeKit
import TranscribeMCP
#if canImport(Darwin)
import Darwin
#endif

/// Recordings other people share with this account, where the app keeps them: `Sharing.store`'s container and the
/// (account, environment) pair the app is showing, asked at every read. Nothing is copied into the library, so nothing
/// shared with the user is stored a second time or synced to their own iCloud.
public struct SharedRecordingsSource: Sendable {
    let container: ModelContainer
    let scope: @Sendable () async -> SharingScope?

    public init(container: ModelContainer, scope: @escaping @Sendable () async -> SharingScope?) {
        self.container = container
        self.scope = scope
    }
}

/// The library as the MCP tools see it (D12): finished recordings and shared copies, as Sendable DTOs.
///
/// Spaces (decision 3 of the redesign, `spaces.md` "Let Claude read"): a recording in a space whose "Let Claude read"
/// is off, or in no space while the Mac's "Let Claude read recordings in no space" is off, is left out of the fetched
/// set before anything else reads it (`ClaudeSpaceGate`), so it is never listed, counted, searched, summarised or read
/// by id (a read answers as for a recording that does not exist), and a tag only such recordings carry is never named.
/// Spaces are never listed as tags. Shared copies are never in a space and are not affected.
///
/// A plain actor, not `@ModelActor`: a `@ModelActor` made from `@MainActor` code can end up running on the main
/// queue. Its own `ModelContext` is created lazily inside the actor, so it is never made on (or used from) the main
/// thread. It only reads, never saves, and so sees what the app has saved (`LibraryStore` saves after every change).
/// No `@Model` object leaves the actor.
public actor LibraryReader: MCPLibrary {
    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "mcp")
    private static let sharedNameLimit = 80

    private let container: ModelContainer
    private let shared: SharedRecordingsSource?
    /// The Mac's "Let Claude read recordings in no space" (default on), asked at every call.
    private let readsNoSpace: @Sendable () async -> Bool
    private var context: ModelContext?
    /// For `fetchRunsOffMainThread`: whether the context was created on the main thread.
    private(set) var contextMadeOnMainThread: Bool?

    /// `readsNoSpace` is the Mac's "Let Claude read recordings in no space" setting, asked at every call (the app
    /// passes `AppSettings.claudeReadsNoSpace`); left out, recordings in no space are readable, as before spaces.
    public init(container: ModelContainer, shared: SharedRecordingsSource? = nil,
                readsNoSpace: @escaping @Sendable () async -> Bool = { true }) {
        self.container = container
        self.shared = shared
        self.readsNoSpace = readsNoSpace
    }

    public func recordings(_ q: MCPRecordingQuery) async throws -> MCPRecordingPage {
        let noSpace = await readsNoSpace()
        let received = await visibleShared()
        defer { withExtendedLifetime(received) {} }
        let context = readContext()
        let profiles = try profileNames(context)
        let folders = try folderIndex(context, readsNoSpace: noSpace)
        let tags = folders.tags, gate = folders.gate
        let speakerNeedle = q.speaker.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        // A tag name matches every tag with the same key (two same-name tags only exist until a sync repairs them), and
        // every tag with the same title whatever its emoji ("work" and "💼 Work" both find "💼 Work"; `Tag.sameTag`).
        // It also finds a space Claude may read by its name (a recording shows its space; Claude has no other way to
        // ask for one). A tag only hidden recordings carry, and a hidden space, read as names nothing has.
        var wanted: Set<UUID>?
        var wantedSpaces: Set<UUID> = []
        if let tag = q.tag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            let hidden = try hiddenOnlyTagIDs(context, gate: gate)
            let named = tags.values.filter { !hidden.contains($0.id) }
            let ids = Set(named.filter { Tag.sameTag($0.name, tag) }.map(\.id))
            wantedSpaces = gate.readableSpaceIDs(named: tag)
            guard !ids.isEmpty || !wantedSpaces.isEmpty else {
                return MCPRecordingPage(items: [], total: 0, knownTags: Self.names(named))
            }
            wanted = ids
        }
        let own = try readyRecordings(context, gate: gate)
        var matches = own.filter { r in
            if let wanted, wanted.isDisjoint(with: r.tagIDSet) {
                guard let space = r.spaceID, wantedSpaces.contains(space) else { return false }
            }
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
        }.map(Match.own)
        // A copy carries no tags, so a tag filter leaves every shared recording out. The user's own recording, finished
        // or not, wins over a copy with its id.
        if wanted == nil, let received, !received.entries.isEmpty {
            var every = FetchDescriptor<Recording>()
            every.propertiesToFetch = [\.id]
            let ownIDs = Set(try context.fetch(every).map(\.id))
            matches += received.entries.filter { e in
                let copy = e.copy
                if ownIDs.contains(copy.recordingID) { return false }
                if let from = q.from, copy.createdAt < from { return false }
                if let to = q.to, copy.createdAt >= to { return false }
                if let speakerNeedle {
                    let spoke = e.speakers.contains {
                        $0.name?.range(of: speakerNeedle, options: .caseInsensitive) != nil
                    }
                    guard spoke else { return false }
                }
                if !q.terms.isEmpty {
                    let text = ([e.title, e.document?.plainText ?? ""] + e.speakers.compactMap(\.name))
                        .joined(separator: "\n").lowercased()
                    guard q.terms.allSatisfy({ text.contains($0) }) else { return false }
                }
                return true
            }.map(Match.shared)
            matches.sort { a, b in
                a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.id.uuidString < b.id.uuidString
            }
        }
        let offset = max(0, q.offset), limit = max(0, q.limit)
        let pageItems = offset < matches.count ? Array(matches[offset..<min(matches.count, offset + limit)]) : []
        let items = try pageItems.map { match in
            var summary: MCPRecordingSummary
            let document: () -> TranscriptDocument?
            switch match {
            case .own(let r):
                // Decoded at most once, and only when needed: for a ready summary's inputs, or for a match line.
                var decoded: TranscriptDocument??
                document = {
                    if let decoded { return decoded }
                    let d = r.transcript
                    decoded = .some(d)
                    return d
                }
                summary = Self.summary(r, profiles: profiles, tags: tags, gate: gate, document: document)
            case .shared(let e):
                document = { e.document }
                summary = try Self.summary(e, context: context)
            }
            if !q.terms.isEmpty, let doc = document() {
                let byKey = Dictionary(summary.speakers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
                summary.snippet = Snippet.first(in: doc, terms: q.terms, speakers: byKey)
            }
            return summary
        }
        return MCPRecordingPage(items: items, total: matches.count)
    }

    public func transcript(id: UUID) async throws -> MCPTranscript? {
        let noSpace = await readsNoSpace()
        let context = readContext()
        var descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        // The user's own recording, finished or not, and readable or not: a copy with its id never stands in for it.
        // One Claude may not read answers exactly as one that is not finished: as if it did not exist.
        if let r = try context.fetch(descriptor).first {
            guard r.stage == .ready else { return nil }
            let folders = try folderIndex(context, readsNoSpace: noSpace)
            guard folders.gate.reads(r.spaceID) else { return nil }
            let decoded = r.transcript
            let document = decoded ?? TranscriptDocument(words: [], turns: [], asrModelID: r.asrModelID ?? "")
            return MCPTranscript(summary: Self.summary(r, profiles: try profileNames(context), tags: folders.tags,
                                                       gate: folders.gate, document: { decoded }),
                                 document: document)
        }
        let received = await visibleShared()
        defer { withExtendedLifetime(received) {} }
        guard let entry = received?.entries.first(where: { $0.copy.recordingID == id }) else { return nil }
        return MCPTranscript(summary: try Self.summary(entry, context: context),
                             document: entry.document ?? TranscriptDocument(words: [], turns: [], asrModelID: ""))
    }

    // MARK: Shared with the user

    /// One recording someone shared, as the app's lists show it.
    private final class Entry {
        let copy: SharedCopy
        let sender: String
        let speakers: [SharedSpeaker]
        /// Nil below the transcript level, whatever the row holds. Decoded only when asked for: a page's item, a
        /// search or the one recording read.
        lazy var document: TranscriptDocument? = summaryOnly
            ? nil : copy.transcriptData.flatMap { try? TranscriptDocument.decode($0) }

        init(copy: SharedCopy, sender: String, speakers: [SharedSpeaker]) {
            (self.copy, self.sender, self.speakers) = (copy, sender, speakers)
        }

        var summaryOnly: Bool { copy.level?.includesTranscript != true }
        var title: String { copy.title ?? DisplayFormat.cardDate(copy.createdAt) }
    }

    private struct Received {
        /// Keeps the entries' rows alive.
        let context: ModelContext
        let entries: [Entry]
    }

    private enum Match {
        case own(Recording)
        case shared(Entry)
        var createdAt: Date { switch self { case .own(let r): r.createdAt; case .shared(let e): e.copy.createdAt } }
        var id: UUID { switch self { case .own(let r): r.id; case .shared(let e): e.copy.recordingID } }
    }

    /// A shared store that cannot be read leaves the user's own recordings readable.
    private func visibleShared() async -> Received? {
        do {
            return try await readShared()
        } catch {
            Self.log.error("shared read failed: \(String(describing: type(of: error)), privacy: .public)")
            return nil
        }
    }

    /// The shared recordings the app is showing: the visible pair's copies, one per sender's recording at the highest
    /// level (`SharedListModel`, the lists' own rule). A new context at each read, so a copy withdrawn or lowered since
    /// the last one is never read from memory.
    private func readShared() async throws -> Received? {
        guard let shared, let scope = await shared.scope() else { return nil }
        let context = ModelContext(shared.container)
        context.autosaveEnabled = false
        let account = scope.accountHash, environment = scope.environment
        let copies = try context.fetch(FetchDescriptor<SharedCopy>(predicate: #Predicate {
            $0.accountHash == account && $0.environment == environment
        }))
        let senders = try context.fetch(FetchDescriptor<SharedSender>(predicate: #Predicate {
            $0.accountHash == account && $0.environment == environment
        }))
        let sections = SharedListModel.items(copies.map { c in
            SharedListModel.Copy(key: c.key, ownerKey: c.ownerKey, zoneName: c.zoneName, recordingID: c.recordingID,
                                 level: c.level, title: c.title, createdAt: c.createdAt, duration: c.duration,
                                 overview: nil, transcriptStart: nil, newerFormat: c.newerFormat, isUnseen: false)
        }, senders: senders.map { SharedSenderItem(ownerKey: $0.ownerKey, zoneName: $0.zoneName, name: $0.senderName) })
        let byKey = Dictionary(copies.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let entries = sections.flatMap { section in
            section.items.compactMap { item -> Entry? in
                // A placeholder for a copy in a newer format holds nothing this build can read. It is dropped after the
                // lists' choice, so a lower copy never stands in where the app shows "Update needed".
                guard let copy = byKey[item.key], !(copy.newerFormat && copy.contentHash.isEmpty) else { return nil }
                let transcribed = copy.level?.includesTranscript == true
                return Entry(copy: copy, sender: Self.shown(section.name),
                             speakers: transcribed ? copy.speakers ?? [] : [])
            }
        }
        return Received(context: context, entries: entries)
    }

    /// A shared recording as Claude reads it. Its summary is the user's own when they made one, else the sender's.
    private static func summary(_ e: Entry, context: ModelContext) throws -> MCPRecordingSummary {
        let sent = ShareCopyContent.readSentSummary(e.copy.summaryData)
        let ownerKey = e.copy.ownerKey, recordingID = e.copy.recordingID
        let mine = try context.fetch(FetchDescriptor<ReceivedSummary>(predicate: #Predicate {
            $0.ownerKey == ownerKey && $0.recordingID == recordingID
        })).first.map { RecordingSummary.read($0.summaryData) }

        var generated: MCPGeneratedSummary?
        if case .ready(let s)? = mine {
            generated = Self.generated(s, of: e, writtenBy: nil)
        } else if case .ready(let s) = sent {
            generated = Self.generated(s, of: e, writtenBy: e.sender)
        }
        // The sent title is the sender's typed one, else their summary's automatic one.
        var titleIsAuto = false
        if case .ready(let s) = sent, let title = e.copy.title { titleIsAuto = s.title == title }
        let speakers = e.speakers.map { s in
            MCPSpeaker(key: s.key, ordinal: s.ordinal, name: shown(s.printedName),
                       status: s.name == nil ? .unnamed : s.auto ? .autoLabelled : .named, namedBy: e.sender)
        }
        return MCPRecordingSummary(id: recordingID, title: e.title, titleIsAuto: titleIsAuto,
                                   createdAt: e.copy.createdAt, duration: e.copy.duration, language: e.copy.language,
                                   speakers: speakers, generated: generated, sharedBy: e.sender,
                                   summaryOnly: e.summaryOnly)
    }

    private static func generated(_ s: RecordingSummary, of e: Entry, writtenBy: String?) -> MCPGeneratedSummary {
        // Out of date only where there is a transcript to compare it with.
        let outOfDate = e.document != nil && SummaryPlanner.isStale(
            s, currentHash: ShareCopyContent.summaryInput(transcriptData: e.copy.transcriptData,
                                                          language: e.copy.language, speakers: e.speakers).hash,
            changeSeen: false)
        let spoken = spokenKeys(e.document)
        let autoNames = e.speakers.filter { $0.auto && spoken.contains($0.key) }.compactMap(\.name).map(shown)
        return mcp(s, autoNames: autoNames, outOfDate: outOfDate, writtenBy: writtenBy)
    }

    /// A name the sender wrote, as one short line: it is printed in headers and on transcript lines, where a line break
    /// would pass for the server's own words.
    private static func shown(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(sharedNameLimit))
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

    /// `.ready` recordings Claude may read (`gate`), newest first; equal dates are ordered by id so pages are stable.
    /// Every list, count, search and filter starts from this set, so a hidden recording never reaches one.
    private func readyRecordings(_ context: ModelContext, gate: ClaudeSpaceGate) throws -> [Recording] {
        let ready = RecordingStage.ready.rawValue
        let descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.stageRaw == ready },
                                                    sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return try context.fetch(descriptor).filter { gate.reads($0.spaceID) }.sorted { a, b in
            a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.id.uuidString < b.id.uuidString
        }
    }

    /// The ids of tags that recordings Claude may not read carry and no recording it may read does (any stage), so
    /// their names are never offered or matched: a tag such as "Health" on the recordings of a hidden "Personal" space
    /// would say what is in it. Tags on no recording, and tags only voices carry, stay named as before. Empty when
    /// nothing is hidden (no fetch then).
    private func hiddenOnlyTagIDs(_ context: ModelContext, gate: ClaudeSpaceGate) throws -> Set<UUID> {
        guard gate.hidesAnything else { return [] }
        var hidden = Set<UUID>(), readable = Set<UUID>()
        for r in try context.fetch(FetchDescriptor<Recording>()) {
            if gate.reads(r.spaceID) { readable.formUnion(r.tagIDSet) } else { hidden.formUnion(r.tagIDSet) }
        }
        return hidden.subtracting(readable)
    }

    /// One fetch for every saved voice: names for suggestions ("Transcribe guesses Priya").
    private func profileNames(_ context: ModelContext) throws -> [UUID: (name: String, isMe: Bool)] {
        var names: [UUID: (name: String, isMe: Bool)] = [:]
        for p in try context.fetch(FetchDescriptor<VoiceProfile>()) { names[p.id] = (p.name, p.isMe) }
        return names
    }

    /// One fetch of every `Folder`: the ordinary tags by id, what a recording's tag ids resolve against (ids of tags
    /// that have not arrived are skipped, as in the app; a space is never a tag), and the spaces as `ClaudeSpaceGate`.
    private func folderIndex(_ context: ModelContext,
                             readsNoSpace: Bool) throws -> (tags: [UUID: Tag], gate: ClaudeSpaceGate) {
        let folders = try context.fetch(FetchDescriptor<Tag>())
        let tags = Dictionary(folders.filter { $0.kind == .tag }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return (tags, ClaudeSpaceGate(folders: folders, readsNoSpace: readsNoSpace))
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
                                tags: [UUID: Tag], gate: ClaudeSpaceGate,
                                document: () -> TranscriptDocument?) -> MCPRecordingSummary {
        MCPRecordingSummary(id: r.id, title: r.displayTitle, titleIsAuto: r.isTitleAuto, createdAt: r.createdAt,
                            duration: r.duration, tags: names(r.tags(resolvingIn: tags)),
                            space: gate.visibleName(of: r.spaceID), language: r.languageRaw,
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
        return mcp(s, autoNames: autoNames,
                   outOfDate: SummaryPlanner.isStale(s, currentHash: inputs.hash, changeSeen: false))
    }

    private static func mcp(_ s: RecordingSummary, autoNames: [String], outOfDate: Bool,
                            writtenBy: String? = nil) -> MCPGeneratedSummary {
        MCPGeneratedSummary(overview: s.overview, keyPoints: s.keyPoints,
                            keyPointDetails: s.keyPointDetails ?? [], decisions: s.decisions,
                            actionItems: s.actionItems.map { MCPActionItem(text: $0.text, owner: $0.owner) },
                            actionGroups: (s.actionGroups ?? []).map { MCPActionGroup(title: $0.title, count: $0.count) },
                            madeOn: DevicePlatform(channel: s.by.channel)?.noun, autoNames: autoNames,
                            outOfDate: outOfDate, partial: s.partial ?? false, writtenBy: writtenBy)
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
