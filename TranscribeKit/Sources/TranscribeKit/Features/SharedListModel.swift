import Foundation
import TranscribeCore

/// One copy as the recipient's lists read it: a plain snapshot of a `SharedCopy` (`SharedListModel.Copy.init(_:)`).
public struct SharedItem: Hashable, Sendable, Identifiable {
    public var key: String
    public var ownerKey: String
    public var zoneName: String
    public var recordingID: UUID
    /// nil for a level this build does not know.
    public var level: ShareLevel?
    public var title: String?
    public var createdAt: Date
    public var duration: Double
    /// The row's second line: the sender's summary overview, else the transcript's start, else "Sam shared the summary
    /// only." (`SharedListModel.preview`).
    public var preview: String
    public var newerFormat: Bool
    public var isUnseen: Bool
    /// `preview` is the sender's summary overview (a home row reads it as "Summary: …", as an own recording's).
    public var previewIsOverview: Bool

    public var id: String { key }

    public init(key: String, ownerKey: String, zoneName: String, recordingID: UUID, level: ShareLevel?, title: String?,
                createdAt: Date, duration: Double, preview: String, newerFormat: Bool, isUnseen: Bool,
                previewIsOverview: Bool = false) {
        self.key = key; self.ownerKey = ownerKey; self.zoneName = zoneName; self.recordingID = recordingID
        self.level = level; self.title = title; self.createdAt = createdAt; self.duration = duration
        self.preview = preview; self.newerFormat = newerFormat; self.isUnseen = isUnseen
        self.previewIsOverview = previewIsOverview
    }
}

/// One sender as the lists read it: their zone and the name from its `info` (nil until it arrives).
public struct SharedSenderItem: Hashable, Sendable {
    public var ownerKey: String
    public var zoneName: String
    public var name: String?

    public init(ownerKey: String, zoneName: String, name: String?) {
        self.ownerKey = ownerKey; self.zoneName = zoneName; self.name = name
    }

    /// The name shown: the sender's, else "Someone".
    public var shownName: String { name.flatMap { $0.isEmpty ? nil : $0 } ?? SharingCopy.someone }
}

/// One sender's section of Shared with me: one owner (all of their zones), by name, items newest first.
public struct SharedSection: Hashable, Sendable, Identifiable {
    public var ownerKey: String
    public var name: String
    /// The owner's zones that share with this account (usually one).
    public var zoneNames: [String]
    public var items: [SharedItem]

    public var id: String { ownerKey }
}

/// The recipient's lists (`sharing-ui.md` "Kit types"): one item per (owner, recording) at the highest level its
/// zones give, sections by sender name, items newest first; the entry row's summary ("From Sam and Priya"). Pure.
public enum SharedListModel {
    /// A copy as the list needs it. `transcriptStart` is the first words of the transcript (nil below the transcript
    /// level); `overview` the sender's summary overview (nil without a ready summary).
    public struct Copy: Hashable, Sendable {
        public var key: String
        public var ownerKey: String
        public var zoneName: String
        public var recordingID: UUID
        public var level: ShareLevel?
        public var title: String?
        public var createdAt: Date
        public var duration: Double
        public var overview: String?
        public var transcriptStart: String?
        public var newerFormat: Bool
        public var isUnseen: Bool

        public init(key: String, ownerKey: String, zoneName: String, recordingID: UUID, level: ShareLevel?,
                    title: String?, createdAt: Date, duration: Double, overview: String?, transcriptStart: String?,
                    newerFormat: Bool, isUnseen: Bool) {
            self.key = key; self.ownerKey = ownerKey; self.zoneName = zoneName; self.recordingID = recordingID
            self.level = level; self.title = title; self.createdAt = createdAt; self.duration = duration
            self.overview = overview; self.transcriptStart = transcriptStart; self.newerFormat = newerFormat
            self.isUnseen = isUnseen
        }
    }

    /// The longest transcript start a row shows.
    public static let previewLength = 160

    /// The lists' sections: one per owner that has a sender row, by name (then key), each with one item per recording
    /// (the copy of the highest level when two zones of that owner share it; unseen if either is), newest first. A
    /// sender with nothing yet has an empty section ("Nothing shared by Sam yet.").
    public static func items(_ copies: [Copy], senders: [SharedSenderItem]) -> [SharedSection] {
        var byOwner: [String: (name: String?, zones: [String])] = [:]
        for s in senders {
            var entry = byOwner[s.ownerKey] ?? (nil, [])
            if entry.name == nil, let n = s.name, !n.isEmpty { entry.name = n }
            if !entry.zones.contains(s.zoneName) { entry.zones.append(s.zoneName) }
            byOwner[s.ownerKey] = entry
        }
        var best: [String: [UUID: Copy]] = [:]
        var unseen: Set<String> = []
        for c in copies where byOwner[c.ownerKey] != nil {
            if c.isUnseen { unseen.insert(c.ownerKey + "|" + c.recordingID.uuidString) }
            if let current = best[c.ownerKey]?[c.recordingID], !wins(c, over: current) { continue }
            best[c.ownerKey, default: [:]][c.recordingID] = c
        }
        let sections = byOwner.map { owner, entry -> SharedSection in
            let name = entry.name ?? SharingCopy.someone
            let items = (best[owner] ?? [:]).values.map { c in
                SharedItem(key: c.key, ownerKey: c.ownerKey, zoneName: c.zoneName, recordingID: c.recordingID,
                           level: c.level, title: c.title, createdAt: c.createdAt, duration: c.duration,
                           preview: preview(c, senderName: name), newerFormat: c.newerFormat,
                           isUnseen: unseen.contains(c.ownerKey + "|" + c.recordingID.uuidString),
                           previewIsOverview: hasOverview(c))
            }.sorted { ($0.createdAt, $0.key) > ($1.createdAt, $1.key) }
            return SharedSection(ownerKey: owner, name: name, zoneNames: entry.zones.sorted(), items: items)
        }
        return sections.sorted {
            switch $0.name.localizedStandardCompare($1.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.ownerKey < $1.ownerKey
            }
        }
    }

    /// The entry row's summary: "From Sam", "From Sam and Priya", "From Sam, Priya and 1 other" (one name per owner,
    /// as the sections).
    public static func entrySummary(_ senders: [SharedSenderItem]) -> String {
        let sections = items([], senders: senders)
        return SharingCopy.from(sections.map(\.name))
    }

    /// A row's second line: the overview, else the transcript start (cut at `previewLength`), else, for a summary-level
    /// copy (or one of a level this build does not know), "Sam shared the summary only." A transcript- or audio-level
    /// copy with neither (no speech, no summary yet, or a transcript this build cannot read) says nothing more than
    /// its level does: an empty line.
    public static func preview(_ c: Copy, senderName: String) -> String {
        if hasOverview(c), let o = c.overview?.trimmingCharacters(in: .whitespacesAndNewlines) { return o }
        if let t = c.transcriptStart?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            return t.count > previewLength ? String(t.prefix(previewLength - 1)) + "…" : t
        }
        if c.level?.includesTranscript == true { return "" }
        return SharingCopy.summaryOnlyNote(senderName)
    }

    /// Whether the preview is the sender's summary overview (one with text).
    public static func hasOverview(_ c: Copy) -> Bool {
        !(c.overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
    }

    /// Of two copies of one recording, the one shown: the higher level (a known level over an unknown one), then the
    /// key (copies carry no update time to compare).
    static func wins(_ a: Copy, over b: Copy) -> Bool {
        switch (a.level, b.level) {
        case let (x?, y?) where x != y: return x > y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.key < b.key
        }
    }
}

public extension SharedListModel.Copy {
    /// A stored copy as the list needs it: its sender's overview and the first words of its transcript.
    @MainActor init(_ copy: SharedCopy) {
        let overview = SummarySectionModel.overview(ShareCopyContent.readSentSummary(copy.summaryData))
        let start = copy.transcriptData.flatMap { try? TranscriptDocument.decode($0) }.map {
            $0.turns.prefix(3).map(\.text).joined(separator: " ")
        }
        self.init(key: copy.key, ownerKey: copy.ownerKey, zoneName: copy.zoneName, recordingID: copy.recordingID,
                  level: copy.level, title: copy.title, createdAt: copy.createdAt, duration: copy.duration,
                  overview: overview, transcriptStart: start, newerFormat: copy.newerFormat, isUnseen: copy.isUnseen)
    }
}

public extension SharedSenderItem {
    @MainActor init(_ sender: SharedSender) {
        self.init(ownerKey: sender.ownerKey, zoneName: sender.zoneName, name: sender.senderName)
    }
}
