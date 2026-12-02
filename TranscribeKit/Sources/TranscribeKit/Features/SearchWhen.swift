import Foundation

// The Library search's "When" filter (redesign round 3): one date range and at most one time of day, judged on a
// recording's start (`Recording.createdAt`) in the device's time zone. Pure: "now", the calendar, its time zone and its
// locale come in as a `SearchEnvironment`, so tests are deterministic. Nothing here is stored or synced.

/// The clock and calendar a search resolves dates with. The calendar is always Gregorian (a month and year typed by
/// the user are Gregorian ones), in `timeZone`, with `locale` for month and weekday names; the first weekday is the
/// locale's.
public struct SearchEnvironment: Sendable {
    public var now: Date
    public var calendar: Calendar

    public init(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        self.now = now
        self.calendar = calendar
    }

    /// The device's: now, the current time zone and locale.
    public static var current: SearchEnvironment { SearchEnvironment() }

    var timeZone: TimeZone { calendar.timeZone }

    /// The start of the day holding `now`.
    var today: Date { calendar.startOfDay(for: now) }

    func addingDays(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(Double(days) * 86_400)
    }

    /// The start of the day whose night `date` falls in: the night of day D runs from D 22:00 to D+1 5:00, so a start
    /// before 5:00 belongs to the day before. Judged on the wall clock, so a daylight-saving change in the night moves
    /// nothing. (A date range with Night tests this day, not the start itself.)
    func nightDay(of date: Date) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.component(.hour, from: date) < TimeOfDay.night.hours.end ? addingDays(-1, to: start) : start
    }
}

/// A calendar day (Gregorian), independent of time zone until resolved.
public struct CalendarDay: Hashable, Sendable, Codable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year; self.month = month; self.day = day
    }

    /// The day `date` falls on in the environment's time zone.
    public init(_ date: Date, in environment: SearchEnvironment) {
        let c = environment.calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// Orders days: 2026-11-18 → 20261118. (No `Comparable` conformance: one more public `<` slows type-checking of
    /// every comparison in the package's tests.)
    public var ordinal: Int { year * 10_000 + month * 100 + day }

    /// Midnight at the start of the day, or nil when the day does not exist (31 November).
    public func start(in environment: SearchEnvironment) -> Date? {
        let cal = environment.calendar
        guard let date = cal.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let back = cal.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return cal.startOfDay(for: date)
    }
}

/// The date half of the When filter. Each case resolves to a half-open interval of whole days for a given now.
public enum DateRangeFilter: Hashable, Sendable {
    case today
    case yesterday
    /// Today and the six days before it.
    case last7Days
    /// Today and the 29 days before it.
    case last30Days
    case thisMonth
    case lastMonth
    case thisYear
    /// A named month (1...12) of a year.
    case month(year: Int, month: Int)
    /// One day.
    case day(CalendarDay)
    /// From the start of `from` to the end of `to`, both included (they are put in order when resolved).
    case custom(from: CalendarDay, to: CalendarDay)

    /// The When menu's presets, in menu order.
    public static let presets: [DateRangeFilter] = [.today, .yesterday, .last7Days, .last30Days, .thisMonth, .lastMonth,
                                                    .thisYear]

    /// The interval of recording starts it matches (start included, end excluded), or nil for a day or month that
    /// does not exist.
    public func interval(in environment: SearchEnvironment) -> DateInterval? {
        let cal = environment.calendar
        let today = environment.today
        func days(_ start: Date, _ count: Int) -> DateInterval {
            DateInterval(start: start, end: environment.addingDays(count, to: start))
        }
        func monthStart(_ date: Date) -> Date {
            cal.date(from: cal.dateComponents([.year, .month], from: date)) ?? date
        }
        func monthInterval(_ start: Date) -> DateInterval {
            DateInterval(start: start, end: cal.date(byAdding: .month, value: 1, to: start) ?? start)
        }
        switch self {
        case .today: return days(today, 1)
        case .yesterday: return days(environment.addingDays(-1, to: today), 1)
        case .last7Days: return DateInterval(start: environment.addingDays(-6, to: today), end: environment.addingDays(1, to: today))
        case .last30Days: return DateInterval(start: environment.addingDays(-29, to: today), end: environment.addingDays(1, to: today))
        case .thisMonth: return monthInterval(monthStart(environment.now))
        case .lastMonth:
            let start = cal.date(byAdding: .month, value: -1, to: monthStart(environment.now)) ?? today
            return monthInterval(start)
        case .thisYear:
            let start = cal.date(from: cal.dateComponents([.year], from: environment.now)) ?? today
            return DateInterval(start: start, end: cal.date(byAdding: .year, value: 1, to: start) ?? start)
        case .month(let year, let month):
            guard (1...12).contains(month),
                  let start = CalendarDay(year: year, month: month, day: 1).start(in: environment) else { return nil }
            return monthInterval(start)
        case .day(let day):
            return day.start(in: environment).map { days($0, 1) }
        case .custom(let a, let b):
            let (from, to) = a.ordinal <= b.ordinal ? (a, b) : (b, a)
            guard let start = from.start(in: environment), let last = to.start(in: environment) else { return nil }
            return DateInterval(start: start, end: environment.addingDays(1, to: last))
        }
    }

    /// The chip's short label: "Yesterday", "Last 7 days", "Nov 2026", "18 Nov" ("18 Nov 2025" in another year),
    /// "12–18 Nov", "28 Nov – 3 Dec".
    public func label(in environment: SearchEnvironment) -> String {
        let names = MonthNames(environment)
        let year = environment.calendar.component(.year, from: environment.now)
        switch self {
        case .month(let y, let m): return "\(names.short(m)) \(y)"
        case .day(let d): return d.year == year ? "\(d.day) \(names.short(d.month))" : "\(d.day) \(names.short(d.month)) \(d.year)"
        case .custom(let a, let b):
            let (from, to) = a.ordinal <= b.ordinal ? (a, b) : (b, a)
            if from == to { return DateRangeFilter.day(from).label(in: environment) }
            let suffix = to.year == year && from.year == year ? "" : " \(to.year)"
            if from.year == to.year, from.month == to.month {
                return "\(from.day)–\(to.day) \(names.short(to.month))\(suffix)"
            }
            if from.year == to.year {
                return "\(from.day) \(names.short(from.month)) – \(to.day) \(names.short(to.month))\(suffix)"
            }
            return "\(from.day) \(names.short(from.month)) \(from.year) – \(to.day) \(names.short(to.month)) \(to.year)"
        default: return presetTitle
        }
    }

    /// The menu's and a suggestion's title: the label, with a day's weekday ("Tue 24 Nov") and a month in full
    /// ("November 2026").
    public func title(in environment: SearchEnvironment) -> String {
        let names = MonthNames(environment)
        switch self {
        case .month(let y, let m): return "\(names.full(m)) \(y)"
        case .day(let d):
            guard let start = d.start(in: environment) else { return label(in: environment) }
            let weekday = environment.calendar.component(.weekday, from: start)
            return "\(names.shortWeekday(weekday)) \(label(in: environment))"
        default: return label(in: environment)
        }
    }

    /// What VoiceOver reads: "Yesterday", "November 2026", "Tuesday 24 November 2026", "12 to 18 November 2026".
    public func accessibilityLabel(in environment: SearchEnvironment) -> String {
        let names = MonthNames(environment)
        func long(_ d: CalendarDay) -> String { "\(d.day) \(names.full(d.month)) \(d.year)" }
        switch self {
        case .month(let y, let m): return "\(names.full(m)) \(y)"
        case .day(let d):
            guard let start = d.start(in: environment) else { return long(d) }
            return "\(names.fullWeekday(environment.calendar.component(.weekday, from: start))) \(long(d))"
        case .custom(let a, let b):
            let (from, to) = a.ordinal <= b.ordinal ? (a, b) : (b, a)
            if from == to { return DateRangeFilter.day(from).accessibilityLabel(in: environment) }
            if from.year == to.year, from.month == to.month {
                return "\(from.day) to \(to.day) \(names.full(to.month)) \(to.year)"
            }
            if from.year == to.year {
                return "\(from.day) \(names.full(from.month)) to \(to.day) \(names.full(to.month)) \(to.year)"
            }
            return "\(long(from)) to \(long(to))"
        default: return presetTitle
        }
    }

    private var presetTitle: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .last7Days: "Last 7 days"
        case .last30Days: "Last 30 days"
        case .thisMonth: "This month"
        case .lastMonth: "Last month"
        case .thisYear: "This year"
        case .month, .day, .custom: ""
        }
    }

    /// The months that hold at least one of `dates`, newest first: the When menu's named months.
    public static func months(of dates: [Date], in environment: SearchEnvironment, limit: Int = 24) -> [DateRangeFilter] {
        var seen = Set<Int>()
        var months: [(Int, Int)] = []
        for date in dates {
            let c = environment.calendar.dateComponents([.year, .month], from: date)
            guard let y = c.year, let m = c.month, seen.insert(y * 100 + m).inserted else { continue }
            months.append((y, m))
        }
        return months.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 > $1.1 }.prefix(max(0, limit)).map { .month(year: $0.0, month: $0.1) }
    }
}

/// The time half of the When filter, judged on the hour a recording started in the device's time zone.
public enum TimeOfDay: String, CaseIterable, Hashable, Sendable {
    /// 5:00 to 12:00.
    case morning
    /// 12:00 to 17:00.
    case afternoon
    /// 17:00 to 22:00.
    case evening
    /// 22:00 to 5:00. With a date it is that day's night, from 22:00 to 5:00 the next morning ("last night" at 1:00
    /// is yesterday 22:00 to today 5:00), not the day's own early hours (`SearchEnvironment.nightDay(of:)`).
    case night

    /// Start hour (included) and end hour (excluded); night wraps past midnight.
    public var hours: (start: Int, end: Int) {
        switch self {
        case .morning: (5, 12)
        case .afternoon: (12, 17)
        case .evening: (17, 22)
        case .night: (22, 5)
        }
    }

    public func contains(hour: Int) -> Bool {
        let (s, e) = hours
        return s < e ? (s..<e).contains(hour) : (hour >= s || hour < e)
    }

    public func contains(_ date: Date, in environment: SearchEnvironment) -> Bool {
        contains(hour: environment.calendar.component(.hour, from: date))
    }

    /// "Morning".
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// The menu's detail: "5:00–12:00".
    public var hoursText: String { "\(hours.start):00–\(hours.end):00" }

    /// "Morning, 5 am to 12 pm".
    public var accessibilityLabel: String {
        switch self {
        case .morning: "Morning, 5 am to 12 pm"
        case .afternoon: "Afternoon, 12 pm to 5 pm"
        case .evening: "Evening, 5 pm to 10 pm"
        case .night: "Night, 10 pm to 5 am"
        }
    }
}

/// A typed date or time of day, parsed: "yesterday", "last week", "nov", "18 nov", "18/11", "november 2026",
/// "tuesday", "morning", "yesterday morning". At least one half is set.
public struct WhenPhrase: Hashable, Sendable {
    public var dateRange: DateRangeFilter?
    public var timeOfDay: TimeOfDay?

    public init(dateRange: DateRangeFilter? = nil, timeOfDay: TimeOfDay? = nil) {
        self.dateRange = dateRange; self.timeOfDay = timeOfDay
    }

    /// The forms it reads (case, diacritics and surrounding punctuation ignored; English names, plus the locale's own
    /// month and weekday names):
    /// - today, yesterday; last week, past week, last 7 days (Last 7 days); last 30 days, past month (Last 30 days);
    ///   this month, last month, this year
    /// - a month ("nov", "november"): the most recent such month not in the future; with a year ("nov 2026")
    /// - a day: "18 nov", "18th november", "nov 18", "18 nov 2026", numbers in the locale's order ("18/11" in
    ///   en_AU, "11/18" in en_US; the other order when the locale's cannot be a date: "18/11" in en_US), with an
    ///   optional year ("18/11/2026", "18/11/26"; also with "." or "-"), and ISO "2026-11-18"; without a year the most
    ///   recent such day not in the future
    /// - a weekday ("tuesday", "tue"): the most recent one, today included; "last tuesday": the one before today
    /// - a time of day (morning, afternoon, evening, night) alone, before or after any of the above;
    ///   "this morning", "this afternoon", "this evening", "tonight" (today's night; before 5:00 the night still going
    ///   on, yesterday's), "last night" (yesterday's night, which reaches 5:00 today)
    /// Anything else is nil; numbers alone ("18", "2026") are never a date; a day that does not exist is nil.
    public static func parse(_ text: String, in environment: SearchEnvironment) -> WhenPhrase? {
        var tokens = tokenize(text)
        guard !tokens.isEmpty, tokens.count <= 5 else { return nil }
        // Idioms that set both halves.
        switch tokens.joined(separator: " ") {
        case "tonight":
            // Before 5:00 the night going on began yesterday.
            let early = environment.calendar.component(.hour, from: environment.now) < TimeOfDay.night.hours.end
            return WhenPhrase(dateRange: early ? .yesterday : .today, timeOfDay: .night)
        case "last night": return WhenPhrase(dateRange: .yesterday, timeOfDay: .night)
        default: break
        }
        if tokens.count == 2, tokens[0] == "this", let t = TimeOfDay(rawValue: tokens[1]) {
            return WhenPhrase(dateRange: .today, timeOfDay: t)
        }
        var time: TimeOfDay?
        if let t = TimeOfDay(rawValue: tokens.last!) { time = t; tokens.removeLast() }
        else if let t = TimeOfDay(rawValue: tokens[0]) { time = t; tokens.removeFirst() }
        if tokens.isEmpty { return time.map { WhenPhrase(timeOfDay: $0) } }
        guard let range = parseDate(tokens, environment) else { return nil }
        return WhenPhrase(dateRange: range, timeOfDay: time)
    }

    /// Lower-cased, diacritics folded, split on spaces and commas; trailing full stops and ordinal suffixes kept
    /// for `day(_:)` to read.
    static func tokenize(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return folded.split(whereSeparator: { $0.isWhitespace || $0 == "," })
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: ".!?;:()'\"")) }
            .filter { !$0.isEmpty }
    }

    private static func parseDate(_ t: [String], _ env: SearchEnvironment) -> DateRangeFilter? {
        let joined = t.joined(separator: " ")
        switch joined {
        case "today": return .today
        case "yesterday": return .yesterday
        case "last week", "past week", "last 7 days", "past 7 days": return .last7Days
        case "last 30 days", "past 30 days", "past month": return .last30Days
        case "this month": return .thisMonth
        case "last month": return .lastMonth
        case "this year": return .thisYear
        default: break
        }
        let names = MonthNames(env)
        if t.count == 1, let weekday = names.weekday(t[0]) { return .day(recentWeekday(weekday, strictlyBefore: false, env)) }
        if t.count == 2, t[0] == "last", let weekday = names.weekday(t[1]) {
            return .day(recentWeekday(weekday, strictlyBefore: true, env))
        }
        // Numbers: 18/11, 18/11/2026, 18/11/26 (the locale's order), 2026-11-18.
        if t.count == 1, let d = numericDay(t[0], env) { return .day(d) }
        // Month alone, or with a year.
        if t.count == 1, let m = names.month(t[0]) { return recentMonth(m, env) }
        if t.count == 2, let m = names.month(t[0]), let y = year(t[1]) { return .month(year: y, month: m) }
        // Day and month, either order, optional year.
        if t.count == 2 || t.count == 3 {
            var day: Int?, month: Int?
            if let d = dayNumber(t[0]), let m = names.month(t[1]) { day = d; month = m }
            else if let m = names.month(t[0]), let d = dayNumber(t[1]) { day = d; month = m }
            guard let day, let month else { return nil }
            if t.count == 3 {
                guard let y = year(t[2]) else { return nil }
                let d = CalendarDay(year: y, month: month, day: day)
                return d.start(in: env) == nil ? nil : .day(d)
            }
            return recentDay(month: month, day: day, env).map { .day($0) }
        }
        return nil
    }

    /// "18", "18th", "1st", "2nd", "3rd" → 1...31.
    static func dayNumber(_ s: String) -> Int? {
        var digits = s
        for suffix in ["st", "nd", "rd", "th"] where digits.hasSuffix(suffix) { digits.removeLast(2); break }
        guard !digits.isEmpty, digits.count <= 2, digits.allSatisfy(\.isASCIIDigit), let n = Int(digits),
              (1...31).contains(n) else { return nil }
        return n
    }

    /// A four-digit year from 1970 to 2100.
    static func year(_ s: String) -> Int? {
        guard s.count == 4, s.allSatisfy(\.isASCIIDigit), let y = Int(s), (1970...2100).contains(y) else { return nil }
        return y
    }

    private static func numericDay(_ s: String, _ env: SearchEnvironment) -> CalendarDay? {
        let separators: Set<Character> = ["/", ".", "-"]
        let parts = s.split(whereSeparator: { separators.contains($0) }).map(String.init)
        guard parts.count == 2 || parts.count == 3, s.contains(where: { separators.contains($0) }),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }) else { return nil }
        // ISO, year first: 2026-11-18 (also 2026/11/18).
        if parts.count == 3, parts[0].count == 4 {
            guard let y = year(parts[0]), parts[1].count <= 2, parts[2].count <= 2,
                  let month = Int(parts[1]), let day = Int(parts[2]), (1...12).contains(month), (1...31).contains(day)
            else { return nil }
            let d = CalendarDay(year: y, month: month, day: day)
            return d.start(in: env) == nil ? nil : d
        }
        guard parts[0].count <= 2, parts[1].count <= 2, let a = Int(parts[0]), let b = Int(parts[1]) else { return nil }
        // The locale's order; the other one only when the locale's cannot be a date ("18/11" in en_US).
        var (day, month) = monthFirst(env) ? (b, a) : (a, b)
        if !(1...12).contains(month), (1...12).contains(day) { (day, month) = (month, day) }
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        if parts.count == 3 {
            let y: Int
            if parts[2].count == 2, let short = Int(parts[2]) { y = 2000 + short }
            else if let full = year(parts[2]) { y = full }
            else { return nil }
            let d = CalendarDay(year: y, month: month, day: day)
            return d.start(in: env) == nil ? nil : d
        }
        return recentDay(month: month, day: day, env)
    }

    /// Whether the locale writes the month before the day in numeric dates (en_US "11/18"; en_AU and most others
    /// "18/11"), from its own short date pattern.
    static func monthFirst(_ env: SearchEnvironment) -> Bool {
        let locale = env.calendar.locale ?? .current
        guard let pattern = DateFormatter.dateFormat(fromTemplate: "dM", options: 0, locale: locale),
              let m = pattern.firstIndex(of: "M"), let d = pattern.firstIndex(of: "d") else { return false }
        return m < d
    }

    /// The most recent `month` not in the future: this year's when it has begun, else last year's.
    private static func recentMonth(_ month: Int, _ env: SearchEnvironment) -> DateRangeFilter {
        let now = CalendarDay(env.now, in: env)
        return .month(year: month <= now.month ? now.year : now.year - 1, month: month)
    }

    /// The most recent day `day month` that is not in the future (today counts); nil when no such day exists in
    /// either year (29 February in a run of non-leap years, 31 November).
    private static func recentDay(month: Int, day: Int, _ env: SearchEnvironment) -> CalendarDay? {
        let now = CalendarDay(env.now, in: env)
        for y in [now.year, now.year - 1, now.year - 2, now.year - 3, now.year - 4] {
            let d = CalendarDay(year: y, month: month, day: day)
            if d.ordinal <= now.ordinal, d.start(in: env) != nil { return d }
        }
        return nil
    }

    private static func recentWeekday(_ weekday: Int, strictlyBefore: Bool, _ env: SearchEnvironment) -> CalendarDay {
        let todayWeekday = env.calendar.component(.weekday, from: env.today)
        var back = (todayWeekday - weekday + 7) % 7
        if back == 0, strictlyBefore { back = 7 }
        return CalendarDay(env.addingDays(-back, to: env.today), in: env)
    }
}

/// Month and weekday names: English (always read) and the locale's own; Gregorian numbering (month 1 = January,
/// weekday 1 = Sunday).
struct MonthNames {
    let environment: SearchEnvironment

    init(_ environment: SearchEnvironment) { self.environment = environment }

    static let englishMonths = ["january", "february", "march", "april", "may", "june", "july", "august", "september",
                                "october", "november", "december"]
    static let englishWeekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    /// Extra English abbreviations beyond the first three letters.
    static let extraMonthForms: [String: Int] = ["sept": 9]
    static let extraWeekdayForms: [String: Int] = ["tues": 3, "weds": 4, "thur": 5, "thurs": 5]

    private var calendar: Calendar { environment.calendar }

    func short(_ month: Int) -> String { symbol(calendar.shortMonthSymbols, month) }
    func full(_ month: Int) -> String { symbol(calendar.monthSymbols, month) }
    func shortWeekday(_ weekday: Int) -> String { symbol(calendar.shortWeekdaySymbols, weekday) }
    func fullWeekday(_ weekday: Int) -> String { symbol(calendar.weekdaySymbols, weekday) }

    private func symbol(_ symbols: [String], _ oneBased: Int) -> String {
        symbols.indices.contains(oneBased - 1) ? symbols[oneBased - 1].replacingOccurrences(of: ".", with: "") : "\(oneBased)"
    }

    /// 1...12 for a full name or an abbreviation of at least three letters' standard form ("nov", "sept").
    func month(_ token: String) -> Int? {
        Self.lookup(token, english: Self.englishMonths, extra: Self.extraMonthForms,
                    local: calendar.monthSymbols + calendar.shortMonthSymbols, localCount: 12)
    }

    /// 1...7 (Sunday = 1) for a full name or a standard abbreviation ("tue", "tues").
    func weekday(_ token: String) -> Int? {
        Self.lookup(token, english: Self.englishWeekdays, extra: Self.extraWeekdayForms,
                    local: calendar.weekdaySymbols + calendar.shortWeekdaySymbols, localCount: 7)
    }

    private static func lookup(_ token: String, english: [String], extra: [String: Int], local: [String],
                               localCount: Int) -> Int? {
        if let i = english.firstIndex(where: { $0 == token || String($0.prefix(3)) == token }) { return i + 1 }
        if let n = extra[token] { return n }
        for (i, name) in local.enumerated() {
            let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if !folded.isEmpty, folded == token { return i % localCount + 1 }
        }
        return nil
    }

    /// Every English word a typed prefix may complete to (suggestions): months, weekdays, times of day.
    static var completionWords: [String] {
        englishMonths + englishWeekdays + TimeOfDay.allCases.map(\.rawValue)
    }
}

extension Character {
    /// "0" to "9" only.
    var isASCIIDigit: Bool { isASCII && isWholeNumber }
}
