import Foundation
import TranscribeCore

// The Mac home's decisions (redesign of 2026-12-16, `home-timeline.md` "Mac home"; board A2-Mac), kept out of the views
// in `Apps/Mac/Sources/Home/`: which section shows, what the timeline holds for the switcher and the header's search,
// what it says with nothing in it, what the header's four menus read, and where the arrow keys go. Pure, apart from
// `recording(_:tagsByID:profileNames:)`, which reads a stored recording on the main actor.
//
// On the Mac the header's search narrows the timeline itself (there is no Search tab): the query always runs, and with
// nothing typed or chosen it passes everything, so one path gives the plain timeline and the results. The switcher's
// space is the query's one space (the Mac header has no Spaces menu), so a space never shows shared copies (decision 4).

/// The Mac home's two sections: the header's "Recordings | People" (⌘1, ⌘2).
public enum MacHomePane: String, Sendable, CaseIterable, Hashable {
    case recordings, people

    /// "Recordings", "People".
    public var title: String {
        switch self {
        case .recordings: "Recordings"
        case .people: "People"
        }
    }
}

/// One row of the Mac timeline as the selection and the arrow keys see it.
public enum MacHomeSelectable: Hashable, Sendable {
    /// One of the user's own recordings (`MacSelection.recording`).
    case recording(UUID)
    /// A copy shared with this account (`MacSelection.sharedCopy`), with its sender's owner key.
    case shared(key: String, ownerKey: String)

    /// The timeline item's selectable form.
    public init(_ item: TimelineItem) {
        switch item {
        case .own(let r): self = .recording(r.id)
        case .shared(let s, _): self = .shared(key: s.key, ownerKey: s.ownerKey)
        }
    }
}

/// What the Mac timeline says when it shows nothing.
public enum MacHomeEmpty: Equatable, Sendable {
    /// The timeline's own empty state ("No recordings yet", "Nothing in Work yet", "Nothing shared with you yet").
    case timeline(TimelineEmptyState)
    /// The search found nothing: "Nothing found for “budget” · Karan."
    case noResults(String)
}

public enum MacHomeModel {
    // MARK: Scope and query

    /// The timeline's scope for the switcher's choice (nil is All).
    public static func scope(selectedSpace: UUID?) -> TimelineScope {
        selectedSpace.map { .space($0) } ?? .all
    }

    /// The scope with the switcher's "No space" (space options of 2026-12-18): `.noSpace` wins over a space.
    public static func scope(selectedSpace: UUID?, noSpace: Bool) -> TimelineScope {
        noSpace ? .noSpace : scope(selectedSpace: selectedSpace)
    }

    /// The header's query kept in step with the switcher: the selected space is its one space, All none. Every other
    /// part (keyword, people, tags, When, Whose) is kept.
    public static func query(_ query: SearchTabQuery, selectedSpace: UUID?) -> SearchTabQuery {
        var q = query
        q.spaceIDs = selectedSpace.map { [$0] } ?? []
        return q
    }

    /// Something beyond the switcher narrows the list: a keyword, a person, a sender, a tag, When or Whose.
    public static func isSearching(_ query: SearchTabQuery) -> Bool {
        query.library.hasFilterChips || !query.library.normalisedSearch.isEmpty || query.whose != .all
            || !query.senderKeys.isEmpty
    }

    /// The timeline's sections.
    ///
    /// - Parameters:
    ///   - own: the user's recordings that pass the query in step (`SearchTabQuery.ownResults`, which with nothing
    ///     chosen passes all of them, and with a space chosen only that space's), as the timeline reads them.
    ///   - shared: the shared copies that pass (`SearchTabQuery.sharedResults`; none in a space or under Mine).
    ///   - query: the query in step with the switcher (`query(_:selectedSpace:)`).
    ///   - spaceNames: the existing spaces' names, for the gutter under All.
    ///   - noSpace: the switcher's "No space" (the caller passes only recordings in no space and no shared copy).
    public static func sections(own: [TimelineRecording], shared: [SearchSharedCopy], query: SearchTabQuery,
                                selectedSpace: UUID?, noSpace: Bool = false, spaceNames: [UUID: String],
                                now: Date, calendar: Calendar, locale: Locale,
                                senderSlots: [String: Int] = [:]) -> [TimelineSection] {
        let items = query.items(own: own, shared: shared)
        return TimelineModel.sections(items, scope: scope(selectedSpace: selectedSpace, noSpace: noSpace),
                                      spaceNames: spaceNames, now: now, calendar: calendar, locale: locale,
                                      senderSlots: senderSlots)
    }

    /// What the list says with no rows; nil when it has rows.
    ///
    /// Searching (a keyword, a person, a tag, When, or Mine), it names what was searched ("Nothing found for “budget” ·
    /// Work."), except that Shared with me alone says "Nothing shared with you yet". Otherwise the timeline's own empty
    /// state for the switcher's choice, in the Mac's words ("Click the record button to start…").
    public static func empty(rowCount: Int, query: SearchTabQuery, selectedSpace: UUID?, noSpace: Bool = false,
                             spaceName: String?, chips: [SearchTabChip], platform: DevicePlatform = .mac) -> MacHomeEmpty? {
        guard rowCount == 0 else { return nil }
        guard isSearching(query) else {
            return .timeline(TimelineModel.emptyState(scope: scope(selectedSpace: selectedSpace, noSpace: noSpace),
                                                      whose: .all,
                                                      spaceName: spaceName, platform: platform))
        }
        let onlyShared = query.whose == .sharedWithMe && !query.library.hasFilterChips
            && query.library.normalisedSearch.isEmpty && query.senderKeys.isEmpty
        if onlyShared, selectedSpace == nil, !noSpace {
            return .timeline(TimelineModel.emptyState(scope: .all, whose: .sharedWithMe, platform: platform))
        }
        return .noResults(SearchTabCopy.noResults(keyword: query.searchText, chips: chips))
    }

    // MARK: The header's menus

    /// A header menu's title: its name while nothing in it is chosen ("Person", "Tag", "When", "Whose"), else what is
    /// chosen ("Karan", "Karan +1", "💼 Clients", "Yesterday · Morning", "Mine").
    public static func menuTitle(_ kind: SearchTabFilter.Kind, chips: [SearchTabChip]) -> String {
        let labels = chips.filter { $0.kind == kind }.map(\.label)
        guard let first = labels.first else { return menuName(kind) }
        switch kind {
        case .when: return labels.joined(separator: " · ")
        case .person, .tag, .space, .whose: return labels.count == 1 ? first : "\(first) +\(labels.count - 1)"
        }
    }

    /// A header menu's name: "Person", "Tag", "When", "Whose" ("Spaces" for completeness; the Mac has no such menu).
    public static func menuName(_ kind: SearchTabFilter.Kind) -> String {
        switch kind {
        case .space: SearchTabCopy.spaces
        case .person: SearchTabCopy.person
        case .tag: SearchTabCopy.tag
        case .when: SearchTabCopy.when
        case .whose: SearchTabCopy.whose
        }
    }

    /// A header menu's VoiceOver value: what is chosen in it ("Karan, Liam"), or "None".
    public static func menuValue(_ kind: SearchTabFilter.Kind, chips: [SearchTabChip]) -> String {
        let labels = chips.filter { $0.kind == kind }.map(\.label)
        return labels.isEmpty ? "None" : labels.joined(separator: ", ")
    }

    // MARK: Keyboard

    /// Where ↑ or ↓ (`step` -1 or 1) moves the selection through the rows in display order. Rows in `skipping` (a
    /// recording still being captured, which a click opens in the Recording window instead) are passed over. With no
    /// current row in the list, the first row; nil when there is nothing to select.
    public static func step(from current: MacHomeSelectable?, in order: [MacHomeSelectable], by step: Int,
                            skipping: Set<MacHomeSelectable> = []) -> MacHomeSelectable? {
        let rows = order.filter { !skipping.contains($0) }
        guard !rows.isEmpty else { return nil }
        guard let current, let i = rows.firstIndex(of: current) else { return rows[0] }
        return rows[Swift.min(Swift.max(i + step, 0), rows.count - 1)]
    }

    /// The rows in display order, each once.
    public static func order(_ sections: [TimelineSection]) -> [MacHomeSelectable] {
        var seen = Set<MacHomeSelectable>()
        var out: [MacHomeSelectable] = []
        for section in sections {
            for row in section.rows {
                let s = MacHomeSelectable(row.item)
                if seen.insert(s).inserted { out.append(s) }
            }
        }
        return out
    }

    // MARK: Reading the store

    /// A stored recording as the Mac timeline reads it: its summary's overview (`SummaryPreviewCache`), its tags (never
    /// a space) in display order, and, once it is finished, its speakers for the inline ask with the suggested
    /// people's names from `profileNames` (a suggestion of a person not here is not asked).
    @MainActor
    public static func recording(_ recording: Recording, tagsByID: [UUID: Folder],
                                 profileNames: [UUID: String]) -> TimelineRecording {
        let tagIDs = recording.tags(resolvingIn: tagsByID).filter { !$0.isSpace }.map(\.id)
        let candidates: [RowAsk.Candidate]
        if recording.stage == .ready {
            candidates = recording.sortedSpeakers.map { s in
                RowAsk.Candidate(s, suggestedName: s.suggestedProfileID.flatMap { profileNames[$0] })
            }
        } else {
            candidates = []
        }
        return TimelineRecording(recording, overview: SummaryPreviewCache.shared.overview(for: recording),
                                 tagIDs: tagIDs, askCandidates: candidates)
    }
}

// MARK: Dropping rows on a space (tranche 3c)

public extension MacHomeModel {
    /// The recordings a drop on a space's name files there (`home-timeline-built.md` "Mac home"): the dropped ids that
    /// are still in the library, each once, in the order dropped.
    static func dropped(_ ids: [UUID], known: Set<UUID>) -> [UUID] {
        var seen: Set<UUID> = []
        return ids.filter { known.contains($0) && seen.insert($0).inserted }
    }
}
