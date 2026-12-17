import Foundation

// The timeline's date sections (decided 2026-12-17 at Liam's request, replacing Group by Day, Week, Month or Year:
// `home-timeline.md` "The timeline"). Always the same relative headings, newest first, so the list reads like a
// diary when it is scrolled:
//
//   Today · Yesterday · each earlier day of this week by name ("Monday") · Last week · Earlier this month ·
//   then one section per month: "November", or "December 2025" for a month of another year.
//
// A heading shows only when a recording falls under it. Pure: the clock, calendar and locale come in, so tests are
// deterministic (`TimelineDateSectionsTests`).

/// What a row's gutter shows under a section (`TimelineDateBucket.gutter`).
public enum TimelineGutterStyle: Sendable, Equatable {
    /// "2:24 pm": a section of one day (Today, Yesterday, a weekday).
    case time
    /// "Wed 2:24 pm": Last week.
    case weekdayTime
    /// "16 Dec": Earlier this month and the month sections.
    case dayMonth
}

/// One section's span of time, heading and gutter.
public struct TimelineDateBucket: Equatable, Sendable {
    /// From the section's first moment up to (not including) the next newer section's first moment. Today's runs on
    /// to `Date.distantFuture`.
    public var interval: DateInterval
    public var heading: String
    public var gutter: TimelineGutterStyle

    public init(interval: DateInterval, heading: String, gutter: TimelineGutterStyle) {
        self.interval = interval; self.heading = heading; self.gutter = gutter
    }

    public func contains(_ date: Date) -> Bool { interval.start <= date && date < interval.end }
}

/// The relative sections for one `now`, in one calendar and locale.
///
/// The rule, newest first (every section is a span of the calendar's days, in its time zone):
/// - **Today**: from the start of today. A recording dated later (a device whose clock runs ahead) is under Today too.
/// - **Yesterday**: the day before, even when it falls in last week (a Monday's yesterday, where weeks start on
///   Monday).
/// - **This week's other days**, each by its weekday name ("Monday", in `locale`): the days of the current week
///   (it starts on `calendar.firstWeekday`; build the calendar with `TimelineModel.calendar(timeZone:locale:)`) before
///   yesterday.
/// - **Last week**: the previous calendar week, less any day Yesterday took.
/// - **Earlier this month**: this month's days before last week, when there are any (none in the first week or two of
///   a month, when last week began in the month before).
/// - **Months**: everything older, one section per calendar month ("November"), with the year when it is not this
///   year ("December 2025"); the newest one ends where the sections above begin, so no day is in two sections.
public struct TimelineDateSections {
    /// Today, Yesterday, the weekdays, Last week and Earlier this month as they apply, newest first, contiguous.
    public let fixed: [TimelineDateBucket]
    private let calendar: Calendar
    private let thisYear: Int
    private let monthName: DateFormatter
    private let monthNameYear: DateFormatter

    public static let today = "Today"
    public static let yesterday = "Yesterday"
    public static let lastWeek = "Last week"
    public static let earlierThisMonth = "Earlier this month"

    public init(now: Date, calendar: Calendar, locale: Locale) {
        self.calendar = calendar
        thisYear = calendar.component(.year, from: now)
        func make(_ pattern: String) -> DateFormatter {
            let f = DateFormatter()
            // The locale first: setting it resets the formatter's calendar to the locale's own.
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.dateFormat = pattern
            return f
        }
        monthName = make("LLLL")
        monthNameYear = make("LLLL yyyy")
        let weekdayName = make("EEEE")

        var buckets: [TimelineDateBucket] = []
        // The oldest start so far: each newer section ends where the next older one would begin.
        var floor = Date.distantFuture
        func add(_ start: Date?, _ heading: String, _ gutter: TimelineGutterStyle) {
            guard let start, start < floor else { return }
            buckets.append(TimelineDateBucket(interval: DateInterval(start: start, end: floor), heading: heading,
                                              gutter: gutter))
            floor = start
        }

        let todayStart = calendar.startOfDay(for: now)
        add(todayStart, Self.today, .time)
        // One day back from now (not from the start of today), so a day that starts at 1:00 (a daylight-saving
        // change at midnight) still finds yesterday.
        let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: now).map { calendar.startOfDay(for: $0) }
        add(yesterdayStart, Self.yesterday, .time)

        // This week's days before yesterday, newest first, each by its name (at most five of them).
        if let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start, var day = yesterdayStart {
            for _ in 0..<7 {
                guard let earlier = calendar.date(byAdding: .day, value: -1, to: day) else { break }
                day = calendar.startOfDay(for: earlier)
                guard day >= weekStart else { break }
                add(day, weekdayName.string(from: day), .time)
            }
        }

        let lastWeekStart = calendar.date(byAdding: .weekOfYear, value: -1, to: now)
            .flatMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start }
        add(lastWeekStart, Self.lastWeek, .weekdayTime)
        add(calendar.dateInterval(of: .month, for: now)?.start, Self.earlierThisMonth, .dayMonth)
        fixed = buckets
    }

    /// The section holding `date`: one of `fixed`, else its calendar month up to the oldest of `fixed`.
    public func bucket(for date: Date) -> TimelineDateBucket {
        if let hit = fixed.first(where: { date >= $0.interval.start }) { return hit }
        let floor = fixed.last?.interval.start ?? .distantFuture
        let month = calendar.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 1)
        let end = min(month.end, floor)
        let year = calendar.component(.year, from: month.start)
        let heading = (year == thisYear ? monthName : monthNameYear).string(from: month.start)
        return TimelineDateBucket(interval: DateInterval(start: month.start, end: max(end, month.start)),
                                  heading: heading, gutter: .dayMonth)
    }
}
