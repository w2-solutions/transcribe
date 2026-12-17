import Foundation
import Testing
@testable import TranscribeKit

// The timeline's relative date sections (`TimelineDateSections`, decided 2026-12-17; `home-timeline.md` "The
// timeline"): Today, Yesterday, this week's other days by name, Last week, Earlier this month, then months, with the
// year for another year's months. Boundaries at midnight, the week's first day (Monday in Australia, Sunday in the
// US), a month that began this week or last, and the year's end.
@Suite("TimelineDateSections")
struct TimelineDateSectionsTests {
    static let sydney = TimeZone(identifier: "Australia/Sydney")!
    static let au = Locale(identifier: "en_AU")
    static let us = Locale(identifier: "en_US")

    static func cal(_ locale: Locale = au) -> Calendar { TimelineModel.calendar(timeZone: sydney, locale: locale) }

    static func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0, _ s: Int = 0) -> Date {
        cal().date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    static func sections(now: Date, locale: Locale = au) -> TimelineDateSections {
        TimelineDateSections(now: now, calendar: cal(locale), locale: locale)
    }

    /// Wednesday 16 December 2026, 3:30 pm in Sydney (the canvas seed's clock).
    static let wednesday = date(2026, 12, 16, 15, 30)

    static func heading(_ date: Date, now: Date = wednesday, locale: Locale = au) -> String {
        sections(now: now, locale: locale).bucket(for: date).heading
    }

    // MARK: The ladder

    @Test func aWednesdayInAustralia() {
        let s = Self.sections(now: Self.wednesday)
        #expect(s.fixed.map(\.heading) == ["Today", "Yesterday", "Monday", "Last week", "Earlier this month"])
        #expect(s.fixed.map(\.interval.start) == [Self.date(2026, 12, 16, 0), Self.date(2026, 12, 15, 0),
                                                  Self.date(2026, 12, 14, 0), Self.date(2026, 12, 7, 0),
                                                  Self.date(2026, 12, 1, 0)])
        #expect(s.fixed.map(\.gutter) == [.time, .time, .time, .weekdayTime, .dayMonth])
        // Contiguous: each section ends where the newer one begins; Today runs on.
        #expect(s.fixed[0].interval.end == .distantFuture)
        for i in 1..<s.fixed.count { #expect(s.fixed[i].interval.end == s.fixed[i - 1].interval.start) }
    }

    @Test func monthsAfterTheFixedSections() {
        let s = Self.sections(now: Self.wednesday)
        let november = s.bucket(for: Self.date(2026, 11, 20))
        #expect(november.heading == "November" && november.gutter == .dayMonth)
        #expect(november.interval == DateInterval(start: Self.date(2026, 11, 1, 0), end: Self.date(2026, 12, 1, 0)))
        #expect(s.bucket(for: Self.date(2026, 1, 5)).heading == "January")
        #expect(s.bucket(for: Self.date(2025, 12, 20)).heading == "December 2025")
        #expect(s.bucket(for: Self.date(2024, 3, 2)).heading == "March 2024")
    }

    @Test func aFutureDateIsToday() {
        #expect(Self.heading(Self.date(2026, 12, 18, 9)) == "Today")
        #expect(Self.heading(Self.date(2027, 2, 1)) == "Today")
    }

    // MARK: Midnight

    @Test func midnightIsTheBoundaryOfEverySection() {
        #expect(Self.heading(Self.date(2026, 12, 16, 0, 0, 0)) == "Today")
        #expect(Self.heading(Self.date(2026, 12, 15, 23, 59, 59)) == "Yesterday")
        #expect(Self.heading(Self.date(2026, 12, 15, 0, 0, 0)) == "Yesterday")
        #expect(Self.heading(Self.date(2026, 12, 14, 23, 59, 59)) == "Monday")
        #expect(Self.heading(Self.date(2026, 12, 14, 0, 0, 0)) == "Monday")
        #expect(Self.heading(Self.date(2026, 12, 13, 23, 59, 59)) == "Last week")
        #expect(Self.heading(Self.date(2026, 12, 7, 0, 0, 0)) == "Last week")
        #expect(Self.heading(Self.date(2026, 12, 6, 23, 59, 59)) == "Earlier this month")
        #expect(Self.heading(Self.date(2026, 12, 1, 0, 0, 0)) == "Earlier this month")
        #expect(Self.heading(Self.date(2026, 11, 30, 23, 59, 59)) == "November")
    }

    // MARK: The week's first day

    @Test func onAMondayYesterdayIsLastWeeksSunday() {
        let monday = Self.date(2026, 12, 14, 10)
        let s = Self.sections(now: monday)
        #expect(s.fixed.map(\.heading) == ["Today", "Yesterday", "Last week", "Earlier this month"])
        // Last week is Monday to Saturday: Sunday is Yesterday.
        #expect(s.fixed[2].interval == DateInterval(start: Self.date(2026, 12, 7, 0), end: Self.date(2026, 12, 13, 0)))
    }

    @Test func onASundayEveryEarlierDayOfTheWeekHasItsName() {
        let sunday = Self.date(2026, 12, 20, 10)
        #expect(Self.sections(now: sunday).fixed.map(\.heading)
                == ["Today", "Yesterday", "Friday", "Thursday", "Wednesday", "Tuesday", "Monday", "Last week",
                    "Earlier this month"])
    }

    @Test func weeksStartOnSundayInTheUS() {
        let s = Self.sections(now: Self.wednesday, locale: Self.us)
        #expect(s.fixed.map(\.heading) == ["Today", "Yesterday", "Monday", "Sunday", "Last week", "Earlier this month"])
        #expect(s.fixed[4].interval.start == Self.date(2026, 12, 6, 0))
        #expect(Self.heading(Self.date(2026, 12, 13, 9), locale: Self.us) == "Sunday")
        #expect(Self.heading(Self.date(2026, 12, 13, 9)) == "Last week")
    }

    // MARK: Month and year rollover

    /// Thursday 3 December: the week began on Monday 30 November and last week is all November, so there is no
    /// "Earlier this month", and November ends where last week begins.
    @Test func aMonthThatBeganThisWeek() {
        let thursday = Self.date(2026, 12, 3, 10)
        let s = Self.sections(now: thursday)
        #expect(s.fixed.map(\.heading) == ["Today", "Yesterday", "Tuesday", "Monday", "Last week"])
        #expect(Self.heading(Self.date(2026, 11, 30, 9), now: thursday) == "Monday")
        #expect(Self.heading(Self.date(2026, 11, 23, 0, 0, 0), now: thursday) == "Last week")
        let november = s.bucket(for: Self.date(2026, 11, 22, 23, 59, 59))
        #expect(november.heading == "November")
        #expect(november.interval == DateInterval(start: Self.date(2026, 11, 1, 0), end: Self.date(2026, 11, 23, 0)))
    }

    /// Wednesday 9 December: last week (30 Nov – 6 Dec) straddles the months; Earlier this month is not needed.
    @Test func lastWeekAcrossTheMonths() {
        let now = Self.date(2026, 12, 9, 10)
        let s = Self.sections(now: now)
        #expect(s.fixed.map(\.heading) == ["Today", "Yesterday", "Monday", "Last week"])
        #expect(Self.heading(Self.date(2026, 11, 30, 9), now: now) == "Last week")
        #expect(Self.heading(Self.date(2026, 11, 29, 9), now: now) == "November")
    }

    /// Thursday 1 January 2026: this week began on Monday 29 December 2025.
    @Test func theYearsEnd() {
        let newYear = Self.date(2026, 1, 1, 10)
        let s = Self.sections(now: newYear)
        #expect(s.fixed.map(\.heading) == ["Today", "Yesterday", "Tuesday", "Monday", "Last week"])
        #expect(Self.heading(Self.date(2025, 12, 31, 23, 59, 59), now: newYear) == "Yesterday")
        #expect(Self.heading(Self.date(2025, 12, 30, 9), now: newYear) == "Tuesday")
        #expect(Self.heading(Self.date(2025, 12, 24, 9), now: newYear) == "Last week")
        #expect(Self.heading(Self.date(2025, 12, 10, 9), now: newYear) == "December 2025")
        #expect(Self.heading(Self.date(2025, 11, 3, 9), now: newYear) == "November 2025")
        // Seen from March, January has no year and December 2025 has.
        let march = Self.date(2026, 3, 4, 10)
        #expect(Self.heading(Self.date(2026, 1, 2, 9), now: march) == "January")
        #expect(Self.heading(Self.date(2025, 12, 17, 9), now: march) == "December 2025")
    }

    // MARK: Daylight saving

    /// Sydney's clocks went forward at 2 am on Sunday 4 October 2026: a 23-hour day is still one Yesterday.
    @Test func aShortDayIsStillOneDay() {
        let monday = Self.date(2026, 10, 5, 10)
        #expect(Self.heading(Self.date(2026, 10, 4, 1, 30), now: monday) == "Yesterday")
        #expect(Self.heading(Self.date(2026, 10, 4, 23, 30), now: monday) == "Yesterday")
        #expect(Self.heading(Self.date(2026, 10, 3, 23, 30), now: monday) == "Last week")
    }
}
