import Foundation
import TranscribeCore

// The transcript header's people chips and "Play Karan's turns" (redesign of 2026-12-16, `transcript-redesign.md`
// "Header"; boards T-iPhone-Transcript and T-Mac-Transcript). Pure: the screen draws the chips these return and runs
// the actions they name through the existing paths (the Name sheet, the person page, `discardSpeaker`). Built in
// tranche 2.6 (`TranscriptChipsTests`).

/// One people chip: a speaker of the recording, in order of first speaking.
public struct TranscriptChip: Equatable, Sendable, Identifiable {
    /// How the chip is drawn, and its accessibility value (the raw value).
    public enum Kind: String, Sendable, Equatable {
        /// A saved person the user named: a filled pill in their tint.
        case named
        /// A saved person recognised automatically: filled, with a small checkmark.
        case autoLabelled
        /// "Priya?": a dashed pill in the voice's own slot colour; a tap opens the Name sheet with the suggestion.
        case suggested
        /// "Speaker 2": a dashed pill in its slot colour.
        case unnamed
        /// A voice the user discarded (V11 `discardedAt`): keeps "Speaker 2" as a quiet plain pill, never the dashed
        /// "needs a name" look, and offers no discard.
        case discarded
    }

    /// What a chip's menu item (or a tap) does.
    public enum Action: Equatable, Sendable {
        /// The Name sheet, "Who is this?" (an unnamed, discarded or suggested voice).
        case name
        /// "Rename…": the Name sheet in correct mode, for a person (a different person, or a new name).
        case rename
        /// "This isn't Karan": the Name sheet in correct mode, so the voice is named as someone else (which stores the
        /// negative, as today's correction does).
        case notThisPerson
        /// "Play Karan's turns": plays only this speaker's turns, from the first.
        case playTurns
        /// "Open Karan": the person page.
        case open(profileID: UUID)
        /// "Discard Voice…": asks, then `LibraryStoring.discardSpeaker` (`people.md` "Discard Voice").
        case discard
    }

    /// One menu item: what it does and its title on each platform.
    public struct MenuItem: Equatable, Sendable, Identifiable {
        public var action: Action
        /// Sentence case (iPhone).
        public var title: String
        /// macOS title case.
        public var macTitle: String
        /// A short stable name for the item's test id (`transcript.chip.<i>.menu.<slug>`).
        public var slug: String
        /// Drawn as destructive (red): Discard Voice….
        public var isDestructive: Bool

        public init(action: Action, title: String, macTitle: String, slug: String, isDestructive: Bool = false) {
            self.action = action; self.title = title; self.macTitle = macTitle; self.slug = slug
            self.isDestructive = isDestructive
        }

        public var id: String { slug }
    }

    public var key: SpeakerKey
    public var kind: Kind
    /// What the chip says: "Karan", "Priya?", "Speaker 2".
    public var title: String
    /// The name the menu items use: the person's name, or "Speaker 2" (never "Priya", a suggestion is not a name).
    public var name: String
    /// The slot the chip is drawn in (the person's colour when labelled, else the voice's own).
    public var slot: Int
    /// The saved person (named or auto-labelled), else nil.
    public var profileID: UUID?
    /// Heard through Mac audio only (a small speaker glyph beside the chip).
    public var heardThroughMacAudio: Bool
    /// A tap does this at once (a suggested chip opens the Name sheet); nil: a tap opens `menu`.
    public var tapAction: Action?
    public var menu: [MenuItem]

    public var id: SpeakerKey { key }

    /// The chip's accessibility value: named | autoLabelled | suggested | unnamed | discarded.
    public var accessibilityValue: String { kind.rawValue }

    /// "Karan, recognised automatically", "Priya?, suggested", "Speaker 2, not named", "Speaker 2, discarded".
    public var accessibilityLabel: String {
        switch kind {
        case .named: title
        case .autoLabelled: "\(title), recognised automatically"
        case .suggested: "\(title), suggested"
        case .unnamed: "\(title), not named"
        case .discarded: "\(title), discarded"
        }
    }
}

public enum TranscriptChips {
    /// The chips of a recording's speakers: one per speaker with a turn here, in order of first speaking (a speaker
    /// whose turns all moved elsewhere is left out), from the turns' effective speaker keys in time order.
    public static func chips(speakers: [TranscriptSpeaker], turnKeys: [SpeakerKey?]) -> [TranscriptChip] {
        var order: [SpeakerKey] = []
        var seen = Set<SpeakerKey>()
        for key in turnKeys {
            guard let key, !seen.contains(key) else { continue }
            seen.insert(key)
            order.append(key)
        }
        let byKey = Dictionary(speakers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return order.compactMap { byKey[$0].map(chip) }
    }

    /// How a speaker's chip is drawn. A discarded voice is never drawn as needing a name.
    public static func kind(_ s: TranscriptSpeaker) -> TranscriptChip.Kind {
        if s.isDiscarded, !s.isLabelled { return .discarded }
        switch s.chipStyle {
        case .unnamed: return .unnamed
        case .suggested: return .suggested
        case .filled(let recognised): return recognised ? .autoLabelled : .named
        }
    }

    /// One speaker's chip.
    public static func chip(_ s: TranscriptSpeaker) -> TranscriptChip {
        let kind = kind(s)
        let title = kind == .suggested ? "\(s.chipName)?" : s.name
        // A suggestion is never printed as a name: its items say "Speaker 2".
        let name = s.name
        let profileID = s.isLabelled ? s.profileID : nil
        return TranscriptChip(key: s.key, kind: kind, title: title, name: name, slot: s.slot, profileID: profileID,
                              heardThroughMacAudio: s.heardThroughMacAudio,
                              tapAction: kind == .suggested ? .name : nil,
                              menu: menu(kind: kind, name: name, profileID: profileID))
    }

    /// The menu of a chip (`transcript-redesign.md` "Header"): a person: Rename…, This isn't Karan, Play Karan's
    /// turns, Open Karan (with a saved voice); an unnamed voice: Name…, Play Speaker 2's turns, Discard Voice…; a
    /// discarded voice: Name… and Play only. A suggested chip has no menu (a tap opens the Name sheet).
    public static func menu(kind: TranscriptChip.Kind, name: String, profileID: UUID?) -> [TranscriptChip.MenuItem] {
        let play = TranscriptChip.MenuItem(action: .playTurns, title: "Play \(possessive(name)) turns",
                                           macTitle: "Play \(possessive(name)) Turns", slug: "play")
        let nameItem = TranscriptChip.MenuItem(action: .name, title: "Name…", macTitle: "Name…", slug: "name")
        switch kind {
        case .named, .autoLabelled:
            var items = [
                TranscriptChip.MenuItem(action: .rename, title: "Rename…", macTitle: "Rename…", slug: "rename"),
                TranscriptChip.MenuItem(action: .notThisPerson, title: "This isn’t \(name)",
                                        macTitle: "This Isn’t \(name)", slug: "notThem"),
                play,
            ]
            if let profileID {
                items.append(TranscriptChip.MenuItem(action: .open(profileID: profileID), title: "Open \(name)",
                                                     macTitle: "Open \(name)", slug: "open"))
            }
            return items
        case .unnamed:
            return [nameItem, play,
                    TranscriptChip.MenuItem(action: .discard, title: "Discard Voice…", macTitle: "Discard Voice…",
                                            slug: "discard", isDestructive: true)]
        case .discarded:
            return [nameItem, play]
        case .suggested:
            return []
        }
    }

    /// "Karan’s", "Speaker 2’s" (always ’s, with the typographic apostrophe the app's wording uses).
    public static func possessive(_ name: String) -> String { "\(name)’s" }

    // MARK: Discard Voice

    /// The confirmation's title: "Discard “Speaker 2”?".
    public static func discardTitle(_ name: String) -> String { "Discard “\(name)”?" }
    /// The confirmation's message (the Name sheet's footnote, `people.md`).
    public static func discardMessage(_ name: String) -> String {
        "Discard keeps “\(name)” in this transcript, learns nothing and never asks about this voice again."
    }
    /// The confirmation's button.
    public static let discardButton = "Discard Voice"
    /// The toast after a discard.
    public static func discardedToast(_ name: String) -> String { "Discarded “\(name)”" }
}

/// "Play Karan's turns" (`transcript-redesign.md` "Header", the speaker chip's menu): playback skips every turn that is
/// not that speaker's and stops after their last. The screen asks `step` each time the playing turn changes.
public enum TranscriptSpeakerPlayback {
    /// What the player does when it enters a turn while only one speaker's turns play.
    public enum Step: Equatable, Sendable {
        /// The turn is theirs (or nothing changed): play on.
        case keepPlaying
        /// Jump to their next turn's start.
        case seek(TimeInterval)
        /// No turn of theirs is left: pause and stop filtering.
        case stop
    }

    /// Where "Play Karan's turns" starts: the start of the speaker's first turn at or after `time` (a turn of theirs
    /// that holds `time` gives `time` itself); nil when they have no turn left.
    public static func start(for key: SpeakerKey, in turns: [Turn], from time: TimeInterval = 0) -> TimeInterval? {
        for turn in turns.sorted(by: { $0.range.start < $1.range.start }) where turn.effectiveSpeakerKey == key {
            if turn.range.start <= time, time < turn.range.end { return time }
            if turn.range.start >= time { return turn.range.start }
        }
        return nil
    }

    /// The playhead entered turn `turnIndex` (an index into `turns`, nil between turns) at `time`.
    public static func step(enteringTurn turnIndex: Int?, at time: TimeInterval, key: SpeakerKey,
                            turns: [Turn]) -> Step {
        if let i = turnIndex, turns.indices.contains(i), turns[i].effectiveSpeakerKey == key { return .keepPlaying }
        // Their next turn after the one playing (by start time; a turn of theirs that began before `time` and still
        // holds it counts, so overlapping turns never skip them).
        let after = turnIndex.flatMap { turns.indices.contains($0) ? turns[$0].range.start : nil } ?? time
        let next = turns
            .filter { $0.effectiveSpeakerKey == key && ($0.range.start > after || $0.range.contains(time)) }
            .min { $0.range.start < $1.range.start }
        guard let next else { return .stop }
        // A turn of theirs already holds the playhead (it overlaps the other speaker's): it is playing anyway.
        if next.range.contains(time) { return .keepPlaying }
        return .seek(next.range.start)
    }

    /// The bar's line while filtering: "Playing Karan’s turns".
    public static func playingLine(_ name: String) -> String { "Playing \(TranscriptChips.possessive(name)) turns" }
}
