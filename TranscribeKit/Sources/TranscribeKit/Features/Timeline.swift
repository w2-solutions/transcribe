import Foundation
import TranscribeCore

// The home timeline (redesign of 2026-12-16, `home-timeline.md` "The timeline"; boards Main and A2-Mac): one list from
// the library and, under All only, the copies others share with this account (a read-only union; nothing is copied),
// newest first, grouped by Day, Week, Month or Year (decision 7: grouping, never a filter).
//
// SKELETON (workstream 0.3): names and signatures are final; the bodies are stubs that tranche 1.1 fills, with
// `TimelineModelTests`.

/// How the timeline is grouped (decision 7). Remembered per device (`AppSettings.timelineGrouping`), never synced.
public enum TimelineGrouping: String, Sendable, CaseIterable, Codable {
    case day, week, month, year

    /// The segmented control's title: "Day", "Week", "Month", "Year".
    public var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }
}

/// Whose recordings the list shows (the ⋯ menu's "Show: Everything / Mine / Shared with me" under All, and Search's
/// Whose): everything, the user's own, or the copies others share with this account. Default `.all`.
public enum WhoseFilter: String, Sendable, CaseIterable, Codable {
    case all, mine, sharedWithMe
}

/// Which recordings the timeline is about: All (the library and, under All only, shared copies), one space's own
/// recordings, or the library's recordings in no space (Manage spaces' "No space" row).
public enum TimelineScope: Hashable, Sendable {
    case all
    case space(UUID)
    case noSpace
}

/// One of the user's own recordings as the timeline needs it (read from the store on the main actor).
public struct TimelineRecording: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var createdAt: Date
    /// The title shown: a typed title, else the automatic title, else the date title.
    public var title: String
    public var duration: TimeInterval
    /// The summary's overview when there is one, else the transcript preview.
    public var preview: String
    /// The recording's space (`Recording.spaceID`), nil when in none (or naming a space not here).
    public var spaceID: UUID?
    public var tagIDs: [UUID]
    /// Its speakers, for the people stack and the people line.
    public var speakers: [RowSpeaker]
    public var isUnseen: Bool

    public init(id: UUID, createdAt: Date, title: String, duration: TimeInterval, preview: String, spaceID: UUID? = nil,
                tagIDs: [UUID] = [], speakers: [RowSpeaker] = [], isUnseen: Bool = false) {
        self.id = id; self.createdAt = createdAt; self.title = title; self.duration = duration; self.preview = preview
        self.spaceID = spaceID; self.tagIDs = tagIDs; self.speakers = speakers; self.isUnseen = isUnseen
    }
}

/// One entry of the timeline: the user's own recording, or a copy someone shares with this account (never in a space,
/// decision 4).
public enum TimelineItem: Equatable, Sendable, Identifiable {
    case own(TimelineRecording)
    case shared(SharedItem, senderName: String)

    /// "recording:<uuid>" or "shared:<copy key>".
    public var id: String {
        switch self {
        case .own(let r): "recording:\(r.id.uuidString)"
        case .shared(let item, _): "shared:\(item.key)"
        }
    }

    /// When it was recorded (a shared copy by the time it was recorded, not received).
    public var createdAt: Date {
        switch self {
        case .own(let r): r.createdAt
        case .shared(let item, _): item.createdAt
        }
    }

    public var title: String {
        switch self {
        case .own(let r): r.title
        case .shared(let item, _): item.title ?? ""
        }
    }

    public var isShared: Bool {
        if case .shared = self { return true }
        return false
    }
}

/// A row as drawn: the item and its gutter (`home-timeline.md` "A row").
public struct TimelineRow: Equatable, Sendable, Identifiable {
    public var item: TimelineItem
    /// The gutter's time: "2:24 pm" (Day), "Wed 2:24 pm" (Week), "16 Dec" (Month and Year).
    public var time: String
    /// The space's name under the time, only under All and only for the user's own recordings in a space.
    public var spaceName: String?

    public var id: String { item.id }

    public init(item: TimelineItem, time: String, spaceName: String? = nil) {
        self.item = item; self.time = time; self.spaceName = spaceName
    }
}

/// A section of the timeline: its heading ("Today", "Yesterday", "Thu 10 Dec", "This week", "December", "2026") and rows.
public struct TimelineSection: Equatable, Sendable, Identifiable {
    /// The start of the section's day, week, month or year.
    public var start: Date
    public var heading: String
    public var rows: [TimelineRow]

    public var id: Date { start }
    /// The count shown at the right of every heading but the first.
    public var count: Int { rows.count }

    public init(start: Date, heading: String, rows: [TimelineRow]) {
        self.start = start; self.heading = heading; self.rows = rows
    }
}

/// Builds the timeline. Pure.
public enum TimelineModel {
    /// The items in scope, newest first: the user's own recordings (one space's, or those in no space, or all), and
    /// under `.all` the shared copies too, as `whose` allows. Shared copies are never in a space.
    ///
    /// SKELETON: returns no items (tranche 1.1).
    public static func items(own: [TimelineRecording], shared: [TimelineItem], scope: TimelineScope,
                             whose: WhoseFilter) -> [TimelineItem] {
        []
    }

    /// The items in sections by `grouping`, headings in the given calendar and locale relative to `now`.
    ///
    /// SKELETON: returns no sections (tranche 1.1).
    public static func sections(_ items: [TimelineItem], grouping: TimelineGrouping, scope: TimelineScope,
                                spaceNames: [UUID: String], now: Date, calendar: Calendar,
                                locale: Locale) -> [TimelineSection] {
        []
    }
}
