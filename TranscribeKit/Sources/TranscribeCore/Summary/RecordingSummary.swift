import Foundation

/// A recording's summary and automatic title, with where it came from (schema V8, `summaries.md`). Stored as one JSON
/// value in `Recording.summaryData` exactly as made or received, and synced as the `Recording` field `summary`, so the
/// summary and its title always come from the same device.
///
/// `encode()` writes sorted keys with no pretty print and applies the limits; `read(_:)` decodes a small header first
/// so a summary written by a newer build reads as `.newer`, never as something this build may overwrite.
public struct RecordingSummary: Codable, Sendable, Equatable {
    /// The format this build writes and reads in full. A stored `v` above it reads as `.newer`.
    public static let currentVersion = 1

    // Limits, applied by `limited()` and so by `encode()`.
    public static let titleLimit = 60
    public static let overviewLimit = 1_200
    /// A storage guard only (the prompts ask for no number of points; raised from 8 on 2026-12-11): a list of 20 items
    /// of 300 characters stays far under the record's size, older builds decode any count, and the chat's
    /// instructions take at most `ChatPrompts.summaryItemsInChat` of a list.
    public static let itemsPerListLimit = 20
    public static let itemLimit = 300
    /// The most details under one key point (a storage guard, as `itemsPerListLimit`).
    public static let detailsPerPointLimit = 12
    public static let ownerLimit = 60

    public enum Status: String, Codable, Sendable, Equatable { case ready, declined }

    /// Why a model declined (`status == .declined` only).
    public enum DeclineReason: String, Codable, Sendable, Equatable { case refused, guardrail, language }

    /// How the summary was made. Stored as a String so a value from a newer build is kept as it is.
    public enum Method: String, Sendable, Equatable { case structured, plainText, notesOnly }

    /// Made by an automatic job or asked for by hand (Summarise Again).
    public enum How: String, Codable, Sendable, Equatable { case auto, asked }

    public struct ActionItem: Codable, Sendable, Equatable {
        public var text: String
        public var owner: String?
        public init(text: String, owner: String? = nil) { self.text = text; self.owner = owner }
    }

    /// A run of action items under one topic (2026-12-11): `count` items of `actionItems`, in order from where the
    /// run before it ends. A nil `title` is a run shown flat, with no topic.
    public struct ActionGroup: Codable, Sendable, Equatable {
        public var title: String?
        public var count: Int
        public init(title: String?, count: Int) { self.title = title; self.count = count }
    }

    /// Action items under one topic, or (with no title) shown flat.
    public struct ActionItemGroup: Sendable, Equatable {
        public var title: String?
        public var items: [ActionItem]
        public init(title: String?, items: [ActionItem]) { self.title = title; self.items = items }
    }

    /// Where the summary was made. `device` is the derived device id (`DeviceRecordID`), never a raw install id.
    public struct Provenance: Codable, Sendable, Equatable {
        public var device: UUID
        public var channel: String          // CaptureChannel of the making device
        public var provider: String         // provider kind, e.g. "apple"
        public var model: String            // model id, e.g. "apple.core3"
        public var inputs: String           // SummaryInput.hash the summary was made from
        public var inputsVersion: Int       // SummaryInput.version
        public var promptVersion: Int
        /// The user's summary instructions it was made with (D25): `SummaryPrompts.promptID`, "p1:" and 16 hex digits;
        /// nil for the default and in summaries from before them. Never the text. Not part of the inputs hash, so an
        /// edit of the instructions never makes a summary stale.
        public var prompt: String?
        public var madeAt: Int64            // milliseconds since 1970; display only
        public var how: How

        public init(device: UUID, channel: String, provider: String, model: String, inputs: String,
                    inputsVersion: Int = SummaryInput.version, promptVersion: Int, prompt: String? = nil, madeAt: Date,
                    how: How) {
            self.device = device; self.channel = channel; self.provider = provider; self.model = model
            self.inputs = inputs; self.inputsVersion = inputsVersion; self.promptVersion = promptVersion
            self.prompt = prompt
            self.madeAt = Int64((madeAt.timeIntervalSince1970 * 1000).rounded()); self.how = how
        }

        public var madeAtDate: Date { Date(timeIntervalSince1970: Double(madeAt) / 1000) }
    }

    public var v: Int
    public var status: Status
    public var declined: DeclineReason?
    public var title: String?
    public var overview: String
    /// The key points; when they are grouped, each is a short headline and `keyPointDetails` holds what is under it.
    public var keyPoints: [String]
    /// The details under each key point, by index (Liam, 2026-12-11: "a high level point that can be expanded to its
    /// sub points"). Nil for a summary with no details (every summary from before them, and a flat one), so its JSON
    /// is unchanged. Shorter than `keyPoints` when the last points have none. Older builds ignore the key and show the
    /// headlines alone. Read it through `details(ofPoint:)` or `keyPointGroups`.
    public var keyPointDetails: [[String]]?
    public var decisions: [String]
    /// Every action item, in order, grouped or not, so a build that does not know `actionGroups` still shows every task.
    public var actionItems: [ActionItem]
    /// The action items' topics, as runs over `actionItems` (2026-12-11); nil when they are flat (every summary from
    /// before them). Older builds ignore the key. Read it through `actionItemGroups`.
    public var actionGroups: [ActionGroup]?
    /// True when part of the conversation was skipped.
    public var partial: Bool?
    /// A `Method` raw value; unknown values are kept.
    public var method: String
    public var by: Provenance

    public init(v: Int = RecordingSummary.currentVersion, status: Status, declined: DeclineReason? = nil,
                title: String? = nil, overview: String = "", keyPoints: [String] = [],
                keyPointDetails: [[String]]? = nil, decisions: [String] = [],
                actionItems: [ActionItem] = [], actionGroups: [ActionGroup]? = nil, partial: Bool? = nil,
                method: String, by: Provenance) {
        self.v = v; self.status = status; self.declined = declined; self.title = title; self.overview = overview
        self.keyPoints = keyPoints; self.keyPointDetails = keyPointDetails; self.decisions = decisions; self.actionItems = actionItems; self.actionGroups = actionGroups
        self.partial = partial
        self.method = method; self.by = by
    }

    /// A ready summary.
    public static func ready(title: String?, overview: String, keyPoints: [String] = [],
                             keyPointDetails: [[String]]? = nil, decisions: [String] = [],
                             actionItems: [ActionItem] = [], actionGroups: [ActionGroup]? = nil,
                             partial: Bool? = nil, method: Method, by: Provenance) -> RecordingSummary {
        RecordingSummary(status: .ready, title: title, overview: overview, keyPoints: keyPoints,
                         keyPointDetails: keyPointDetails, decisions: decisions, actionItems: actionItems,
                         actionGroups: actionGroups, partial: partial, method: method.rawValue, by: by)
    }

    /// The action items with their topics, in order; runs with no topic have a nil title.
    public var actionItemGroups: [ActionItemGroup] { Self.actionItemGroups(actionItems, actionGroups) }

    /// Whether any action item is under a topic.
    public var hasActionTopics: Bool { actionItemGroups.contains { $0.title != nil } }

    /// `items` split by `groups`' runs: a count past the end is cut short, a run with no items left out, and items
    /// after the last run (or all of them, with no runs) form a run with no title.
    public static func actionItemGroups(_ items: [ActionItem], _ groups: [ActionGroup]?) -> [ActionItemGroup] {
        var out: [ActionItemGroup] = []
        var next = 0
        for g in groups ?? [] where next < items.count {
            let end = min(items.count, next + max(0, g.count))
            if end > next { out.append(.init(title: g.title, items: Array(items[next..<end]))) }
            next = end
        }
        if next < items.count { out.append(.init(title: nil, items: Array(items[next...]))) }
        return out
    }

    /// How grouped action items are stored: every item in order, and the runs (nil when no run has a topic), with
    /// neighbouring runs that have no topic made one.
    public static func actionStorage(_ groups: [ActionItemGroup]) -> (items: [ActionItem], groups: [ActionGroup]?) {
        let kept = groups.filter { !$0.items.isEmpty }
        let items = kept.flatMap(\.items)
        guard kept.contains(where: { $0.title != nil }) else { return (items, nil) }
        var runs: [ActionGroup] = []
        for g in kept {
            if g.title == nil, let last = runs.indices.last, runs[last].title == nil {
                runs[last].count += g.items.count
            } else {
                runs.append(ActionGroup(title: g.title, count: g.items.count))
            }
        }
        return (items, runs)
    }

    /// One key point and the details under it (none for a flat point).
    public struct KeyPointGroup: Sendable, Equatable {
        public var point: String
        public var details: [String]
        public init(point: String, details: [String] = []) { self.point = point; self.details = details }
    }

    /// The details under key point `i`: none when there are none or `i` is out of range.
    public func details(ofPoint i: Int) -> [String] {
        guard let all = keyPointDetails, all.indices.contains(i) else { return [] }
        return all[i]
    }

    /// The key points with their details, in order.
    public var keyPointGroups: [KeyPointGroup] {
        keyPoints.indices.map { KeyPointGroup(point: keyPoints[$0], details: details(ofPoint: $0)) }
    }

    /// Whether any key point has details under it.
    public var hasPointDetails: Bool { keyPointDetails?.contains { !$0.isEmpty } ?? false }

    /// A declined result: no title and no text, only the reason and the provenance.
    public static func declined(_ reason: DeclineReason, method: Method, by: Provenance) -> RecordingSummary {
        RecordingSummary(status: .declined, declined: reason, method: method.rawValue, by: by)
    }

    /// `method` as a known value; nil for a method this build does not know.
    public var knownMethod: Method? { Method(rawValue: method) }

    // MARK: Limits and encoding

    /// The summary within the limits: the title on one line and at most 60 characters (empty becomes nil); the
    /// overview at most 1,200 characters; at most 20 items per list, each on one line and at most 300 characters
    /// (empty items dropped); at most 12 details under a key point, limited as items, kept with their point (an empty
    /// point's details go with it); an owner at most 60 characters (empty becomes nil). Everything trimmed.
    public func limited() -> RecordingSummary {
        var s = self
        s.title = title.map { Self.cut(Self.oneLine($0), Self.titleLimit) }.flatMap { $0.isEmpty ? nil : $0 }
        s.overview = Self.cut(overview.trimmingCharacters(in: .whitespacesAndNewlines), Self.overviewLimit)
        let groups = Self.limitGroups(keyPointGroups)
        s.keyPoints = groups.map(\.point)
        s.keyPointDetails = Self.detailsField(groups.map(\.details))
        s.decisions = Self.limitList(decisions)
        // Each item limited in its own run (empty ones dropped), at most `itemsPerListLimit` in all; a topic is one
        // line of at most `itemLimit` characters (empty becomes no topic).
        var room = Self.itemsPerListLimit
        let actionGroups = actionItemGroups.map { g -> ActionItemGroup in
            let items = g.items.compactMap { item -> ActionItem? in
                let text = Self.cut(Self.oneLine(item.text), Self.itemLimit)
                guard !text.isEmpty else { return nil }
                let owner = item.owner.map { Self.cut(Self.oneLine($0), Self.ownerLimit) }
                    .flatMap { $0.isEmpty ? nil : $0 }
                return ActionItem(text: text, owner: owner)
            }.prefix(room).map { $0 }
            room -= items.count
            let title = g.title.map { Self.cut(Self.oneLine($0), Self.itemLimit) }.flatMap { $0.isEmpty ? nil : $0 }
            return ActionItemGroup(title: title, items: items)
        }
        (s.actionItems, s.actionGroups) = Self.actionStorage(actionGroups)
        return s
    }

    /// The JSON stored in `summaryData`: limited, sorted keys, no pretty print, nil values left out.
    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(limited())
    }

    // MARK: Reading

    private struct Header: Decodable {
        let v: Int
        let status: String?
    }

    /// Reads stored bytes: nil → `.none`; a header whose `v` is above `currentVersion` → `.newer`; bytes that do not
    /// decode in full → `.unreadable`; else `.ready` or `.declined`.
    public static func read(_ data: Data?) -> StoredSummary {
        guard let data else { return .none }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { return .unreadable }
        if header.v > currentVersion { return .newer }
        guard let s = try? decoder.decode(RecordingSummary.self, from: data) else { return .unreadable }
        switch s.status {
        case .ready: return .ready(s)
        case .declined: return .declined(s)
        }
    }

    // MARK: Helpers

    /// Whitespace runs (line breaks included) collapsed to one space, trimmed.
    static func oneLine(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    /// At most `limit` characters, trailing whitespace trimmed again after the cut.
    static func cut(_ s: String, _ limit: Int) -> String {
        guard s.count > limit else { return s }
        return String(s.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func limitList(_ items: [String]) -> [String] {
        items.map { cut(oneLine($0), itemLimit) }.filter { !$0.isEmpty }.prefix(itemsPerListLimit).map { $0 }
    }

    /// Key points limited as a list, each keeping its own details (limited as items, at most `detailsPerPointLimit`).
    static func limitGroups(_ groups: [KeyPointGroup]) -> [KeyPointGroup] {
        groups.compactMap { g -> KeyPointGroup? in
            let point = cut(oneLine(g.point), itemLimit)
            guard !point.isEmpty else { return nil }
            let details = g.details.map { cut(oneLine($0), itemLimit) }.filter { !$0.isEmpty }
                .prefix(detailsPerPointLimit).map { $0 }
            return KeyPointGroup(point: point, details: details)
        }.prefix(itemsPerListLimit).map { $0 }
    }

    /// The stored form of each point's details: trailing points without details left out, nil when none has any.
    static func detailsField(_ details: [[String]]) -> [[String]]? {
        guard let last = details.lastIndex(where: { !$0.isEmpty }) else { return nil }
        return Array(details[...last])
    }
}

/// What a recording's stored summary bytes hold. A newer or unreadable summary counts as present and is never replaced
/// automatically: an older build must never overwrite what it cannot read.
public enum StoredSummary: Sendable, Equatable {
    case none
    case ready(RecordingSummary)
    case declined(RecordingSummary)
    case newer
    case unreadable

    /// The decoded summary, ready or declined.
    public var summary: RecordingSummary? {
        switch self {
        case .ready(let s), .declined(let s): s
        case .none, .newer, .unreadable: nil
        }
    }

    /// Anything is stored, readable or not.
    public var isPresent: Bool { self != .none }

    /// The automatic title this value gives: a ready summary's title only. A declined, newer or unreadable summary
    /// gives none (a wrong title is worse than the date).
    public var autoTitle: String? {
        guard case .ready(let s) = self, let title = s.title.map(RecordingSummary.oneLine), !title.isEmpty else { return nil }
        return title
    }
}
