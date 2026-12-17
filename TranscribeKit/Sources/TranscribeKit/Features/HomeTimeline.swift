import Foundation
import TranscribeCore

// The iPhone home's timeline as its list draws it (smooth scrolling, 2026-12-17; `home-scroll.md`): the sections of
// `TimelineModel` with everything each row shows worked out once per rebuild (its place counted across sections, the
// primary tag's chip, the tag names and the people it is shared with for VoiceOver, whether its preview is an overview,
// and VoiceOver's summary), so a row's view only lays them out. `HomeTimelineMemo` keeps the result until something it
// is made from changes; before, `HomeView` worked out the whole timeline from every recording on every draw, and each
// row read the summary cache and built its VoiceOver summary on every draw too.

/// The primary tag's chip on a row: its emoji and title.
public struct HomeTimelineChip: Equatable, Sendable {
    public var emoji: String
    public var title: String

    public init(emoji: String, title: String) {
        self.emoji = emoji
        self.title = title
    }
}

/// What an own recording's row shows besides its `TimelineRow`, read from the store once per rebuild.
public struct HomeTimelineDecoration: Equatable, Sendable {
    /// The primary tag (`row.primaryTagID` resolved); nil without a tag.
    public var chip: HomeTimelineChip?
    /// The recording's tag titles in display order (an untitled tag by its emoji), for VoiceOver.
    public var tagNames: [String]
    /// The preview is the ready summary's overview (not the transcript's start).
    public var hasOverview: Bool

    public init(chip: HomeTimelineChip?, tagNames: [String], hasOverview: Bool) {
        self.chip = chip
        self.tagNames = tagNames
        self.hasOverview = hasOverview
    }
}

/// One row of the list, ready to draw.
public struct HomeTimelineEntry: Equatable, Sendable, Identifiable {
    public var row: TimelineRow
    /// The row's place counted from 0 across sections: `AX.Home.row(index)`.
    public var index: Int
    /// The last row of the list (its rail has no line).
    public var isLast: Bool
    public var chip: HomeTimelineChip?
    public var tagNames: [String]
    /// The people the own recording is shared with (`SharingIndex.sharedNames`), for VoiceOver.
    public var sharedWith: [String]
    /// An own recording's overview, or the sender's for a shared copy (`SharedItem.previewIsOverview`).
    public var hasOverview: Bool
    /// `row.accessibilitySummary(tagNames:sharedWith:)`; the view adds the live status after it.
    public var accessibilitySummary: String

    public var id: String { row.id }

    /// The own recording's id; nil for a shared copy.
    public var recordingID: UUID? {
        if case .own(let r) = row.item { return r.id }
        return nil
    }

    public init(row: TimelineRow, index: Int, isLast: Bool, chip: HomeTimelineChip?, tagNames: [String],
                sharedWith: [String], hasOverview: Bool, accessibilitySummary: String) {
        self.row = row
        self.index = index
        self.isLast = isLast
        self.chip = chip
        self.tagNames = tagNames
        self.sharedWith = sharedWith
        self.hasOverview = hasOverview
        self.accessibilitySummary = accessibilitySummary
    }
}

/// A section of the list: its heading and its entries.
public struct HomeTimelineSection: Equatable, Sendable, Identifiable {
    public var start: Date
    public var heading: String
    /// The section's place from 0: `AX.Home.section(index)`.
    public var index: Int
    public var entries: [HomeTimelineEntry]

    public var id: Date { start }
    public var count: Int { entries.count }

    public init(start: Date, heading: String, index: Int, entries: [HomeTimelineEntry]) {
        self.start = start
        self.heading = heading
        self.index = index
        self.entries = entries
    }
}

/// The whole list.
public struct HomeTimelineContent: Equatable, Sendable {
    public var sections: [HomeTimelineSection]
    /// How many rows there are in all.
    public var total: Int
    /// How many senders have a copy among the rows (UI tests' `TRANSCRIBE_SHARING_WITHDRAW_WHEN=listed`).
    public var sendersShown: Int

    public init(sections: [HomeTimelineSection] = [], total: Int = 0, sendersShown: Int = 0) {
        self.sections = sections
        self.total = total
        self.sendersShown = sendersShown
    }

    public var isEmpty: Bool { sections.isEmpty }
}

public enum HomeTimeline {
    /// The sections as entries: indices counted across sections, the last row marked, each own row with its
    /// decoration (none when `decorations` has no entry for it) and who it is shared with, each shared copy with its
    /// sender's overview flag, and VoiceOver's summary worked out once.
    public static func content(_ sections: [TimelineSection], decorations: [UUID: HomeTimelineDecoration],
                               sharedWith: (UUID) -> [String]) -> HomeTimelineContent {
        let total = sections.reduce(0) { $0 + $1.count }
        var owners = Set<String>()
        var index = 0
        var result: [HomeTimelineSection] = []
        result.reserveCapacity(sections.count)
        for (s, section) in sections.enumerated() {
            var entries: [HomeTimelineEntry] = []
            entries.reserveCapacity(section.rows.count)
            for row in section.rows {
                var chip: HomeTimelineChip?
                var tagNames: [String] = []
                var shared: [String] = []
                var hasOverview = false
                switch row.item {
                case .own(let r):
                    if let decoration = decorations[r.id] {
                        chip = decoration.chip
                        tagNames = decoration.tagNames
                        hasOverview = decoration.hasOverview
                    }
                    shared = sharedWith(r.id)
                case .shared(let item, _):
                    owners.insert(item.ownerKey)
                    hasOverview = item.previewIsOverview
                }
                entries.append(HomeTimelineEntry(
                    row: row, index: index, isLast: index == total - 1, chip: chip, tagNames: tagNames,
                    sharedWith: shared, hasOverview: hasOverview,
                    accessibilitySummary: row.accessibilitySummary(tagNames: tagNames, sharedWith: shared)))
                index += 1
            }
            result.append(HomeTimelineSection(start: section.start, heading: section.heading, index: s,
                                              entries: entries))
        }
        return HomeTimelineContent(sections: result, total: total, sendersShown: owners.count)
    }

    /// The home's list from the library, as `HomeView` drew it before the memo: every recording not being deleted
    /// (`GoneModels`), with its overview when ready, its tags and the inline ask's speakers (less those dismissed with
    /// Not now), and the shared copies given, filtered by `scope` and `whose` and put under relative date headings.
    ///
    /// - Parameters:
    ///   - recordings: the library's recordings (any order).
    ///   - folders: every tag and space; the spaces are read from `spaces`.
    ///   - spaces: the existing spaces (`Spaces.items`), for the gutter's names and which `spaceID`s count.
    ///   - shared: the copies' sections to show (`SharedWithMeCoordinator.sections()`), empty where Show does not
    ///     apply (`HomeScreen.offersWhose`).
    ///   - senderSlots: each sender's colour by owner key (`TimelineSenderColours`).
    ///   - isDismissed: the ask was dismissed with Not now (`AskDismissals.isDismissed`).
    ///   - sharedWith: who an own recording is shared with (`SharingIndex.sharedNames`), asked for shown rows only.
    @MainActor
    public static func build(recordings: [Recording], folders: [Folder], profiles: [VoiceProfile],
                             scope: TimelineScope, whose: WhoseFilter, spaces: [SpaceItem], shared: [SharedSection],
                             senderSlots: [String: Int], isDismissed: (UUID, SpeakerKey) -> Bool,
                             sharedWith: (UUID) -> [String], now: Date, calendar: Calendar,
                             locale: Locale) -> HomeTimelineContent {
        var names: [UUID: String] = [:]
        names.reserveCapacity(profiles.count)
        for profile in profiles where names[profile.id] == nil { names[profile.id] = profile.name }
        var tagsByID: [UUID: Folder] = [:]
        for folder in folders where !folder.isSpace && tagsByID[folder.id] == nil { tagsByID[folder.id] = folder }

        var own: [TimelineRecording] = []
        own.reserveCapacity(recordings.count)
        var decorations: [UUID: HomeTimelineDecoration] = [:]
        decorations.reserveCapacity(recordings.count)
        for recording in recordings {
            guard !GoneModels.isGone(recording) else { continue }
            let ready = recording.stage == .ready
            let overview = ready ? SummaryPreviewCache.shared.overview(for: recording) : nil
            let candidates: [RowAsk.Candidate] = ready ? recording.sortedSpeakers.compactMap { speaker in
                if isDismissed(recording.id, speaker.key) { return nil }
                return RowAsk.Candidate(speaker, suggestedName: speaker.suggestedProfileID.flatMap { names[$0] })
            } : []
            let tags = recording.tags(resolvingIn: tagsByID)
            own.append(TimelineRecording(recording, overview: overview, tagIDs: tags.map(\.id),
                                         askCandidates: candidates))
            if decorations[recording.id] == nil {
                decorations[recording.id] = HomeTimelineDecoration(
                    chip: tags.first.map { HomeTimelineChip(emoji: $0.displayEmoji, title: $0.title) },
                    tagNames: tags.map { $0.title.isEmpty ? $0.displayEmoji : $0.title },
                    hasOverview: overview != nil)
            }
        }
        let items = TimelineModel.items(own: own, shared: TimelineModel.sharedItems(shared), scope: scope,
                                        whose: whose, spaces: Set(spaces.map(\.id)))
        let spaceNames = Dictionary(spaces.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let sections = TimelineModel.sections(items, scope: scope, spaceNames: spaceNames, now: now,
                                              calendar: calendar, locale: locale, senderSlots: senderSlots)
        return content(sections, decorations: decorations, sharedWith: sharedWith)
    }
}

/// The home's list, kept until what it is made from changes (`HomeTimeline.build`). Held in the view's `@State`; it is
/// not observable, so filling it inside `body` never asks for another draw. The key carries everything the list reads
/// that can change: the library's save count (every write is one save of the store's main context, sync's included)
/// and its counts, the day (the headings are relative to today), the place and Show, the shared copies' and the
/// owner's sharing revisions, and the dismissed asks. What a row shows live (its status, the unseen dot, progress) is
/// read by the row itself and is not part of it.
@MainActor
public final class HomeTimelineMemo {
    public struct Key: Equatable, Sendable {
        public var saves: Int
        public var recordings: Int
        public var folders: Int
        public var profiles: Int
        /// The start of today in the calendar the headings use.
        public var day: Date
        public var locale: String
        public var scope: TimelineScope
        public var whose: WhoseFilter
        /// `SharedWithMeCoordinator.revision`; -1 without one.
        public var sharedRevision: Int
        /// `ShareOwnerCoordinator.revision` (who each recording is shared with); -1 without one.
        public var sharingRevision: Int
        public var dismissals: AskDismissalList

        public init(saves: Int, recordings: Int, folders: Int, profiles: Int, now: Date, calendar: Calendar,
                    locale: Locale, scope: TimelineScope, whose: WhoseFilter, sharedRevision: Int,
                    sharingRevision: Int, dismissals: AskDismissalList) {
            self.saves = saves
            self.recordings = recordings
            self.folders = folders
            self.profiles = profiles
            self.day = calendar.startOfDay(for: now)
            self.locale = locale.identifier
            self.scope = scope
            self.whose = whose
            self.sharedRevision = sharedRevision
            self.sharingRevision = sharingRevision
            self.dismissals = dismissals
        }
    }

    private var key: Key?
    private var kept = HomeTimelineContent()
    /// How many times the list was made (tests).
    public private(set) var builds = 0

    public init() {}

    /// The kept list while `key` is the one it was made for; otherwise `make()`'s, kept for `key`.
    public func content(for key: Key, make: () -> HomeTimelineContent) -> HomeTimelineContent {
        if self.key == key { return kept }
        kept = make()
        self.key = key
        builds += 1
        return kept
    }
}
