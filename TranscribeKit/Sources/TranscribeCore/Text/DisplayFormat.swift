import Foundation

public enum DisplayFormat {
    /// 0:07, 0:20, 12:48, 1:02:03 (rounds down to whole seconds)
    public static func duration(_ t: TimeInterval) -> String {
        let s = Swift.max(0, Int(t.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
    /// A turn's start time, rounded to the nearest second (the transcript screen and every copy use this, so a turn at
    /// 75.5 s reads 1:16 in both). "0:07", "12:48"; long form "0:00:07", "1:02:05". A time of an hour or more always
    /// uses the long form, even when `longForm` is false.
    public static func turnTime(_ t: TimeInterval, longForm: Bool) -> String {
        let s = Swift.max(0, Int(t.rounded()))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return longForm || h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
    /// Recordings of an hour or more use the long form on every line, so the times of one transcript line up.
    public static func usesLongTimes(duration: TimeInterval) -> Bool { duration >= 3600 }
    /// For VoiceOver, rounded down to whole seconds: "14 seconds", "1 minute 35 seconds", "12 minutes",
    /// "1 hour 2 minutes 5 seconds". Singular units, and zero parts left out ("0 seconds" only for no time at all).
    public static func spokenDuration(_ t: TimeInterval) -> String {
        let s = t.isFinite ? Swift.max(0, Int(t)) : 0
        let parts = [(s / 3600, "hour"), ((s % 3600) / 60, "minute"), (s % 60, "second")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        return parts.isEmpty ? "0 seconds" : parts.joined(separator: " ")
    }
    /// "Wed 18 Nov · 2:29 pm" (cards, transcript subtitle, appearances)
    public static func cardDate(_ d: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        format(d, "EEE d MMM", locale, timeZone) + " · " + time(d, locale: locale, timeZone: timeZone)
    }
    /// "Wed 18 Nov 2026 · 2:24 pm" (Recording screen)
    public static func longDate(_ d: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        format(d, "EEE d MMM yyyy", locale, timeZone) + " · " + time(d, locale: locale, timeZone: timeZone)
    }
    /// "18 Nov · 2:24 pm" (processing nav title)
    public static func shortDate(_ d: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        format(d, "d MMM", locale, timeZone) + " · " + time(d, locale: locale, timeZone: timeZone)
    }
    /// "18 Nov" ("named 18 Nov")
    public static func dayMonth(_ d: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        format(d, "d MMM", locale, timeZone)
    }
    /// "Tue 17 Nov" (Voices waiting row)
    public static func dayDate(_ d: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        format(d, "EEE d MMM", locale, timeZone)
    }
    /// "2:29 pm" — lower-case am/pm regardless of locale symbols.
    public static func time(_ d: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        format(d, "h:mm a", locale, timeZone).replacingOccurrences(of: "AM", with: "am").replacingOccurrences(of: "PM", with: "pm")
    }
    /// "1×", "1.5×", "2×", "0.75×"
    public static func rate(_ r: Float) -> String {
        r == r.rounded() ? "\(Int(r))×" : "\(String(format: "%g", r))×"
    }
    private static func format(_ d: Date, _ template: String, _ locale: Locale, _ tz: TimeZone) -> String {
        let f = DateFormatter(); f.locale = locale; f.timeZone = tz; f.dateFormat = template
        return f.string(from: d)
    }
}
