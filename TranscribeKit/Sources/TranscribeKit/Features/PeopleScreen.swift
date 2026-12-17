import Foundation
import Synchronization
import TranscribeCore

// People's screen wording (redesign of 2026-12-16, `people.md` "People"; board P-iPhone-People): what `PeopleView`
// draws besides the lists `PeopleListModel` decides. Pure apart from `bars(for:recordingsByID:)`, which reads models.
//
// Built in tranche 2.4 (`PeopleScreenTests`).
public enum PeopleScreen {
    /// How long the discard toast and its Undo stay (`people.md` "Discard Voice").
    public static let undoSeconds: Double = 5

    /// The footnote under Unnamed voices until the user has discarded once (`AppSettings.discardHintSeen`). One voice
    /// is one recording's speaker, so it says "The recording" (the board's "Its recordings" read as many). It names the
    /// speaker of the first row it explains ("The recording keeps “Speaker 2”."), or "this voice" without one.
    public static func discardHint(platform: DevicePlatform, ordinal: Int?) -> String {
        let keeps = ordinal.map { "The recording keeps “Speaker \($0)”." } ?? "The recording keeps this voice."
        return platform == .mac
            ? "Discard an unnamed voice to take it off this list: nothing is learned and it is never asked about again. \(keeps) Undo shows for a few seconds."
            : "Swipe an unnamed voice left to discard it: it leaves this list, nothing is learned and it is never asked about again. \(keeps) Undo shows for a few seconds."
    }

    /// "Discarded “Speaker 3”": the transcript keeps the speaker's number, whatever the row showed ("Priya?").
    public static func discardToast(ordinal: Int) -> String { "Discarded “Speaker \(ordinal)”" }

    /// The toast's button.
    public static let undo = "Undo"

    /// The swipe action and the Mac's row button.
    public static let discard = "Discard"
    /// VoiceOver's name for the Discard action ("Discard this voice").
    public static let discardLabel = "Discard this voice"

    /// The link under the list that opens Settings → Recording.
    public static let speakerSettings = "Speaker settings"

    /// With nothing to list. Under All: how a voice gets here; under a space: that nobody is in it yet.
    public static func emptyText(spaceName: String?) -> String {
        if let spaceName {
            return "Nobody in \(spaceName) yet. Open a person to add them to it."
        }
        return "No voices yet. Name a speaker in any transcript and Transcribe will recognise them next time."
    }

    /// An unnamed row's subtitle: the recording's day as the timeline names it ("Today", "Yesterday", "Thu 10 Dec",
    /// "Thu 4 Dec 2025" in another year) and its length (`TimelineRow.duration`): "Today · 27 min recording".
    public static func unnamedSubtitle(recordedAt: Date, duration: TimeInterval, now: Date,
                                       calendar: Calendar = .current, locale: Locale = .current) -> String {
        "\(day(recordedAt, now: now, calendar: calendar, locale: locale)) · \(TimelineRow.duration(duration)) recording"
    }

    /// VoiceOver's form of the subtitle: "Today, recording of 27 minutes".
    public static func unnamedSpokenSubtitle(recordedAt: Date, duration: TimeInterval, now: Date,
                                             calendar: Calendar = .current, locale: Locale = .current) -> String {
        let minutes = DisplayFormat.spokenDuration(duration)
        return "\(day(recordedAt, now: now, calendar: calendar, locale: locale)), recording of \(minutes)"
    }

    /// "Today", "Yesterday", "Thu 10 Dec", or "Thu 4 Dec 2025" when the year is not `now`'s (the timeline's Day
    /// headings). A day after today shows its date.
    public static func day(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let start = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if start == today { return "Today" }
        // One day back from now (not from midnight), as the timeline does, so a day that starts at 1:00 still works.
        if let back = calendar.date(byAdding: .day, value: -1, to: now), start == calendar.startOfDay(for: back) {
            return "Yesterday"
        }
        let otherYear = calendar.component(.year, from: date) != calendar.component(.year, from: now)
        let format = otherYear ? "EEE d MMM yyyy" : "EEE d MMM"
        // One formatter per locale, calendar, time zone and format, kept (performance, 2026-12-17): People asked for
        // two days per unnamed row on every draw, and a `DateFormatter` is slow to make.
        let key = "\(locale.identifier)|\(calendar.identifier)|\(calendar.timeZone.identifier)|\(format)"
        return dayFormatters.withLock { cache in
            if let f = cache[key] { return f.string(from: date) }
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.dateFormat = format
            cache[key] = f
            return f.string(from: date)
        }
    }

    /// `day`'s formatters, by locale, calendar, time zone and format. Used only inside the lock.
    private static let dayFormatters = Mutex<[String: DateFormatter]>([:])

    /// A voice row's VoiceOver label: "Liam, you. In 61 recordings", "Sam, you share with them. In 9 recordings".
    public static func voiceLabel(name: String, isMe: Bool, sharesWith: Bool, subtitle: String) -> String {
        var head = name
        if isMe { head += ", you" }
        if sharesWith { head += ", you share with them" }
        return "\(head). \(subtitle)"
    }

    /// The nine bars at a voice row's right: from the newest sample whose recording is here, else a fixed pattern
    /// (as the old Voices list drew them).
    @MainActor public static func bars(for profile: VoiceProfile, recordingsByID: [UUID: Recording]) -> [Float] {
        VoicesListModel.bars(for: profile, recordingsByID: recordingsByID)
    }
}
