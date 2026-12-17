import Foundation
import TranscribeCore

// The transcript header's subtitle and its space control (redesign of 2026-12-16, `transcript-redesign.md` "Header",
// `spaces.md` "Moving a recording"; boards T-iPhone-Transcript and T-Mac-Transcript). Pure: the screen reads the
// recording, the spaces (`Spaces.items`) and the clock, and draws what these return. Built in tranche 2.6
// (`TranscriptSpaceControlTests`).

/// "Yesterday · 4:10 pm · 42 min · Work" (iPhone) or "Yesterday, 4:10 pm · 42 min · Microphone · Work" (Mac): the
/// line under the transcript's title. The space name comes last and is a control of its own (semibold, tappable), so
/// the line is kept in two parts: `lead` (everything before it, ending with the separator) and `space`.
public struct TranscriptSubtitle: Equatable, Sendable {
    /// The iPhone joins the day and the time with " · "; the Mac with ", " (the Mac board's form).
    public enum Form: Sendable, Equatable { case phone, mac }

    /// Everything before the space name, ending with `separator`: "Yesterday · 4:10 pm · 42 min · ".
    public var lead: String
    /// The space's name, or "No space".
    public var space: String
    /// The recording is in a space here: the name is drawn semibold in ink; "No space" stays secondary.
    public var hasSpace: Bool

    public init(lead: String, space: String, hasSpace: Bool) {
        self.lead = lead; self.space = space; self.hasSpace = hasSpace
    }

    /// The whole line, as VoiceOver reads it and as the tests compare it.
    public var text: String { lead + space }

    public static let separator = " · "
    public static let noSpace = "No space"

    /// - Parameters:
    ///   - showsDate: false when the title is the date already (no typed or automatic title: "Sat 12 Dec · 3:05 pm"
    ///     as the title, "12 min · Work" under it), so the date never shows twice.
    ///   - source: the Mac's source name ("Microphone"; `sourceName(recordingSource:captureSources:)`), nil to leave
    ///     it out (the iPhone, an import).
    ///   - spaceName: the recording's space here (`spaceName(spaceID:spaces:)`), nil for none.
    ///   - now: the app clock's now (`TRANSCRIBE_NOW` in tests), for "Today" and "Yesterday".
    public static func make(createdAt: Date, duration: TimeInterval, showsDate: Bool, source: String?,
                            spaceName: String?, form: Form, now: Date, calendar: Calendar = .current,
                            locale: Locale = .current) -> TranscriptSubtitle {
        var parts: [String] = []
        if showsDate {
            let day = day(createdAt, now: now, calendar: calendar, locale: locale)
            let time = DisplayFormat.time(createdAt, locale: locale, timeZone: calendar.timeZone)
            switch form {
            case .phone:
                parts.append(day)
                parts.append(time)
            case .mac:
                parts.append("\(day), \(time)")
            }
        }
        parts.append(TimelineRow.duration(duration))
        if let source, !source.isEmpty { parts.append(source) }
        let lead = parts.joined(separator: separator) + separator
        if let spaceName, !spaceName.isEmpty {
            return TranscriptSubtitle(lead: lead, space: spaceName, hasSpace: true)
        }
        return TranscriptSubtitle(lead: lead, space: noSpace, hasSpace: false)
    }

    /// "Today", "Yesterday", "Wed 18 Nov", or "Wed 18 Nov 2025" in another year. Days are calendar days in `calendar`'s
    /// time zone, counted from `now` (a date after today reads as its date).
    public static func day(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let dayStart = calendar.startOfDay(for: date)
        let todayStart = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: dayStart, to: todayStart).day ?? Int.min
        if days == 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = calendar.timeZone
        f.calendar = calendar
        f.dateFormat = sameYear ? "EEE d MMM" : "EEE d MMM yyyy"
        return f.string(from: date)
    }

    /// The Mac's source in the subtitle: "Microphone", "Mac audio", "Microphone and Mac audio"; nil for an import (no
    /// source was recorded). Always-on recordings are the built-in microphone's.
    public static func sourceName(recordingSource: RecordingSource, captureSources: CaptureSources) -> String? {
        switch recordingSource {
        case .imported: return nil
        case .alwaysOn: return "Microphone"
        case .microphone:
            switch captureSources {
            case .microphone: return "Microphone"
            case .both: return "Microphone and Mac audio"
            case .macAudio: return "Mac audio"
            }
        }
    }

    /// The name of the space `spaceID` names among `spaces`; nil for none, and for an id that names no space here
    /// (deleted on another device, or not arrived yet), which reads as no space (`spaces.md`).
    public static func spaceName(spaceID: UUID?, spaces: [SpaceItem]) -> String? {
        guard let spaceID else { return nil }
        return spaces.first { $0.id == spaceID }?.name
    }
}

/// The space sheet opened from the subtitle's space name (`spaces.md` "Moving a recording"): the reason line, then the
/// spaces as pills in switcher order, then "No space" last. Picking one sets the recording's space by hand
/// (`LibraryStoring.setSpace(_:for:byHand: true)`) and closes the sheet.
public enum TranscriptSpaceControl {
    /// One pill of the sheet.
    public struct Option: Equatable, Sendable, Identifiable {
        /// The space; nil for "No space".
        public var spaceID: UUID?
        public var title: String
        /// The recording is here now (the pill is ink-filled with a checkmark).
        public var isCurrent: Bool

        public init(spaceID: UUID?, title: String, isCurrent: Bool) {
            self.spaceID = spaceID; self.title = title; self.isCurrent = isCurrent
        }

        public var id: String { spaceID?.uuidString ?? "none" }
        /// "No space".
        public var isNone: Bool { spaceID == nil }
    }

    /// The sheet's title (and the control's VoiceOver label).
    public static let title = "Space"
    /// The space name's VoiceOver hint.
    public static let hint = "Moves this recording to another space"

    /// Every space in the order given (switcher order), then "No space". The current space is marked; a `current` that
    /// names no space here marks "No space", as the subtitle reads it.
    public static func options(spaces: [SpaceItem], current: UUID?) -> [Option] {
        let known = current.flatMap { id in spaces.contains { $0.id == id } ? id : nil }
        var out = spaces.map { Option(spaceID: $0.id, title: $0.name, isCurrent: $0.id == known) }
        out.append(Option(spaceID: nil, title: TranscriptSubtitle.noSpace, isCurrent: known == nil))
        return out
    }

    /// Whether picking `option` writes anything: not when the recording is already there by hand. Picking the space it
    /// was filed in makes it the user's choice (filing never moves it again), so that writes.
    public static func writes(_ option: Option, current: UUID?, spaces: [SpaceItem], setByHand: Bool) -> Bool {
        let known = current.flatMap { id in spaces.contains { $0.id == id } ? id : nil }
        return !(option.spaceID == known && setByHand)
    }

    /// The reason line when the store cannot explain (a store without `spaceExplanation`, such as a test double): what
    /// the recording itself holds, without the filing rules. The store's own `LibraryStore.spaceExplanation` is the
    /// one to show when it answers.
    public static func fallbackExplanation(current: UUID?, setByHand: Bool, spaces: [SpaceItem]) -> SpaceFiling.Explanation {
        guard let name = TranscriptSubtitle.spaceName(spaceID: current, spaces: spaces) else { return .notInSpace }
        return setByHand ? .byHand(space: name) : .inSpace(space: name)
    }

    /// The space name's VoiceOver label: "Space, Work" or "Space, No space".
    public static func accessibilityLabel(_ subtitle: TranscriptSubtitle) -> String {
        "\(title), \(subtitle.space)"
    }
}
