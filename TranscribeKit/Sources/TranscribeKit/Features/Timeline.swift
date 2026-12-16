import Foundation
import TranscribeCore

// The home timeline (redesign of 2026-12-16, `home-timeline.md` "The timeline"; boards Main and A2-Mac): one list from
// the library and, under All only, the copies others share with this account (a read-only union; nothing is copied),
// newest first, grouped by Day, Week, Month or Year (decision 7: grouping, never a filter).
//
// Built in tranche 1.1 (`TimelineModelTests`). Everything here is pure: the clock, calendar and locale come in, so the
// headings are deterministic in tests. The row's wording (time, duration, people line, sender) is in
// `TimelineRow` and `TimelinePeople`; the view only lays it out.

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

/// One of the user's own recordings as the timeline needs it (read from the store on the main actor; see
/// `init(_:overview:tagIDs:askCandidates:)`).
public struct TimelineRecording: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var createdAt: Date
    /// The title shown: a typed title, else the automatic title, else the date title.
    public var title: String
    public var duration: TimeInterval
    /// The summary's overview when there is one, else the transcript preview.
    public var preview: String
    /// The recording's space (`Recording.spaceID`), nil when in none. A space that is not here (deleted, or not yet
    /// synced) counts as none when `TimelineModel.items` is given the spaces that exist.
    public var spaceID: UUID?
    /// The recording's tags (never its space), in display order (`Recording.tags(resolvingIn:)`): the row shows the
    /// first and "+N".
    public var tagIDs: [UUID]
    /// Its speakers, for the people stack and the people line.
    public var speakers: [RowSpeaker]
    public var isUnseen: Bool
    /// Its speakers as the inline ask reads them (`RowAsk.resolve`); empty when nothing could be asked.
    public var askCandidates: [RowAsk.Candidate]

    public init(id: UUID, createdAt: Date, title: String, duration: TimeInterval, preview: String, spaceID: UUID? = nil,
                tagIDs: [UUID] = [], speakers: [RowSpeaker] = [], isUnseen: Bool = false,
                askCandidates: [RowAsk.Candidate] = []) {
        self.id = id; self.createdAt = createdAt; self.title = title; self.duration = duration; self.preview = preview
        self.spaceID = spaceID; self.tagIDs = tagIDs; self.speakers = speakers; self.isUnseen = isUnseen
        self.askCandidates = askCandidates
    }
}

public extension TimelineRecording {
    /// A stored recording as the timeline needs it.
    ///
    /// - Parameters:
    ///   - overview: the ready summary's overview, `SummaryPreviewCache.shared.overview(for:)` (its LRU holds 128; a
    ///     library much bigger than that decodes the rest on every rebuild, see `home-timeline.md` "Performance").
    ///   - tagIDs: the recording's tags in display order, `recording.tags(resolvingIn:).map(\.id)`.
    ///   - askCandidates: the speakers for the inline ask (`RowAsk.Candidate`), built where the suggested names are
    ///     known; empty asks nothing.
    @MainActor init(_ recording: Recording, overview: String?, tagIDs: [UUID],
                    askCandidates: [RowAsk.Candidate] = []) {
        let preview = LibraryCardPreview.make(previewText: recording.previewText, overview: overview,
                                              stage: recording.stage, noSpeech: recording.noSpeech,
                                              queueReason: recording.queueReason)
        self.init(id: recording.id, createdAt: recording.createdAt, title: recording.displayTitle,
                  duration: recording.duration, preview: preview.text, spaceID: recording.spaceID, tagIDs: tagIDs,
                  speakers: LibraryRowText.rowSpeakers(of: recording), isUnseen: recording.hasUnseenResult,
                  askCandidates: askCandidates)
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

/// One disc of a row's people stack: a named person (a filled disc in a tint of their colour with their initial) or a
/// voice not named (a dashed disc in its slot colour with "?").
public struct TimelinePerson: Equatable, Sendable {
    /// The person's name; nil for a voice not named (unnamed or only suggested).
    public var name: String?
    /// "K" for Karan, "?" for a voice not named.
    public var initial: String
    /// The colour slot it is drawn in (`SpeakerPalette`); nil when unknown.
    public var slot: Int?
    public var profileID: UUID?

    public init(name: String?, initial: String, slot: Int?, profileID: UUID?) {
        self.name = name; self.initial = initial; self.slot = slot; self.profileID = profileID
    }

    public var isNamed: Bool { name != nil }
}

/// A shared copy's sender as its row shows them: "From Sam" in the sender's colour, after a disc with their initial.
public struct TimelineSender: Equatable, Sendable {
    public var name: String
    /// "S".
    public var initial: String
    /// The sender's colour slot: their linked voice's colour, else slot 1 (orange, as the board draws Sam).
    public var slot: Int

    public init(name: String, initial: String, slot: Int) {
        self.name = name; self.initial = initial; self.slot = slot
    }

    /// The slot of a sender who is not linked to a voice.
    public static let defaultSlot = 1

    /// "From Sam".
    public var marker: String { SharingCopy.from([name]) }
}

/// A row as drawn: the item, its gutter and the card's text (`home-timeline.md` "A row").
public struct TimelineRow: Equatable, Sendable, Identifiable {
    public var item: TimelineItem
    /// The gutter's time: "2:24 pm" (Day), "Wed 2:24 pm" (Week), "16 Dec" (Month and Year).
    public var time: String
    /// The space's name under the time, only under All and only for the user's own recordings in a space.
    public var spaceName: String?
    /// The title: the item's, or for a shared copy sent without one its date ("Thu 10 Dec · 2:24 pm").
    public var title: String
    /// "27 min", "1 h 4 min", "45 s" (`TimelineRow.duration(_:)`).
    public var duration: String
    /// Line 2: the summary's overview, else the transcript's start (a shared copy's `SharedItem.preview`).
    public var preview: String
    /// The people stack, at most `TimelinePeople.maxDiscs`; empty for a shared copy.
    public var people: [TimelinePerson]
    /// The people line as parts (each named person in their colour); joined it is `peopleLine`. Empty for a shared copy.
    public var peopleParts: [RowSpeakerPart]
    /// The recording's tags in display order (the card shows `primaryTagID` and "+`moreTagCount`"); empty for a shared
    /// copy.
    public var tagIDs: [UUID]
    /// The accent dot (label "New").
    public var isUnseen: Bool
    /// A shared copy's sender ("From Sam"); nil for the user's own recording.
    public var sender: TimelineSender?
    /// The inline ask ("Is this Priya?"), from `RowAsk.resolve`; nil for none and for a shared copy.
    public var ask: RowAsk?

    public var id: String { item.id }

    /// The row of `item`; every text of the card follows from it.
    ///
    /// - Parameters:
    ///   - senderSlot: a shared copy's sender colour (their linked voice's), nil for `TimelineSender.defaultSlot`.
    ///   - locale, timeZone: for the date title of a shared copy sent without a title.
    public init(item: TimelineItem, time: String, spaceName: String? = nil, senderSlot: Int? = nil,
                locale: Locale = .current, timeZone: TimeZone = .current) {
        self.item = item; self.time = time; self.spaceName = spaceName
        switch item {
        case .own(let r):
            title = r.title
            duration = Self.duration(r.duration)
            preview = r.preview
            people = TimelinePeople.stack(r.speakers)
            peopleParts = TimelinePeople.parts(r.speakers)
            tagIDs = r.tagIDs
            isUnseen = r.isUnseen
            sender = nil
            ask = r.askCandidates.isEmpty ? nil : RowAsk.resolve(recordingID: r.id, speakers: r.askCandidates)
        case .shared(let s, let senderName):
            let typed = s.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            title = typed.isEmpty ? DisplayFormat.cardDate(s.createdAt, locale: locale, timeZone: timeZone) : typed
            duration = Self.duration(s.duration)
            preview = s.preview
            people = []
            peopleParts = []
            tagIDs = []
            isUnseen = s.isUnseen
            let name = TimelinePeople.senderName(senderName)
            sender = TimelineSender(name: name, initial: TimelinePeople.initial(name),
                                    slot: senderSlot ?? TimelineSender.defaultSlot)
            ask = nil
        }
    }

    /// "Karan and Liam", "Liam and 1 other", "2 voices"; "" for none.
    public var peopleLine: String { peopleParts.map(\.string).joined() }
    /// The one tag chip the card shows.
    public var primaryTagID: UUID? { tagIDs.first }
    /// The "+N" after the chip (0 shows nothing).
    public var moreTagCount: Int { Swift.max(0, tagIDs.count - 1) }
    /// The row's accessibility value and kind: "recording" or "shared".
    public var kind: String { item.isShared ? "shared" : "recording" }

    /// What VoiceOver reads for the card: "Physio appointment, 27 minutes, Liam and 1 other, tagged Health, shared
    /// with Sam." or "From Sam, Quote for the deck, 18 minutes." `tagNames` are the recording's tag titles in display
    /// order; `sharedWith` the people the user's own recording is shared with (`SharingIndex.sharedWith`, the row's
    /// marker in `sharing-ui.md` "Markers"). A shared copy reads neither.
    public func accessibilitySummary(tagNames: [String] = [], sharedWith: [String] = []) -> String {
        let spoken = DisplayFormat.spokenDuration(item.isShared ? sharedDuration : ownDuration)
        let body = LibraryRowText.accessibilitySummary(title: title, spokenDuration: spoken, speakers: peopleLine,
                                                       tags: item.isShared ? [] : tagNames, isNew: false,
                                                       sharedWith: item.isShared ? [] : sharedWith)
        guard let sender else { return body }
        return sender.marker + ", " + body
    }

    private var ownDuration: TimeInterval {
        if case .own(let r) = item { return r.duration }
        return 0
    }

    private var sharedDuration: TimeInterval {
        if case .shared(let s, _) = item { return s.duration }
        return 0
    }

    /// A recording's length on its card, rounded down: "45 s" under a minute, "27 min", "1 h", "1 h 4 min".
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = seconds.isFinite ? Swift.max(0, Int(seconds.rounded(.down))) : 0
        if s < 60 { return "\(s) s" }
        let minutes = s / 60
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}

/// A section of the timeline: its heading ("Today", "Yesterday", "Thu 10 Dec", "This week", "December", "2026") and rows.
public struct TimelineSection: Equatable, Sendable, Identifiable {
    /// The start of the section's day, week, month or year.
    public var start: Date
    public var heading: String
    public var rows: [TimelineRow]

    public var id: Date { start }
    /// The count shown at the right of every heading but the first (the first shows the Group by control).
    public var count: Int { rows.count }

    public init(start: Date, heading: String, rows: [TimelineRow]) {
        self.start = start; self.heading = heading; self.rows = rows
    }
}

/// What the timeline says when it has nothing to show (`home-timeline.md` "Empty").
public struct TimelineEmptyState: Equatable, Sendable {
    public var title: String
    public var message: String?

    public init(title: String, message: String?) {
        self.title = title; self.message = message
    }
}

/// The people stack and the people line of a row (`home-timeline.md` "A row", line 3). Pure.
///
/// Who counts: every named or recognised person (one entry per person: two speakers labelled with the same voice are
/// one person, their speaking time added), and every voice not named (unnamed or only suggested) with enough clean
/// speech to identify (`MatchPolicy.minIdentifySeconds`, as `LibraryRowText`). Named people come first, each group by
/// speaking time (most first; ties by order of first speaking), so the stack reads like the line.
public enum TimelinePeople {
    /// The most discs the stack shows (no "+N" disc after them).
    public static let maxDiscs = 3
    /// The most names the line prints when it names everyone ("Karan, Liam and Priya").
    public static let maxNamesWhenAll = 3

    /// The stack's discs, at most `maxDiscs`.
    public static func stack(_ speakers: [RowSpeaker]) -> [TimelinePerson] {
        let c = counted(speakers)
        let named = c.named.map { TimelinePerson(name: $0.name, initial: initial($0.name), slot: $0.slot,
                                                 profileID: $0.profileID) }
        let voices = c.unnamed.map { TimelinePerson(name: nil, initial: "?", slot: $0.slot, profileID: nil) }
        return Array((named + voices).prefix(maxDiscs))
    }

    /// "Karan and Liam", "Liam and 1 other", "Karan, Liam and Priya", "Karan, Liam and 2 others", "1 voice",
    /// "2 voices", or "" with nobody to count.
    public static func line(_ speakers: [RowSpeaker]) -> String {
        parts(speakers).map(\.string).joined()
    }

    /// `line(_:)` as parts, each named person with their colour slot.
    public static func parts(_ speakers: [RowSpeaker]) -> [RowSpeakerPart] {
        let c = counted(speakers)
        let names = c.named.map { RowSpeakerPart.person(name: $0.name, slot: $0.slot, profileID: $0.profileID) }
        let voices = c.unnamed.count
        if names.isEmpty {
            return voices == 0 ? [] : [.text(voices == 1 ? "1 voice" : "\(voices) voices")]
        }
        if voices == 0, names.count <= maxNamesWhenAll {
            switch names.count {
            case 1: return names
            case 2: return [names[0], .text(" and "), names[1]]
            default: return [names[0], .text(", "), names[1], .text(" and "), names[2]]
            }
        }
        if names.count == 1 { return [names[0], .text(" and \(others(voices))")] }
        return [names[0], .text(", "), names[1], .text(" and \(others(voices + names.count - 2))")]
    }

    /// The first letter of a name, upper-cased ("K"); "?" for a blank name.
    public static func initial(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    /// A sender's shown name: theirs, else "Someone".
    static func senderName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? SharingCopy.someone : trimmed
    }

    private static func others(_ n: Int) -> String { n == 1 ? "1 other" : "\(n) others" }

    /// The people who count, named and not, each in speaking order (most first).
    static func counted(_ speakers: [RowSpeaker]) -> (named: [RowSpeaker], unnamed: [RowSpeaker]) {
        var named: [RowSpeaker] = []
        var index: [String: Int] = [:]
        var unnamed: [RowSpeaker] = []
        for s in speakers {
            if s.isNamed {
                let key = s.profileID.map { "p:" + $0.uuidString } ?? "n:" + s.name
                if let i = index[key] {
                    named[i].cleanSeconds += s.cleanSeconds
                    named[i].ordinal = Swift.min(named[i].ordinal, s.ordinal)
                } else {
                    index[key] = named.count
                    named.append(s)
                }
            } else if s.cleanSeconds >= MatchPolicy.default.minIdentifySeconds {
                unnamed.append(s)
            }
        }
        return (named.sorted(by: bySpeakingTime), unnamed.sorted(by: bySpeakingTime))
    }

    private static func bySpeakingTime(_ a: RowSpeaker, _ b: RowSpeaker) -> Bool {
        if a.cleanSeconds != b.cleanSeconds { return a.cleanSeconds > b.cleanSeconds }
        if a.ordinal != b.ordinal { return a.ordinal < b.ordinal }
        return a.name < b.name
    }
}

/// Builds the timeline. Pure.
public enum TimelineModel {
    /// The items in scope, newest first: the user's own recordings (one space's, or those in no space, or all), and
    /// under `.all` the shared copies too, as `whose` allows. Shared copies are never in a space (decision 4).
    ///
    /// `whose` applies under `.all` only (home's ⋯ menu offers it there only): in a space, or in no space, every own
    /// recording of the scope shows and no shared copy does.
    ///
    /// - Parameters:
    ///   - shared: the copies shared with this account (`sharedItems(_:)`); any `.own` entry here is ignored.
    ///   - spaces: the ids of the spaces that exist; a recording naming any other space counts as in no space (and
    ///     its item carries `spaceID` nil). nil trusts every `spaceID` as given.
    public static func items(own: [TimelineRecording], shared: [TimelineItem], scope: TimelineScope,
                             whose: WhoseFilter, spaces: Set<UUID>? = nil) -> [TimelineItem] {
        var result: [TimelineItem] = []
        let ownAllowed = scope != .all || whose.includes(isShared: false)
        if ownAllowed {
            result.reserveCapacity(own.count)
            for var r in own {
                if let spaces, let id = r.spaceID, !spaces.contains(id) { r.spaceID = nil }
                switch scope {
                case .all: break
                case .space(let id): if r.spaceID != id { continue }
                case .noSpace: if r.spaceID != nil { continue }
                }
                result.append(.own(r))
            }
        }
        if scope == .all, whose.includes(isShared: true) {
            for item in shared where item.isShared { result.append(item) }
        }
        return sortedNewestFirst(result)
    }

    /// The shared copies as timeline items, from the recipient's lists (`SharedListModel.items`, which keeps one copy
    /// per recording and sender), each with its sender's name.
    public static func sharedItems(_ sections: [SharedSection]) -> [TimelineItem] {
        sections.flatMap { section in section.items.map { TimelineItem.shared($0, senderName: section.name) } }
    }

    /// The items in sections by `grouping`, headings in the given calendar and locale relative to `now`.
    ///
    /// One pass over the items (sorted newest first here if they are not already): each item's day, week, month or year
    /// is worked out only when it leaves the current section's interval. The week starts on `calendar.firstWeekday`
    /// (a Gregorian calendar with the user's locale gives the locale's; `calendar(timeZone:locale:)`). Days and years
    /// are the calendar's, in its time zone.
    ///
    /// - Parameters:
    ///   - spaceNames: the existing spaces' names by id, for the gutter under `.all`; a space not in it shows no name.
    ///   - senderSlots: a shared copy's sender colour by owner key (`SharedItem.ownerKey`), when the sender is linked
    ///     to a voice; others use `TimelineSender.defaultSlot`.
    public static func sections(_ items: [TimelineItem], grouping: TimelineGrouping, scope: TimelineScope,
                                spaceNames: [UUID: String], now: Date, calendar: Calendar,
                                locale: Locale, senderSlots: [String: Int] = [:]) -> [TimelineSection] {
        guard !items.isEmpty else { return [] }
        let sorted = isNewestFirst(items) ? items : sortedNewestFirst(items)
        let formats = Formats(calendar: calendar, locale: locale)
        let headings = Headings(grouping: grouping, now: now, calendar: calendar, formats: formats)

        var sections: [TimelineSection] = []
        var current: DateInterval?
        var rows: [TimelineRow] = []
        func close() {
            guard let interval = current, !rows.isEmpty else { return }
            sections.append(TimelineSection(start: interval.start, heading: headings.heading(for: interval),
                                            rows: rows))
            rows = []
        }
        for item in sorted {
            let date = item.createdAt
            if current.map({ !($0.start <= date && date < $0.end) }) ?? true {
                close()
                current = headings.interval(for: date)
            }
            rows.append(row(item, grouping: grouping, scope: scope, spaceNames: spaceNames,
                            senderSlots: senderSlots, formats: formats))
        }
        close()
        return sections
    }

    /// A Gregorian calendar in `timeZone` whose first weekday and names are `locale`'s: Monday for en_AU and en_GB,
    /// Sunday for en_US, or the user's own choice where the locale carries one (`Locale.firstDayOfWeek`). Set
    /// explicitly, so it never depends on whether setting a calendar's locale also moves its first weekday.
    public static func calendar(timeZone: TimeZone = .current, locale: Locale = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        if let first = weekdayNumbers[locale.firstDayOfWeek.rawValue] { calendar.firstWeekday = first }
        return calendar
    }

    /// `Locale.Weekday` raw values as `Calendar` weekday numbers (Sunday = 1).
    private static let weekdayNumbers: [String: Int] = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6,
                                                        "sat": 7]

    /// What the list says with nothing in it: "No recordings yet" (everything, or mine), "Nothing in Work yet" (a
    /// space), "Nothing shared with you yet" (shared with me), "No recordings outside a space" (no space). With the
    /// setup card above it (`setupShown`: an empty library while the speech models get ready or failed to load) "No
    /// recordings yet" has no message: the card already says "You can record now".
    public static func emptyState(scope: TimelineScope, whose: WhoseFilter, spaceName: String? = nil,
                                  platform: DevicePlatform = .current, setupShown: Bool = false) -> TimelineEmptyState {
        switch scope {
        case .space:
            let trimmed = spaceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else { return TimelineEmptyState(title: "Nothing in this space yet", message: nil) }
            let name = trimmed
            return TimelineEmptyState(title: "Nothing in \(name) yet",
                                      message: "Recordings with \(name) people, or made on a device \(name) files, land here.")
        case .noSpace:
            return TimelineEmptyState(title: "No recordings outside a space", message: nil)
        case .all:
            if whose == .sharedWithMe { return TimelineEmptyState(title: "Nothing shared with you yet", message: nil) }
            if setupShown { return TimelineEmptyState(title: "No recordings yet", message: nil) }
            let verb = platform == .mac ? "Click" : "Tap"
            return TimelineEmptyState(title: "No recordings yet",
                                      message: "\(verb) the record button to start. Transcribe works on this \(platform.noun), even offline.")
        }
    }

    // MARK: Rows

    private static func row(_ item: TimelineItem, grouping: TimelineGrouping, scope: TimelineScope,
                            spaceNames: [UUID: String], senderSlots: [String: Int], formats: Formats) -> TimelineRow {
        let time = formats.gutter(item.createdAt, grouping: grouping)
        switch item {
        case .own(let r):
            let name = scope == .all ? r.spaceID.flatMap { spaceNames[$0] } : nil
            return TimelineRow(item: item, time: time, spaceName: name, locale: formats.locale,
                               timeZone: formats.timeZone)
        case .shared(let s, _):
            return TimelineRow(item: item, time: time, spaceName: nil, senderSlot: senderSlots[s.ownerKey],
                               locale: formats.locale, timeZone: formats.timeZone)
        }
    }

    // MARK: Order

    /// Newest first; the same time by id, so the order never depends on the input's.
    private static func comesBefore(_ a: TimelineItem, _ b: TimelineItem) -> Bool {
        if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
        return a.id < b.id
    }

    private static func sortedNewestFirst(_ items: [TimelineItem]) -> [TimelineItem] {
        items.sorted(by: comesBefore)
    }

    private static func isNewestFirst(_ items: [TimelineItem]) -> Bool {
        var i = items.startIndex
        while i + 1 < items.endIndex {
            if comesBefore(items[i + 1], items[i]) { return false }
            i += 1
        }
        return true
    }
}

// MARK: - Dates

/// The formatters one `sections` call uses, made once. Fixed patterns in the app's style (`DisplayFormat`: "Thu 10 Dec",
/// "2:24 pm" with a lower-case am/pm), the names in `locale`.
private struct Formats {
    let calendar: Calendar
    let locale: Locale
    var timeZone: TimeZone { calendar.timeZone }
    private let time: DateFormatter
    private let weekdayTime: DateFormatter
    private let dayMonth: DateFormatter
    private let weekdayDayMonth: DateFormatter
    private let weekdayDayMonthYear: DateFormatter
    private let monthName: DateFormatter
    private let monthNameYear: DateFormatter
    private let shortMonth: DateFormatter

    init(calendar: Calendar, locale: Locale) {
        self.calendar = calendar
        self.locale = locale
        func make(_ pattern: String) -> DateFormatter {
            let f = DateFormatter()
            // The locale first: setting it resets the formatter's calendar to the locale's own.
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.dateFormat = pattern
            return f
        }
        time = make("h:mm a")
        weekdayTime = make("EEE h:mm a")
        dayMonth = make("d MMM")
        weekdayDayMonth = make("EEE d MMM")
        weekdayDayMonthYear = make("EEE d MMM yyyy")
        monthName = make("LLLL")
        monthNameYear = make("LLLL yyyy")
        shortMonth = make("MMM")
    }

    /// The gutter's time: "2:24 pm" (Day), "Wed 2:24 pm" (Week), "16 Dec" (Month, Year).
    func gutter(_ date: Date, grouping: TimelineGrouping) -> String {
        switch grouping {
        case .day: Self.lowerAmPm(time.string(from: date))
        case .week: Self.lowerAmPm(weekdayTime.string(from: date))
        case .month, .year: dayMonth.string(from: date)
        }
    }

    /// "Thu 10 Dec", or "Thu 4 Dec 2025" with the year.
    func day(_ date: Date, withYear: Bool) -> String {
        (withYear ? weekdayDayMonthYear : weekdayDayMonth).string(from: date)
    }

    /// "December", or "December 2025" with the year.
    func month(_ date: Date, withYear: Bool) -> String {
        (withYear ? monthNameYear : monthName).string(from: date)
    }

    /// "7–13 Dec", "30 Nov – 6 Dec", "22–28 Dec 2025", "29 Dec 2025 – 4 Jan 2026" (as Search's date range chips,
    /// `DateRangeFilter.label`): the year once when both days are in one year that is not `thisYear`, on both sides
    /// when they are in two years.
    func range(from first: Date, to last: Date, thisYear: Int) -> String {
        let a = calendar.dateComponents([.year, .month, .day], from: first)
        let b = calendar.dateComponents([.year, .month, .day], from: last)
        let (ay, am, ad) = (a.year ?? 0, a.month ?? 0, a.day ?? 0)
        let (by, bm, bd) = (b.year ?? 0, b.month ?? 0, b.day ?? 0)
        let firstMonth = shortMonth.string(from: first)
        let lastMonth = shortMonth.string(from: last)
        if ay != by { return "\(ad) \(firstMonth) \(ay) – \(bd) \(lastMonth) \(by)" }
        let suffix = by == thisYear ? "" : " \(by)"
        if am == bm { return "\(ad)–\(bd) \(lastMonth)\(suffix)" }
        return "\(ad) \(firstMonth) – \(bd) \(lastMonth)\(suffix)"
    }

    static func lowerAmPm(_ s: String) -> String {
        s.replacingOccurrences(of: "AM", with: "am").replacingOccurrences(of: "PM", with: "pm")
    }
}

/// The section intervals and headings of one grouping, relative to `now`.
private struct Headings {
    let grouping: TimelineGrouping
    let calendar: Calendar
    let formats: Formats
    let thisYear: Int
    /// The start of the interval holding `now` ("Today", "This week").
    let currentStart: Date?
    /// The start of the interval before it ("Yesterday", "Last week"); Day and Week only.
    let previousStart: Date?

    init(grouping: TimelineGrouping, now: Date, calendar: Calendar, formats: Formats) {
        self.grouping = grouping
        self.calendar = calendar
        self.formats = formats
        thisYear = calendar.component(.year, from: now)
        let component = Self.component(grouping)
        currentStart = calendar.dateInterval(of: component, for: now)?.start
        // One unit back from now (not from the start), so a day that starts at 1:00 (a daylight-saving change at
        // midnight) still finds yesterday.
        switch grouping {
        case .day:
            previousStart = calendar.date(byAdding: .day, value: -1, to: now)
                .flatMap { calendar.dateInterval(of: .day, for: $0)?.start }
        case .week:
            previousStart = calendar.date(byAdding: .weekOfYear, value: -1, to: now)
                .flatMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start }
        case .month, .year:
            previousStart = nil
        }
    }

    private static func component(_ grouping: TimelineGrouping) -> Calendar.Component {
        switch grouping {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    /// The day, week, month or year holding `date`.
    func interval(for date: Date) -> DateInterval {
        calendar.dateInterval(of: Self.component(grouping), for: date)
            ?? DateInterval(start: date, duration: 1)
    }

    func heading(for interval: DateInterval) -> String {
        let start = interval.start
        // The interval's last moment names its last day (a week's Sunday, or Saturday where weeks start on Sunday).
        let last = interval.end.addingTimeInterval(-1)
        switch grouping {
        case .day:
            if start == currentStart { return "Today" }
            if start == previousStart { return "Yesterday" }
            return formats.day(start, withYear: calendar.component(.year, from: start) != thisYear)
        case .week:
            if start == currentStart { return "This week" }
            if start == previousStart { return "Last week" }
            return formats.range(from: start, to: last, thisYear: thisYear)
        case .month:
            return formats.month(start, withYear: calendar.component(.year, from: start) != thisYear)
        case .year:
            return String(calendar.component(.year, from: start))
        }
    }
}
