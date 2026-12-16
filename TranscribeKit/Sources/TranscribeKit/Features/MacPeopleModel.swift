import Foundation
import TranscribeCore

// The Mac's People section (redesign of 2026-12-16; board P-Mac-People; `people.md` "Mac People"): what the left
// column lists for a search, how the keyboard moves through it, what is selected after a discard, and its wording.
// `PeopleListModel` decides the lists themselves; this only narrows them and walks them. Pure.

/// A row of the Mac People list that can be selected (↑/↓, a click) and shown in the right pane. "Shared With You" rows
/// are links to the Recordings timeline, never selected, so they are not here.
public enum MacPeopleItem: Hashable, Sendable {
    /// An unnamed or suggested voice in one recording.
    case unnamed(recordingID: UUID, key: SpeakerKey)
    /// A saved voice (`VoiceProfile.id`).
    case person(UUID)
    /// A person the user shares with who is not reached through a voice (`SharePerson.id`).
    case sharingWith(UUID)

    /// The item of an unnamed voice row.
    public init(_ voice: PeopleListModel.UnnamedVoice) {
        self = .unnamed(recordingID: voice.recordingID, key: voice.key)
    }
}

public enum MacPeopleModel {
    /// How long the Discard toast offers Undo (`people.md` "Discard Voice": 5 s).
    public static let undoSeconds: Double = 5

    // MARK: The list

    /// The list for a space (nil = All) and a search. An empty (or blank) `query` is `PeopleListModel.content` as it
    /// is. Otherwise each section keeps only what matches, case- and diacritic-insensitively, anywhere in:
    /// - an unnamed voice's title ("Priya?", "Speaker 3") or its recording's title (`recordingTitles`);
    /// - a voice's name, its organisation (release 2) or one of its samples' quotes (`quotes`, by voice id);
    /// - a person you share with's label, a sender's name.
    /// While searching every matching unnamed voice shows (no "Show all N").
    public static func content(unnamed: [PeopleListModel.UnnamedVoice], people: [PeopleListModel.Person],
                               spaceID: UUID?, showAllUnnamed: Bool,
                               sharingWith: [PeopleListModel.SharingPerson] = [],
                               sharedWithYou: [PeopleListModel.Sender] = [],
                               query: String = "", recordingTitles: [UUID: String] = [:],
                               quotes: [UUID: [String]] = [:]) -> PeopleListModel.Content {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            return PeopleListModel.content(unnamed: unnamed, people: people, spaceID: spaceID,
                                           showAllUnnamed: showAllUnnamed, sharingWith: sharingWith,
                                           sharedWithYou: sharedWithYou)
        }
        let voices = unnamed.filter { v in
            matches(v.title, q) || matches(recordingTitles[v.recordingID], q)
        }
        let named = people.filter { p in
            matches(p.name, q) || matches(p.company, q) || (quotes[p.id] ?? []).contains { matches($0, q) }
        }
        // A person you share with stays out when their voice is here, matched or not: `PeopleListModel` leaves a
        // linked person out only when the voice is among `people`, so pass every voice's id through the filter.
        let voiceIDs = Set(people.map(\.id))
        let sharing = sharingWith.filter { p in
            if let linked = p.voiceProfileID, voiceIDs.contains(linked) { return false }
            return matches(p.label, q)
        }
        let senders = sharedWithYou.filter { matches($0.name, q) }
        return PeopleListModel.content(unnamed: voices, people: named, spaceID: spaceID, showAllUnnamed: true,
                                       sharingWith: sharing, sharedWithYou: senders)
    }

    /// Whether `text` holds `query` (already trimmed, not empty), ignoring case and diacritics.
    static func matches(_ text: String?, _ query: String) -> Bool {
        guard let text, !text.isEmpty else { return false }
        return text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The selectable rows in list order: the unnamed voices shown, the voices, then the people you share with.
    public static func rows(_ content: PeopleListModel.Content) -> [MacPeopleItem] {
        content.unnamed.map(MacPeopleItem.init) + content.voices.map { .person($0.id) }
            + content.sharingWith.map { .sharingWith($0.id) }
    }

    // MARK: Selection

    /// ↑ (`delta` -1) or ↓ (+1) from `selection`: with nothing selected (or a selection the list does not show) ↓ picks
    /// the first row and ↑ the last; at either end it stays. Nil for an empty list.
    public static func step(_ selection: MacPeopleItem?, by delta: Int, in rows: [MacPeopleItem]) -> MacPeopleItem? {
        guard !rows.isEmpty else { return nil }
        guard let selection, let i = rows.firstIndex(of: selection) else {
            return delta < 0 ? rows[rows.count - 1] : rows[0]
        }
        let next = Swift.min(Swift.max(i + delta, 0), rows.count - 1)
        return rows[next]
    }

    /// What to select once `removed` leaves the list (a discard): the row after it in `rows` (the list before the
    /// removal), else the row before it, else nothing. An unnamed voice is followed only by another unnamed voice,
    /// so ⌫ ⌫ ⌫ discards down the section and never lands on a saved voice, which ⌫ cannot discard.
    public static func selection(after removed: MacPeopleItem, in rows: [MacPeopleItem]) -> MacPeopleItem? {
        guard let i = rows.firstIndex(of: removed) else { return nil }
        let isUnnamed: (MacPeopleItem) -> Bool = { if case .unnamed = $0 { true } else { false } }
        let sameKind: (MacPeopleItem) -> Bool = { isUnnamed($0) == isUnnamed(removed) }
        if i + 1 < rows.count, sameKind(rows[i + 1]) { return rows[i + 1] }
        if i > 0, sameKind(rows[i - 1]) { return rows[i - 1] }
        return nil
    }

    /// The selection while it still names something here (`rows` is every row of the list, unsearched and with
    /// every unnamed voice), else nil: a voice that was named, discarded or forgotten, or a person no longer shared
    /// with, leaves nothing selected.
    public static func resolve(_ selection: MacPeopleItem?, in rows: [MacPeopleItem]) -> MacPeopleItem? {
        guard let selection, rows.contains(selection) else { return nil }
        return selection
    }

    // MARK: Wording

    /// An unnamed row's second line: "Today · 27 min recording", "Thu 10 Dec · 18 min recording" (the recording's day
    /// as the timeline heads it, and its length as its card shows it).
    public static func unnamedSubtitle(_ voice: PeopleListModel.UnnamedVoice, now: Date, calendar: Calendar = .current,
                                       locale: Locale = .current) -> String {
        day(voice.recordedAt, now: now, calendar: calendar, locale: locale) + " · "
            + TimelineRow.duration(voice.recordingDuration) + " recording"
    }

    /// "Today", "Yesterday", "Thu 10 Dec", or "Thu 4 Dec 2025" in another year (the timeline's day headings).
    public static func day(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        f.dateFormat = sameYear ? "EEE d MMM" : "EEE d MMM yyyy"
        return f.string(from: date)
    }

    /// The name the transcript keeps for a voice: "Speaker 3" (a suggestion is not a name).
    public static func keptName(_ voice: PeopleListModel.UnnamedVoice) -> String { "Speaker \(voice.ordinal)" }

    /// The toast after a discard: "Discarded “Speaker 3”".
    public static func discardToast(_ voice: PeopleListModel.UnnamedVoice) -> String {
        "Discarded \u{201C}\(keptName(voice))\u{201D}"
    }

    /// The unnamed pane's note under Discard Voice (the Name sheet's footnote): "Discard keeps “Speaker 2” in this
    /// transcript, learns nothing and never asks about this voice again."
    public static func discardNote(_ voice: PeopleListModel.UnnamedVoice) -> String {
        "Discard keeps \u{201C}\(keptName(voice))\u{201D} in this transcript, learns nothing and never asks about this voice again."
    }

    /// The unnamed pane's source line: "From “Weekly sync”".
    public static func fromRecording(_ title: String) -> String { "From \u{201C}\(title)\u{201D}" }

    /// The list with nothing in it: under All "No voices yet. Name a speaker in any transcript and Transcribe will
    /// recognise them next time." (the old Voices list's words), under a space "No one in Work yet.", and for a search
    /// with no match "No people match “kar”.".
    public static func emptyText(spaceName: String?, query: String) -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { return "No people match \u{201C}\(q)\u{201D}." }
        if let spaceName { return "No one in \(spaceName) yet." }
        return "No voices yet. Name a speaker in any transcript and Transcribe will recognise them next time."
    }

    /// The right pane with nothing selected.
    public static let selectPrompt = "Select a person"

    /// VoiceOver's label for a voice row: "Liam, you. In 61 recordings", "Sam. In 9 recordings. You share with Sam".
    public static func voiceLabel(_ person: PeopleListModel.Person, sharedWith: Bool,
                                  platform: DevicePlatform = .current) -> String {
        var label = person.name + (person.isMe ? ", you" : "") + ". " + person.subtitle(platform: platform)
        if sharedWith { label += ". You share with \(person.name)" }
        return label
    }
}
