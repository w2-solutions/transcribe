import Foundation
import TranscribeCore

// What the MCP tools read (D21). The Mac app fills these from SwiftData (`TranscribeMCPHost.LibraryReader`); tests
// use a fake. Plain Sendable values: no `@Model` object ever reaches this module. Write tools, if ever added, become
// new methods here plus new catalogue entries.

/// How a speaker's name was decided, from `SpeakerLabelState`.
public enum MCPNameStatus: String, Sendable, Equatable { case named, autoLabelled, suggested, unnamed }

public struct MCPSpeaker: Sendable, Equatable {
    public var key: SpeakerKey
    public var ordinal: Int
    public var name: String             // profile name → nameSnapshot → "Speaker N"
    public var status: MCPNameStatus
    public var suggestedName: String?   // .suggested only: VoiceProfile.name for suggestedProfileID
    public var isUser: Bool             // profile?.isMe ?? false
    /// Who the name comes from when not the user: the sender of a shared recording.
    public var namedBy: String?
    public init(key: SpeakerKey, ordinal: Int, name: String, status: MCPNameStatus, suggestedName: String? = nil,
                isUser: Bool = false, namedBy: String? = nil) {
        self.key = key; self.ordinal = ordinal; self.name = name; self.status = status
        self.suggestedName = suggestedName; self.isUser = isUser; self.namedBy = namedBy
    }
}

/// The first transcript line that matched a search, cut to about 160 characters.
public struct MCPSnippet: Sendable, Equatable {
    public var start: Double
    public var speaker: String?
    public var text: String
    public init(start: Double, speaker: String?, text: String) { self.start = start; self.speaker = speaker; self.text = text }
}

/// One action item of a generated summary: what to do and, when the model named one, who.
public struct MCPActionItem: Sendable, Equatable {
    public var text: String
    public var owner: String?
    public init(text: String, owner: String? = nil) { self.text = text; self.owner = owner }
}

/// `count` action items under one topic, from where the run before it ends.
public struct MCPActionGroup: Sendable, Equatable {
    public var title: String?
    public var count: Int
    public init(title: String?, count: Int) { self.title = title; self.count = count }
}

/// A recording's summary as Claude reads it (`summaries.md` "Decisions: Claude access"): only a ready summary, made
/// by a model on one of the user's devices, or on the sender's for a shared recording (`writtenBy`). A declined, newer or unreadable summary is never one of these.
public struct MCPGeneratedSummary: Sendable, Equatable {
    public var overview: String
    public var keyPoints: [String]
    /// The details under each key point, by index (may be shorter than `keyPoints`; empty when the points are flat).
    public var keyPointDetails: [[String]]
    public var decisions: [String]
    public var actionItems: [MCPActionItem]
    /// The action items' topics as runs over `actionItems` (a nil title: a run with no topic); empty when flat.
    public var actionGroups: [MCPActionGroup]
    /// The kind of device that made it ("Mac", "iPhone", "iPad"), from the summary's own provenance; nil when this
    /// build does not know the channel.
    public var madeOn: String?
    /// Names of the auto-labelled speakers that have a line in the recording's current summary inputs, in speaker
    /// order, each once: the names the summary may repeat. Worked out from the speakers as they are now, so for an
    /// out-of-date summary they may not be the names it used (`outOfDate` says so).
    public var autoNames: [String]
    /// The transcript or a speaker name changed after the summary was written (its inputs hash is not the current
    /// one), so it may say things, and name people, differently from the transcript.
    public var outOfDate: Bool
    /// Part of the conversation was left out of the summary (`RecordingSummary.partial`).
    public var partial: Bool
    /// Whose device made it when not one of the user's: the sender of a shared recording.
    public var writtenBy: String?
    public init(overview: String, keyPoints: [String] = [], keyPointDetails: [[String]] = [], decisions: [String] = [],
                actionItems: [MCPActionItem] = [], actionGroups: [MCPActionGroup] = [], madeOn: String? = nil, autoNames: [String] = [],
                outOfDate: Bool = false, partial: Bool = false, writtenBy: String? = nil) {
        self.overview = overview; self.keyPoints = keyPoints; self.keyPointDetails = keyPointDetails
        self.decisions = decisions; self.actionItems = actionItems; self.actionGroups = actionGroups
        self.madeOn = madeOn; self.autoNames = autoNames; self.outOfDate = outOfDate; self.partial = partial
        self.writtenBy = writtenBy
    }
}

public struct MCPRecordingSummary: Sendable, Equatable {
    public var id: UUID
    /// The typed title, else the automatic title, else the date (`Recording.displayTitle`).
    public var title: String
    /// The title is the automatic one a model wrote (no typed title).
    public var titleIsAuto: Bool
    public var createdAt: Date
    public var duration: Double
    /// The recording's tag names in display order (by name, case ignored), one per name; empty when it has none.
    public var tags: [String]
    /// The readable space the recording is in; nil for none and for shared copies.
    public var space: String?
    public var language: String?
    public var device: String?          // "iPhone"/"iPad"/"Mac"
    public var speakers: [MCPSpeaker]   // ordinal order
    public var snippet: MCPSnippet?
    /// The ready summary, if any.
    public var generated: MCPGeneratedSummary?
    /// The sender's name for a recording someone else shared with the user; nil for the user's own.
    public var sharedBy: String?
    /// Shared with its summary only: there is no transcript and no speaker.
    public var summaryOnly: Bool
    public init(id: UUID, title: String, titleIsAuto: Bool = false, createdAt: Date, duration: Double, tags: [String] = [],
                space: String? = nil, language: String? = nil, device: String? = nil, speakers: [MCPSpeaker] = [], snippet: MCPSnippet? = nil,
                generated: MCPGeneratedSummary? = nil, sharedBy: String? = nil, summaryOnly: Bool = false) {
        self.id = id; self.title = title; self.titleIsAuto = titleIsAuto; self.createdAt = createdAt
        self.duration = duration; self.tags = tags; self.space = space; self.language = language; self.device = device
        self.speakers = speakers; self.snippet = snippet; self.generated = generated
        self.sharedBy = sharedBy; self.summaryOnly = summaryOnly
    }
}

/// `terms` are lowercased; `from` is inclusive and `to` exclusive. `tag` is a whole tag name as Claude gave it,
/// trimmed: the library matches it ignoring case, by the same key that merges same-name tags.
public struct MCPRecordingQuery: Sendable, Equatable {
    public var terms: [String]
    public var speaker: String?
    public var from: Date?
    public var to: Date?
    public var tag: String?
    public var offset: Int
    public var limit: Int
    public init(terms: [String] = [], speaker: String? = nil, from: Date? = nil, to: Date? = nil, tag: String? = nil,
                offset: Int = 0, limit: Int = 20) {
        self.terms = terms; self.speaker = speaker; self.from = from; self.to = to; self.tag = tag
        self.offset = offset; self.limit = limit
    }
}

/// One page of matches, newest first; `total` counts every match, not just this page.
public struct MCPRecordingPage: Sendable {
    public var items: [MCPRecordingSummary]
    public var total: Int
    /// Set only when the query's `tag` names no tag at all: every tag's name in display order (empty when the library
    /// has none), so the reply can show Claude the names it could have meant. nil when the tag exists, even if no
    /// finished recording carries it, and when the query had no tag.
    public var knownTags: [String]?
    public init(items: [MCPRecordingSummary], total: Int, knownTags: [String]? = nil) {
        self.items = items; self.total = total; self.knownTags = knownTags
    }
}

public struct MCPTranscript: Sendable {
    public var summary: MCPRecordingSummary
    public var document: TranscriptDocument
    public init(summary: MCPRecordingSummary, document: TranscriptDocument) { self.summary = summary; self.document = document }
}

/// Read-only access to the user's finished (`.ready`) recordings and the recordings others share with them.
public protocol MCPLibrary: Sendable {
    func recordings(_ q: MCPRecordingQuery) async throws -> MCPRecordingPage
    func transcript(id: UUID) async throws -> MCPTranscript?   // nil: missing or not .ready
}
