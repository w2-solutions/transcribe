import Foundation
import TranscribeCore

// A person's page (redesign of 2026-12-16, `people.md` "A person"; board P-iPhone-Person): the wording and the small
// decisions `PersonView` draws. Pure apart from `appearances(of:)`, which reads models.
//
// Built in tranche 2.4 (`PersonScreenTests`).
public enum PersonScreen {
    // MARK: Counts and wording

    /// "Appears in" rows before "Show all N": 2 on the iPhone, 5 on the Mac.
    public static func appearsInLimit(platform: DevicePlatform) -> Int { platform == .mac ? 5 : 2 }

    /// "12 recordings", "1 recording".
    public static func recordingsText(_ n: Int) -> String { n == 1 ? "1 recording" : "\(n) recordings" }

    /// "5 samples", "1 sample".
    public static func samplesText(_ n: Int) -> String { n == 1 ? "1 sample" : "\(n) samples" }

    /// "Show all 12".
    public static func showAllText(_ n: Int) -> String { "Show all \(n)" }

    /// Under the spaces of the user's own voice.
    public static let meSpacesNote = "Recordings are never filed by your own voice."

    /// The add pill, its menu's last item, and a space pill's two items.
    public static let addToSpace = "Add to a space"
    public static let newSpace = "New Space…"
    public static func openSpace(_ name: String) -> String { "Open \(name)" }
    public static func removeFromSpace(_ name: String) -> String { "Remove from \(name)" }

    /// The bottom actions: sentence case on the iPhone, title case with an ellipsis on the Mac.
    public static func mergeTitle(platform: DevicePlatform) -> String {
        platform == .mac ? "Merge with Another Voice…" : "Merge with another voice"
    }
    public static func forgetTitle(platform: DevicePlatform) -> String {
        platform == .mac ? "Forget This Voice…" : "Forget this voice"
    }
    /// The Mac's line under the actions.
    public static let pastTranscriptsNote = "Past transcripts keep the name."

    // MARK: Status line

    /// The status line under the name.
    public struct Status: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// "Recognised automatically · named 18 Nov", drawn with a tick.
            case recognised
            /// "Auto-label off · named 18 Nov".
            case autoLabelOff
            /// "Needs a new sample on this iPhone", drawn amber.
            case needsSample
        }
        public var kind: Kind
        public var text: String
    }

    /// The status for a voice. `needsSample` is People's `needsSampleHere` (the profile's `needsResample`, or no
    /// trusted sample on this device's channel); it wins, without the date. Otherwise auto-labelling, with when the
    /// voice was named ("named 18 Nov").
    public static func status(needsSample: Bool, autoLabel: Bool, namedAt: Date, platform: DevicePlatform,
                              locale: Locale = .current, timeZone: TimeZone = .current) -> Status {
        if needsSample { return Status(kind: .needsSample, text: DeviceCopy(platform: platform).needsSample) }
        let named = "named " + DisplayFormat.dayMonth(namedAt, locale: locale, timeZone: timeZone)
        if autoLabel { return Status(kind: .recognised, text: "Recognised automatically · \(named)") }
        return Status(kind: .autoLabelOff, text: "Auto-label off · \(named)")
    }

    // MARK: Renaming

    /// What a typed name would do when the user taps Done.
    public enum NameCheck: Equatable, Sendable {
        /// The same name (after trimming): nothing to save.
        case unchanged
        /// Nothing typed.
        case empty
        /// Another voice is called that (case-insensitively): rename refuses it and points to Merge.
        case duplicate(String)
        /// Save this (trimmed) name.
        case rename(String)

        /// The line shown under the field, nil when there is nothing to say.
        public var message: String? {
            switch self {
            case .unchanged, .rename: nil
            case .empty: "Enter a name."
            case .duplicate(let name): "There's already a voice called \(name). Use Merge to combine them."
            }
        }
    }

    /// The edit sheet's rule, kept for the inline field: trimmed, not empty, not another voice's name.
    public static func checkName(_ typed: String, current: String, others: [String]) -> NameCheck {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }
        if trimmed == current { return .unchanged }
        if others.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) { return .duplicate(trimmed) }
        return .rename(trimmed)
    }

    // MARK: Spaces

    /// The person's spaces as pills, and the spaces the add menu offers, both in switcher order.
    public struct SpacePills: Equatable, Sendable {
        public var member: [SpaceItem]
        public var addable: [SpaceItem]
    }

    /// `spaces` in switcher order (`Spaces.items`); `personSpaceIDs` the voice's `tagIDs` that are spaces.
    public static func spacePills(spaces: [SpaceItem], personSpaceIDs: Set<UUID>) -> SpacePills {
        SpacePills(member: spaces.filter { personSpaceIDs.contains($0.id) },
                   addable: spaces.filter { !personSpaceIDs.contains($0.id) })
    }

    /// The people a space should hold after adding (`adding` true) or removing one person: what
    /// `LibraryStoring.setPeople(_:inSpace:)` is given. `current` is the voices in the space now.
    public static func people(_ current: Set<UUID>, changing person: UUID, adding: Bool) -> Set<UUID> {
        adding ? current.union([person]) : current.subtracting([person])
    }

    // MARK: Appears in

    /// The recordings a voice is named in, newest first, each once (the old Voice profile's list).
    @MainActor public static func appearances(of profile: VoiceProfile) -> [Recording] {
        var seen = Set<UUID>()
        return profile.speakers.compactMap(\.recording)
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.createdAt > $1.createdAt }
    }
}

// MARK: - Voice samples

/// The person page's samples card (`people.md` "A person", board P-iPhone-Person): one header per sound group, each
/// naming where it was heard ("Close · 2", "On this iPhone · from “Site handover with Karan” and “Weekly sync”"), then
/// its samples. On the iPhone only the expanded groups show their samples (the first by default); the Mac shows all.
public enum PersonSamples {
    /// A header: a sound group, or a channel's samples that are not grouped.
    public struct Header: Equatable, Sendable {
        /// Stable across draws: the group's key, or "ungrouped.<channel>".
        public var key: String
        /// 0-based, in display order across every header (`person.group.<i>`).
        public var index: Int
        /// "Close · 2", "Group 2 · 3", "On this iPhone · 3" (a channel's only, unlabelled group), "Not grouped · 2".
        public var title: String
        public var subtitle: String?
        /// The group's play button plays this sample; nil hides it.
        public var playSampleID: UUID?
        /// What Label or Edit hands the store; nil for "Not grouped" and for a group drawn without a label control.
        public var ref: SampleGroupRef?
        public var isLabelled: Bool
        public var isExpanded: Bool
        /// The sample indexes (into `sortedSamples`) under this header.
        public var sampleIndexes: [Int]
        /// "Edit" for a labelled group, "Label" for an unlabelled one, nil without a label control.
        public var labelAction: String? {
            guard ref != nil else { return nil }
            return isLabelled ? "Edit" : "Label"
        }
    }

    /// One line of the card.
    public enum Item: Equatable, Sendable, Identifiable {
        case header(Header)
        /// An index into `sortedSamples`, under the header with `headerKey`.
        case sample(Int, headerKey: String)

        public var id: String {
            switch self {
            case .header(let h): "header.\(h.key)"
            case .sample(let i, let key): "sample.\(key).\(i)"
            }
        }
    }

    /// "On this iPhone", "On your Mac", "On another device".
    public static func place(channel: String, localChannel: String) -> String {
        guard let platform = DevicePlatform(channel: channel) else { return "On another device" }
        return channel == localChannel ? "On this \(platform.noun)" : "On your \(platform.noun)"
    }

    /// A header's second line: where, then how it was heard or which recordings it is from.
    static func subtitle(place: String, from: String?, heardThroughMacAudio: Bool) -> String {
        if heardThroughMacAudio { return "\(place) · \(lowerFirst(VoiceSampleGroups.macAudioNote))" }
        if let from, !from.isEmpty { return "\(place) · \(lowerFirst(from))" }
        return place
    }

    static func lowerFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.lowercased() + s.dropFirst()
    }

    /// The card's lines. `expanded` holds the keys of the expanded headers; nil expands every header (the Mac), and
    /// on the iPhone an empty set means "not touched yet", which expands the first header only.
    public static func items(_ model: VoiceSampleGroupsView, localChannel: String,
                             expanded: Set<String>?) -> [Item] {
        var headers: [Header] = []
        for section in model.channels {
            let place = place(channel: section.channel, localChannel: localChannel)
            for group in section.groups {
                let count = group.sampleIndexes.count
                // A channel's only unlabelled group carries no name of its own: the place names it.
                let title = group.showsHeader ? "\(group.title) · \(count)" : "\(place) · \(count)"
                let sub = group.showsHeader
                    ? subtitle(place: place, from: group.subtitle, heardThroughMacAudio: group.heardThroughMacAudio)
                    : group.subtitle
                headers.append(Header(key: group.ref.key.uuidString, index: headers.count, title: title, subtitle: sub,
                                      playSampleID: group.playSampleID, ref: group.showsHeader ? group.ref : nil,
                                      isLabelled: group.isLabelled, isExpanded: false,
                                      sampleIndexes: group.sampleIndexes))
            }
            if !section.ungroupedIndexes.isEmpty {
                var sub = place
                if let why = section.ungroupedSubtitle { sub += " · " + lowerFirst(why) }
                headers.append(Header(key: "ungrouped.\(section.channel)", index: headers.count,
                                      title: "Not grouped · \(section.ungroupedIndexes.count)", subtitle: sub,
                                      playSampleID: nil, ref: nil, isLabelled: false, isExpanded: false,
                                      sampleIndexes: section.ungroupedIndexes))
            }
        }
        var items: [Item] = []
        for var header in headers {
            if let expanded {
                header.isExpanded = expanded.isEmpty ? header.index == 0 : expanded.contains(header.key)
            } else {
                header.isExpanded = true
            }
            items.append(.header(header))
            if header.isExpanded {
                for i in header.sampleIndexes { items.append(.sample(i, headerKey: header.key)) }
            }
        }
        return items
    }

    /// The expanded set after tapping a header on the iPhone. The untouched state (empty) stands for "the first
    /// header", so the first tap is made relative to it.
    public static func toggling(_ key: String, in expanded: Set<String>, firstKey: String?) -> Set<String> {
        var set = expanded
        if set.isEmpty, let firstKey { set = [firstKey] }
        if set.contains(key) { set.remove(key) } else { set.insert(key) }
        // Collapsing everything must not read as untouched (which would reopen the first): keep a marker.
        if set.isEmpty { set = [collapsedMarker] }
        return set
    }

    /// Stands in the expanded set once the user has collapsed every header.
    public static let collapsedMarker = "none"
}
