import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on save choices")
struct SaveChoicesTests {
    typealias F = BufferFixture
    let now = BufferFixture.at(10_000)

    /// One run of `seconds` ending at now.
    func ending(_ seconds: Double) -> [BufferSegment] { F.run(10_000 - seconds, seconds, id: "0000000a") }

    @Test func twoSecondsOfAudioOffersNothing() {
        #expect(SaveChoices.resolve(ending(2), now: now) == [])
        #expect(SaveChoices.resolve([], now: now) == [])
        // 2 s heard 50 min ago is still nothing, however far back it reaches.
        #expect(SaveChoices.resolve([F.seg(10_000 - 3000, 2)], now: now) == [])
        #expect(SaveChoices.resolve(ending(3), now: now) == [.all(minutes: 1)])
    }

    @Test func underFiveMinutesOffersAll() {
        #expect(SaveChoices.resolve(ending(240), now: now) == [.all(minutes: 4)])
        #expect(SaveChoices.resolve(ending(299), now: now) == [.all(minutes: 5)])
    }

    @Test func fiveToFifteenMinutes() {
        #expect(SaveChoices.resolve(ending(300), now: now) == [.last(minutes: 5), .all(minutes: 5)])
        #expect(SaveChoices.resolve(ending(432), now: now) == [.last(minutes: 5), .all(minutes: 8)])   // 7 min 12 s
        #expect(SaveChoices.resolve(ending(899), now: now) == [.last(minutes: 5), .all(minutes: 15)])
    }

    @Test func fifteenToSixtyMinutes() {
        #expect(SaveChoices.resolve(ending(900), now: now) == [.last(minutes: 5), .last(minutes: 15), .all(minutes: 15)])
        #expect(SaveChoices.resolve(ending(3570), now: now) == [.last(minutes: 5), .last(minutes: 15), .all(minutes: 60)])
    }

    @Test func anHourOrMoreOffersTheLastHour() {
        let hour: [SaveChoice] = [.last(minutes: 5), .last(minutes: 15), .last(minutes: 60)]
        #expect(SaveChoices.resolve(ending(3600), now: now) == hour)
        #expect(SaveChoices.resolve(ending(7200), now: now) == hour)
    }

    @Test func reachSpansGaps() {
        let segs = [F.seg(10_000 - 3000, 10, run: "0000000a"), F.seg(10_000 - 60, 60, run: "0000000b")]
        #expect(SaveChoices.resolve(segs, now: now) == [.last(minutes: 5), .last(minutes: 15), .all(minutes: 50)])
        // Segments that ended before the hour do not count.
        let old = [F.seg(10_000 - 5000, 60, run: "0000000c"), F.seg(10_000 - 60, 60, run: "0000000b")]
        #expect(SaveChoices.resolve(old, now: now) == [.all(minutes: 1)])
    }

    @Test func aFrozenClockCountsFromTheNewestEnd() {
        let segs = F.run(10_000, 400, id: "0000000a")    // all of it after "now"
        #expect(SaveChoices.resolve(segs, now: now) == [.last(minutes: 5), .all(minutes: 7)])
    }

    @Test func windows() {
        let anchor = F.at(5000)
        #expect(SaveChoices.window(for: .last(minutes: 15), anchor: anchor) == (F.at(5000 - 900), anchor))
        // All saves the whole last hour, whatever minutes its label carries.
        #expect(SaveChoices.window(for: .all(minutes: 7), anchor: anchor) == (F.at(5000 - 3600), anchor))
        #expect(SaveChoices.window(for: .all(minutes: 75), anchor: anchor) == (F.at(5000 - 3600), anchor))
        #expect(SaveChoice.all(minutes: 7).minutes == 7)
    }

    /// "All 20 min" drawn at a reach of 19 min 55 s and chosen 14 s later, when the reach is 20 min 9 s: the save still
    /// starts at the oldest sound, not 20 minutes back.
    @Test func allFromAStaleLabelSavesFromTheOldestSound() throws {
        let drawnAt = now
        let segs = F.run(10_000 - 1195, 1195 + 14, id: "0000000a")
        #expect(SaveChoices.resolve(segs.filter { $0.end <= drawnAt }, now: drawnAt).last == .all(minutes: 20))
        let anchor = SpanPlanner.anchor(segs, now: now.addingTimeInterval(14))
        let window = SaveChoices.window(for: .all(minutes: 20), anchor: anchor)
        let plan = try #require(SpanPlanner.plan(segs, from: window.from, to: window.to))
        #expect(F.same(plan.wallStart, segs[0].start), "from the oldest buffered sound")
        #expect(abs(plan.audioSeconds - 1209) < 0.01)
        #expect(abs(SaveChoices.missedSeconds(plan, choice: .all(minutes: 20), window: window)) < 0.01)
    }

    /// The missed time the toast reports counts gaps at either end of the last N minutes, not just between pieces.
    @Test func missedSecondsCountTheEnds() throws {
        // A 4 min gap, then 1 min of sound up to now: Last 5 min holds 1 min.
        let leading = F.run(10_000 - 60, 60, id: "0000000a") + F.run(10_000 - 3000, 600, id: "0000000b")
        let w5 = SaveChoices.window(for: .last(minutes: 5), anchor: now)
        let p5 = try #require(SpanPlanner.plan(leading, from: w5.from, to: w5.to))
        #expect(abs(p5.audioSeconds - 60) < 0.01 && p5.missedSeconds < 0.01, "no gap between pieces")
        #expect(abs(SaveChoices.missedSeconds(p5, choice: .last(minutes: 5), window: w5) - 240) < 0.01)
        // 2 min of sound, then 3 min with none (a recording holds the microphone): Last 5 min holds 2 min.
        let trailing = F.run(10_000 - 900, 720, id: "0000000c")
        let p5b = try #require(SpanPlanner.plan(trailing, from: w5.from, to: w5.to))
        #expect(abs(p5b.audioSeconds - 120) < 0.01)
        #expect(abs(SaveChoices.missedSeconds(p5b, choice: .last(minutes: 5), window: w5) - 180) < 0.01)
        // All counts the time after its last sound, never before its first.
        let wAll = SaveChoices.window(for: .all(minutes: 15), anchor: now)
        let pAll = try #require(SpanPlanner.plan(trailing, from: wAll.from, to: wAll.to))
        #expect(abs(SaveChoices.missedSeconds(pAll, choice: .all(minutes: 15), window: wAll) - 180) < 0.01)
        // A window full of sound misses nothing.
        let full = F.run(10_000 - 600, 600, id: "0000000d")
        let pFull = try #require(SpanPlanner.plan(full, from: w5.from, to: w5.to))
        #expect(SaveChoices.missedSeconds(pFull, choice: .last(minutes: 5), window: w5) < 0.01)
    }
}
