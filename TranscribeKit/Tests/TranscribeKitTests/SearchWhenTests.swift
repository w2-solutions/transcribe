import Foundation
import Testing
@testable import TranscribeKit

/// The search's When filter: typed phrases, the intervals they resolve to, chip labels and times of day. "Now" is
/// Tue 1 Dec 2026 10:00 in Sydney, en_AU.
@Suite("Search: When filter")
struct SearchWhenTests {
    static let sydney = TimeZone(identifier: "Australia/Sydney")!
    static let env = SearchEnvironment(now: date(2026, 12, 1, 10, 0), timeZone: sydney, locale: Locale(identifier: "en_AU"))

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = sydney
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    static func day(_ y: Int, _ m: Int, _ d: Int) -> DateRangeFilter { .day(CalendarDay(year: y, month: m, day: d)) }

    func parse(_ s: String) -> WhenPhrase? { WhenPhrase.parse(s, in: Self.env) }

    @Test(arguments: [
        ("today", DateRangeFilter.today), ("Yesterday", .yesterday), ("last week", .last7Days), ("past week", .last7Days),
        ("last 7 days", .last7Days), ("last 30 days", .last30Days), ("past month", .last30Days),
        ("this month", .thisMonth), ("last month", .lastMonth), ("this year", .thisYear),
        // A month: the most recent not in the future.
        ("nov", .month(year: 2026, month: 11)), ("November", .month(year: 2026, month: 11)),
        ("dec", .month(year: 2026, month: 12)), ("jan", .month(year: 2026, month: 1)), ("Sept", .month(year: 2026, month: 9)),
        ("november 2026", .month(year: 2026, month: 11)), ("nov 2025", .month(year: 2025, month: 11)),
        // A day, day first; without a year the most recent not in the future.
        ("18 nov", Self.day(2026, 11, 18)), ("18th November", Self.day(2026, 11, 18)), ("nov 18", Self.day(2026, 11, 18)),
        ("18 Nov 2025", Self.day(2025, 11, 18)), ("18/11", Self.day(2026, 11, 18)), ("18/11/2025", Self.day(2025, 11, 18)),
        ("18/11/26", Self.day(2026, 11, 18)), ("18.11", Self.day(2026, 11, 18)), ("25/12", Self.day(2025, 12, 25)),
        ("1/12", Self.day(2026, 12, 1)), ("2 dec", Self.day(2025, 12, 2)), ("1st dec", Self.day(2026, 12, 1)),
        // A weekday: today counts; "last" is the one before today.
        ("tuesday", Self.day(2026, 12, 1)), ("Tue", Self.day(2026, 12, 1)), ("last tuesday", Self.day(2026, 11, 24)),
        ("mon", Self.day(2026, 11, 30)), ("wednesday", Self.day(2026, 11, 25)), ("Thurs", Self.day(2026, 11, 26)),
        // Case, diacritics and punctuation.
        ("  YESTERDAY. ", .yesterday), ("18 nov,", Self.day(2026, 11, 18)),
    ])
    func datesParse(_ text: String, _ expected: DateRangeFilter) {
        #expect(parse(text) == WhenPhrase(dateRange: expected))
    }

    @Test func timesOfDayParseAloneAndWithADate() {
        #expect(parse("morning") == WhenPhrase(timeOfDay: .morning))
        #expect(parse("Evening") == WhenPhrase(timeOfDay: .evening))
        #expect(parse("yesterday morning") == WhenPhrase(dateRange: .yesterday, timeOfDay: .morning))
        #expect(parse("morning yesterday") == WhenPhrase(dateRange: .yesterday, timeOfDay: .morning))
        #expect(parse("tuesday afternoon") == WhenPhrase(dateRange: Self.day(2026, 12, 1), timeOfDay: .afternoon))
        #expect(parse("18 nov night") == WhenPhrase(dateRange: Self.day(2026, 11, 18), timeOfDay: .night))
        #expect(parse("this afternoon") == WhenPhrase(dateRange: .today, timeOfDay: .afternoon))
        #expect(parse("tonight") == WhenPhrase(dateRange: .today, timeOfDay: .night))
        #expect(parse("last night") == WhenPhrase(dateRange: .yesterday, timeOfDay: .night))
    }

    @Test(arguments: ["", "  ", "18", "2026", "1", "kar", "work", "31 nov", "31/11", "13/13", "0/11", "18/11/1850",
                      "next week", "18 nov extra", "morning evening", "last", "this", "nov 18 2026 morning extra words",
                      "18-", "/11", "123/11", "the morning"])
    func unknownTextIsNil(_ text: String) {
        #expect(parse(text) == nil)
    }

    @Test func tonightBeforeFiveIsTheNightGoingOn() {
        let early = SearchEnvironment(now: Self.date(2026, 12, 1, 1, 30), timeZone: Self.sydney, locale: Locale(identifier: "en_AU"))
        #expect(WhenPhrase.parse("tonight", in: early) == WhenPhrase(dateRange: .yesterday, timeOfDay: .night))
        #expect(WhenPhrase.parse("last night", in: early) == WhenPhrase(dateRange: .yesterday, timeOfDay: .night))
        let late = SearchEnvironment(now: Self.date(2026, 12, 1, 5, 0), timeZone: Self.sydney, locale: Locale(identifier: "en_AU"))
        #expect(WhenPhrase.parse("tonight", in: late) == WhenPhrase(dateRange: .today, timeOfDay: .night))
    }

    /// Numeric dates follow the locale's order (the other order only when the locale's cannot be a date); ISO dates
    /// read the same everywhere.
    @Test func numericDatesFollowTheLocale() {
        func parse(_ text: String, _ locale: String) -> DateRangeFilter? {
            WhenPhrase.parse(text, in: SearchEnvironment(now: Self.env.now, timeZone: Self.sydney,
                                                         locale: Locale(identifier: locale)))?.dateRange
        }
        // en_AU: day first.
        #expect(parse("18/11", "en_AU") == Self.day(2026, 11, 18))
        #expect(parse("1/2", "en_AU") == Self.day(2026, 2, 1))
        #expect(parse("11/18", "en_AU") == Self.day(2026, 11, 18))   // 18 cannot be a month
        #expect(parse("1/2/2025", "en_AU") == Self.day(2025, 2, 1))
        // en_US: month first.
        #expect(parse("11/18", "en_US") == Self.day(2026, 11, 18))
        #expect(parse("1/2", "en_US") == Self.day(2026, 1, 2))
        #expect(parse("18/11", "en_US") == Self.day(2026, 11, 18))   // 18 cannot be a month
        #expect(parse("11/18/2025", "en_US") == Self.day(2025, 11, 18))
        #expect(parse("12.25.25", "en_US") == Self.day(2025, 12, 25))
        // Neither order makes a date.
        #expect(parse("13/13", "en_US") == nil)
        #expect(parse("31/11", "en_AU") == nil)
        #expect(parse("11/31", "en_US") == nil)
        // ISO, year first, in any locale.
        for locale in ["en_AU", "en_US", "de_DE"] {
            #expect(parse("2026-11-18", locale) == Self.day(2026, 11, 18))
            #expect(parse("2025/12/25", locale) == Self.day(2025, 12, 25))
            #expect(parse("2026-11-31", locale) == nil)
            #expect(parse("2026-13-01", locale) == nil)
            #expect(parse("2026-11", locale) == nil)
        }
        #expect(WhenPhrase.monthFirst(SearchEnvironment(locale: Locale(identifier: "en_US"))))
        #expect(!WhenPhrase.monthFirst(SearchEnvironment(locale: Locale(identifier: "en_AU"))))
    }

    @Test func twentyNinthFebruaryIsTheLastLeapYears() {
        #expect(parse("29 feb") == WhenPhrase(dateRange: Self.day(2024, 2, 29)))
        #expect(parse("29/2/2025") == nil)
    }

    @Test func intervalsAreWholeDaysInTheTimeZone() throws {
        let env = Self.env
        func interval(_ f: DateRangeFilter) throws -> DateInterval { try #require(f.interval(in: env)) }
        #expect(try interval(.today) == DateInterval(start: Self.date(2026, 12, 1), end: Self.date(2026, 12, 2)))
        #expect(try interval(.yesterday) == DateInterval(start: Self.date(2026, 11, 30), end: Self.date(2026, 12, 1)))
        #expect(try interval(.last7Days) == DateInterval(start: Self.date(2026, 11, 25), end: Self.date(2026, 12, 2)))
        #expect(try interval(.last30Days) == DateInterval(start: Self.date(2026, 11, 2), end: Self.date(2026, 12, 2)))
        #expect(try interval(.thisMonth) == DateInterval(start: Self.date(2026, 12, 1), end: Self.date(2027, 1, 1)))
        #expect(try interval(.lastMonth) == DateInterval(start: Self.date(2026, 11, 1), end: Self.date(2026, 12, 1)))
        #expect(try interval(.thisYear) == DateInterval(start: Self.date(2026, 1, 1), end: Self.date(2027, 1, 1)))
        #expect(try interval(.month(year: 2026, month: 2)) == DateInterval(start: Self.date(2026, 2, 1), end: Self.date(2026, 3, 1)))
        #expect(try interval(Self.day(2026, 11, 18)) == DateInterval(start: Self.date(2026, 11, 18), end: Self.date(2026, 11, 19)))
        // A custom range includes both ends, in either order.
        let a = CalendarDay(year: 2026, month: 11, day: 12), b = CalendarDay(year: 2026, month: 11, day: 18)
        #expect(try interval(.custom(from: a, to: b)) == DateInterval(start: Self.date(2026, 11, 12), end: Self.date(2026, 11, 19)))
        #expect(try interval(.custom(from: b, to: a)) == interval(.custom(from: a, to: b)))
        // Days and months that do not exist resolve to nothing.
        #expect(Self.day(2026, 11, 31).interval(in: env) == nil)
        #expect(DateRangeFilter.month(year: 2026, month: 13).interval(in: env) == nil)
    }

    @Test func aDayAcrossTheDaylightSavingChangeIsTheWholeDay() throws {
        // Sydney moves its clocks forward on Sun 4 Oct 2026: the day has 23 hours.
        let i = try #require(Self.day(2026, 10, 4).interval(in: Self.env))
        #expect(i.duration == 23 * 3600)
        #expect(i.end == Self.date(2026, 10, 5))
    }

    @Test func theSameFilterResolvesInAnotherTimeZone() throws {
        let london = SearchEnvironment(now: Self.env.now, timeZone: TimeZone(identifier: "Europe/London")!,
                                       locale: Locale(identifier: "en_AU"))
        // 10:00 on 1 Dec in Sydney is 23:00 on 30 Nov in London.
        let today = try #require(DateRangeFilter.today.interval(in: london))
        #expect(today.start == Self.date(2026, 11, 30, 11, 0))   // London midnight, in Sydney time
    }

    @Test func labels() {
        let env = Self.env
        let c = { (y: Int, m: Int, d: Int) in CalendarDay(year: y, month: m, day: d) }
        let cases: [(DateRangeFilter, String, String, String)] = [
            (.today, "Today", "Today", "Today"),
            (.yesterday, "Yesterday", "Yesterday", "Yesterday"),
            (.last7Days, "Last 7 days", "Last 7 days", "Last 7 days"),
            (.last30Days, "Last 30 days", "Last 30 days", "Last 30 days"),
            (.thisMonth, "This month", "This month", "This month"),
            (.lastMonth, "Last month", "Last month", "Last month"),
            (.thisYear, "This year", "This year", "This year"),
            (.month(year: 2026, month: 11), "Nov 2026", "November 2026", "November 2026"),
            (Self.day(2026, 11, 18), "18 Nov", "Wed 18 Nov", "Wednesday 18 November 2026"),
            (Self.day(2025, 11, 18), "18 Nov 2025", "Tue 18 Nov 2025", "Tuesday 18 November 2025"),
            (.custom(from: c(2026, 11, 12), to: c(2026, 11, 18)), "12–18 Nov", "12–18 Nov", "12 to 18 November 2026"),
            (.custom(from: c(2026, 11, 28), to: c(2026, 12, 3)), "28 Nov – 3 Dec", "28 Nov – 3 Dec",
             "28 November to 3 December 2026"),
            (.custom(from: c(2025, 12, 28), to: c(2026, 1, 3)), "28 Dec 2025 – 3 Jan 2026", "28 Dec 2025 – 3 Jan 2026",
             "28 December 2025 to 3 January 2026"),
            (.custom(from: c(2025, 11, 12), to: c(2025, 11, 18)), "12–18 Nov 2025", "12–18 Nov 2025", "12 to 18 November 2025"),
            (.custom(from: c(2026, 11, 18), to: c(2026, 11, 18)), "18 Nov", "18 Nov", "Wednesday 18 November 2026"),
        ]
        for (filter, label, title, spoken) in cases {
            #expect(filter.label(in: env) == label)
            #expect(filter.title(in: env) == title)
            #expect(filter.accessibilityLabel(in: env) == spoken)
        }
    }

    @Test func timeOfDayHours() {
        let expected: [Int: TimeOfDay] = [0: .night, 4: .night, 5: .morning, 11: .morning, 12: .afternoon, 16: .afternoon,
                                          17: .evening, 21: .evening, 22: .night, 23: .night]
        for (hour, time) in expected {
            for t in TimeOfDay.allCases { #expect(t.contains(hour: hour) == (t == time), "\(t) at \(hour)") }
        }
        // Every hour belongs to exactly one time of day.
        for hour in 0..<24 { #expect(TimeOfDay.allCases.filter { $0.contains(hour: hour) }.count == 1) }
        #expect(TimeOfDay.morning.title == "Morning")
        #expect(TimeOfDay.night.hoursText == "22:00–5:00")
        #expect(TimeOfDay.afternoon.accessibilityLabel == "Afternoon, 12 pm to 5 pm")
        // Judged on the start in the environment's time zone.
        #expect(TimeOfDay.morning.contains(Self.date(2026, 12, 1, 9, 2), in: Self.env))
        let utc = SearchEnvironment(now: Self.env.now, timeZone: TimeZone(identifier: "UTC")!, locale: Locale(identifier: "en_AU"))
        #expect(TimeOfDay.night.contains(Self.date(2026, 12, 1, 9, 2), in: utc))   // 22:02 UTC the day before
    }

    @Test func monthsOfRecordingsAreNewestFirstAndDistinct() {
        let dates = [Self.date(2026, 11, 18), Self.date(2026, 11, 17), Self.date(2025, 12, 31, 23), Self.date(2026, 1, 1)]
        #expect(DateRangeFilter.months(of: dates, in: Self.env) == [.month(year: 2026, month: 11), .month(year: 2026, month: 1),
                                                                    .month(year: 2025, month: 12)])
        #expect(DateRangeFilter.months(of: dates, in: Self.env, limit: 1) == [.month(year: 2026, month: 11)])
        #expect(DateRangeFilter.presets.count == 7)
    }
}
