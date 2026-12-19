import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on save choices with a longer window, and chosen spans")
struct SaveChoicesWindowTests {
    typealias F = BufferFixture
    let now = BufferFixture.at(100_000)
    let day = AlwaysOnWindow.day.seconds

    func ending(_ seconds: Double) -> [BufferSegment] { F.run(100_000 - seconds, seconds, id: "0000000a") }

    @Test func underAnHourTheChoicesAreTheSame() {
        for seconds in [3.0, 240, 432, 900, 3570] {
            #expect(SaveChoices.resolve(ending(seconds), now: now, window: day)
                    == SaveChoices.resolve(ending(seconds), now: now), "\(seconds)")
        }
    }

    @Test func overAnHourAllMeansEverythingKept() {
        let hour: [SaveChoice] = [.last(minutes: 5), .last(minutes: 15), .last(minutes: 60)]
        // 14 h kept: All 840 min beside Last hour.
        #expect(SaveChoices.resolve(ending(14 * 3600), now: now, window: day) == hour + [.all(minutes: 840)])
        // The hour's window never offers it.
        #expect(SaveChoices.resolve(ending(14 * 3600), now: now) == hour)
        // Exactly an hour: All would be Last hour again, so it is left out.
        #expect(SaveChoices.resolve(ending(3600), now: now, window: day) == hour)
        #expect(SaveChoices.resolve(ending(3601), now: now, window: day) == hour + [.all(minutes: 61)])
        // Sound older than the window does not count.
        let old = F.run(100_000 - 90_000, 600, id: "0000000b") + ending(7200)
        #expect(SaveChoices.resolve(old, now: now, window: day) == hour + [.all(minutes: 120)])
    }

    @Test func windowsFollowTheWindow() {
        let anchor = F.at(50_000)
        #expect(SaveChoices.window(for: .all(minutes: 840), anchor: anchor, window: day) == (F.at(50_000 - 86_400), anchor))
        #expect(SaveChoices.window(for: .last(minutes: 60), anchor: anchor, window: day) == (F.at(50_000 - 3600), anchor))
        // Last N never reaches past the window.
        #expect(SaveChoices.window(for: .last(minutes: 120), anchor: anchor) == (F.at(50_000 - 3600), anchor))
        #expect(SaveChoices.window(for: .last(minutes: 120), anchor: anchor, window: day) == (F.at(50_000 - 7200), anchor))
    }

    @Test func aSpanIsSavedAsChosen() throws {
        let span = SaveChoice.span(from: F.at(1000), to: F.at(1000 + 3 * 3600 + 30))
        #expect(SaveChoices.window(for: span, anchor: now) == (F.at(1000), F.at(1000 + 3 * 3600 + 30)))
        #expect(SaveChoices.window(for: span, anchor: now, window: day) == (F.at(1000), F.at(1000 + 3 * 3600 + 30)))
        #expect(span.minutes == 181)
        #expect(SaveChoice.span(from: F.at(0), to: F.at(600)).minutes == 10)
        #expect(SaveChoice.span(from: F.at(600), to: F.at(0)).minutes == 0)
    }

    /// A chosen span counts missed time at both ends, like Last N.
    @Test func aSpansMissedSecondsCountBothEnds() throws {
        let segs = F.run(1000, 600, id: "0000000a")                       // 1000 ... 1600
        let choice = SaveChoice.span(from: F.at(900), to: F.at(1700))
        let window = SaveChoices.window(for: choice, anchor: now)
        let plan = try #require(SpanPlanner.plan(segs, from: window.from, to: window.to))
        #expect(abs(plan.audioSeconds - 600) < 0.01)
        #expect(abs(SaveChoices.missedSeconds(plan, choice: choice, window: window) - 200) < 0.01)
    }
}
