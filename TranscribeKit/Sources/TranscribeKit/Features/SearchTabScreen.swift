import Foundation
import SwiftData
import TranscribeCore

// The iPhone Search tab's screen logic (redesign of 2026-12-16, `home-timeline.md` "Search"; board A2-iPhone-Search;
// tranche 2.3): when Search takes the switcher's space again, when it shows results instead of the sections of pills,
// and the results themselves as timeline rows under the home's date headings, each with what opening it and marking
// its match need.
// The query and the pills are `SearchTabQuery` and `SearchTabModel` (tranche 1.5); this only puts them together for the
// screen. Nothing is stored: the search lives in the screen's state, per device, and is gone at the next launch.

/// The space Search last opened with (the switcher's selection then; nil is All).
public struct SearchTabOpening: Equatable, Sendable {
    public var spaceID: UUID?

    public init(spaceID: UUID?) { self.spaceID = spaceID }

    /// The query Search opens with: the space as its one chip.
    public var query: SearchTabQuery { .opening(selectedSpace: spaceID) }
}

/// One result: its timeline row, its place in the list, and what it was made from.
public struct SearchTabResult: Identifiable {
    public var row: TimelineRow
    /// Counted from 0 across the sections (`search.result.<i>`).
    public var index: Int
    /// The user's own recording (nil for a shared copy).
    public var recording: Recording?
    /// A copy shared with this account (nil for an own recording).
    public var shared: SearchSharedCopy?

    public var id: String { row.id }

    public init(row: TimelineRow, index: Int, recording: Recording? = nil, shared: SearchSharedCopy? = nil) {
        self.row = row; self.index = index; self.recording = recording; self.shared = shared
    }

    /// The keyword's excerpt for line 2, the match marked, or nil to show the usual preview: an own recording's from
    /// what Find in transcript reaches (`KeywordExcerptCache`, ready recordings only, fillers left out when the
    /// transcript hides them); a shared copy's from its transcript, within one turn.
    @MainActor public func excerpt(keyword: String, hideFillers: Bool) -> KeywordExcerpt? {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return nil }
        if let recording {
            guard recording.stage == .ready else { return nil }
            return KeywordExcerptCache.shared.excerpt(for: recording, keyword: term, hideFillers: hideFillers)
        }
        return shared?.excerpt(keyword: term)
    }

    /// The keyword's first match in the row's title, for the marked title; nil without one.
    public func titleMatch(keyword: String) -> Range<String.Index>? {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return nil }
        return SearchFold.firstRange(of: term, in: row.title)
    }
}

/// One day of results.
public struct SearchTabResultSection: Identifiable {
    /// "Today", "Yesterday", "Monday", "Last week", "November" (`TimelineDateSections`).
    public var heading: String
    public var start: Date
    public var results: [SearchTabResult]

    public var id: Date { start }
    public var count: Int { results.count }

    public init(heading: String, start: Date, results: [SearchTabResult]) {
        self.heading = heading; self.start = start; self.results = results
    }
}

/// The results under the home's relative date headings, newest first.
public struct SearchTabResults {
    public var sections: [SearchTabResultSection]

    public init(sections: [SearchTabResultSection] = []) { self.sections = sections }

    public var count: Int { sections.reduce(0) { $0 + $1.count } }
    public var isEmpty: Bool { sections.isEmpty }
}

public enum SearchTabScreen {
    /// When the tab appears: the opening to apply, or nil to keep the search as it is. Search takes the switcher's
    /// space as a chip the first time it opens and whenever the switcher's selection changed since it last did (the
    /// search starts over then); coming back with the same selection keeps the chips and the words.
    public static func reopen(lastOpened: SearchTabOpening?, selectedSpace: UUID?) -> SearchTabOpening? {
        guard let lastOpened, lastOpened.spaceID == selectedSpace else { return SearchTabOpening(spaceID: selectedSpace) }
        return nil
    }

    /// Whether Search shows results rather than what it offers before typing: once words are typed, or a chip is on
    /// beyond the space it opened with. The switcher's space alone keeps the sections of pills, so Search never opens
    /// on a list.
    public static func showsResults(_ query: SearchTabQuery, keyword: String, opening: SearchTabOpening?) -> Bool {
        if !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard query.hasFilterChips else { return false }
        var chips = query
        chips.searchText = ""
        var opened = opening?.query ?? SearchTabQuery()
        opened.searchText = ""
        return chips != opened
    }

    /// Whether the results for `next` can only be among the results for `previous`, so a search for `next` may look
    /// only at what `previous` found (typing on: "sur" → "surv"). True when both are words (trimmed, not empty) and
    /// `next` contains `previous`, case and diacritics ignored: every match Search makes (a title, a transcript, a
    /// speaker's or sender's name, a tag's or space's name) is "contains", so whatever contains `next` contains
    /// `previous` too. The rest of the query and the library must be unchanged; the caller checks that.
    public static func narrows(from previous: String, to next: String) -> Bool {
        let old = previous.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !old.isEmpty, !new.isEmpty else { return false }
        return SearchFold.contains(new, old)
    }

    /// Recordings per space, for the space suggestions' ranking and count ("Space, Work, 3 recordings").
    public static func spaceCounts(_ spaceIDs: [UUID?]) -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        for case let id? in spaceIDs { out[id, default: 0] += 1 }
        return out
    }

    /// The results for the query and the keyword (the field's applied words): the user's own recordings
    /// (`SearchTabQuery.ownResults`, the keyword also finding a space by name) and, as `admitsShared` allows, the shared
    /// copies (`sharedResults`), as timeline rows under the home's relative date headings, newest first
    /// (`TimelineModel.sections(… scope: .all …)`: the gutter names an own recording's space; a copy names its sender).
    ///
    /// - Parameters:
    ///   - folders: every tag and space (`Folder`); tags of kind tag filter, spaces name.
    ///   - shared: every copy shared with this account (`SearchSharedCopy.make`, built when `Sharing.store` changes).
    ///   - senderSlots: a sender's colour by owner key, when the sender is linked to a voice.
    @MainActor
    public static func results(query: SearchTabQuery, keyword: String, recordings: [Recording], folders: [Folder],
                               profiles: [VoiceProfile], shared: [SearchSharedCopy],
                               environment: SearchEnvironment, locale: Locale = .current,
                               senderSlots: [String: Int] = [:],
                               rows: SearchTabRowCache? = nil) -> SearchTabResults {
        var q = query
        q.searchText = keyword
        let plainTags = Spaces.plainTags(folders)
        let tagsByID = Dictionary(plainTags.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let spaceNames = Dictionary(Spaces.items(folders).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })

        let own = q.ownResults(recordings, tags: plainTags, profiles: profiles, spaceNames: spaceNames,
                               environment: environment)
        let ownByID = Dictionary(own.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let timeline = own.map { r -> TimelineRecording in
            if let rows { return rows.row(for: r, tagsByID: tagsByID) }
            return SearchTabRowCache.make(r, tagsByID: tagsByID)
        }
        let copies = q.sharedResults(shared, environment: environment)
        let copiesByKey = Dictionary(copies.map { ($0.item.key, $0) }, uniquingKeysWith: { a, _ in a })

        let items = q.items(own: timeline, shared: copies)
        let calendar = TimelineModel.calendar(timeZone: environment.calendar.timeZone, locale: locale)
        let sections = TimelineModel.sections(items, scope: .all, spaceNames: spaceNames,
                                              now: environment.now, calendar: calendar, locale: locale,
                                              senderSlots: senderSlots)
        var next = 0
        let out = sections.map { section -> SearchTabResultSection in
            let results = section.rows.map { row -> SearchTabResult in
                defer { next += 1 }
                switch row.item {
                case .own(let r):
                    return SearchTabResult(row: row, index: next, recording: ownByID[r.id])
                case .shared(let item, _):
                    return SearchTabResult(row: row, index: next, shared: copiesByKey[item.key])
                }
            }
            return SearchTabResultSection(heading: section.heading, start: section.start, results: results)
        }
        return SearchTabResults(sections: out)
    }
}

/// The timeline rows of the user's own recordings, kept between searches while the library does not change, so
/// choosing a chip or typing a letter does not read every result's speakers, preview and summary again (2026-12-17,
/// Search on the iPhone felt slow; `search-tab.md`). The screen empties it whenever the library saves.
@MainActor
public final class SearchTabRowCache {
    private var rows: [UUID: TimelineRecording] = [:]

    public init() {}

    /// How many rows it holds (tests).
    public var count: Int { rows.count }

    public func removeAll() { rows.removeAll(keepingCapacity: true) }

    /// The recording's row, made once.
    public func row(for recording: Recording, tagsByID: [UUID: Folder]) -> TimelineRecording {
        if let row = rows[recording.id] { return row }
        let row = Self.make(recording, tagsByID: tagsByID)
        rows[recording.id] = row
        return row
    }

    /// The row as `SearchTabScreen.results` makes it.
    static func make(_ recording: Recording, tagsByID: [UUID: Folder]) -> TimelineRecording {
        let overview = recording.stage == .ready ? SummaryPreviewCache.shared.overview(for: recording) : nil
        return TimelineRecording(recording, overview: overview, tagIDs: recording.tags(resolvingIn: tagsByID).map(\.id))
    }
}
