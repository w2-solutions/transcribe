import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on span planner")
struct SpanPlannerTests {
    typealias F = BufferFixture

    @Test(arguments: [5, 15, 60])
    func oneRunSavesTheLastMinutes(_ minutes: Int) throws {
        let segs = F.run(0, 3600, id: "0000000a")
        let anchor = SpanPlanner.anchor(segs, now: F.at(3600))
        #expect(anchor == F.at(3600))
        let window = SaveChoices.window(for: .last(minutes: minutes), anchor: anchor)
        let plan = try #require(SpanPlanner.plan(segs, from: window.from, to: window.to))
        #expect(plan.pieces.count == minutes)
        #expect(plan.audioSeconds == Double(minutes * 60))
        #expect(plan.missedSeconds == 0)
        #expect(plan.wallStart == F.at(3600 - Double(minutes * 60)))
        #expect(plan.wallEnd == F.at(3600))
        #expect(plan.pieces.allSatisfy { !$0.joinBefore && $0.firstFrame == 0 && $0.frameCount == 960_000 })
        #expect(plan.pieces.map(\.name) == segs.suffix(minutes).map(\.name))
    }

    @Test func gapsOfASecondOrMoreAreJoinedWithSilence() throws {
        let a = F.seg(0, 60, run: "0000000a")              // 0 ... 60
        let b = F.seg(60.5, 60, run: "0000000b")           // 0.5 s gap: joined directly
        let c = F.seg(121.5, 60, run: "0000000c")          // 1 s gap: silence
        let d = F.seg(781.5, 60, run: "0000000d")          // 10 min gap: silence
        let plan = try #require(SpanPlanner.plan([d, b, c, a], from: F.at(0), to: F.at(900)))
        #expect(plan.pieces.map(\.name) == [a, b, c, d].map(\.name))
        #expect(plan.pieces.map(\.joinBefore) == [false, false, true, true])
        #expect(plan.joinCount == 2)
        #expect(plan.audioSeconds == 240)
        #expect(abs(plan.missedSeconds - (0.5 + 1 + 600)) < 1e-6)
        #expect(plan.wallStart == F.at(0) && plan.wallEnd == F.at(841.5))
        #expect(plan.byteCount == 44 + 2 * (240 * 16_000 + 2 * 8_000))
    }

    @Test func piecesAreCutAtExactFrames() throws {
        let s = F.seg(0, 60)
        let plan = try #require(SpanPlanner.plan([s], from: F.at(10.25), to: F.at(20.5)))
        #expect(plan.pieces == [SpanPiece(name: s.name, firstFrame: 164_000, frameCount: 164_000, joinBefore: false)])
        #expect(plan.wallStart == F.at(10.25) && plan.wallEnd == F.at(20.5))
        // A time between frames rounds down at both ends.
        let odd = try #require(SpanPlanner.plan([s], from: F.at(10.00003), to: F.at(20.00009)))
        #expect(odd.pieces.first?.firstFrame == 160_000)
        #expect(odd.pieces.first?.frameCount == 160_001)
        // Ranges past either end are clipped to the segment.
        let whole = try #require(SpanPlanner.plan([s], from: F.at(-100), to: F.at(100)))
        #expect(whole.pieces.first?.firstFrame == 0 && whole.pieces.first?.frameCount == 960_000)
    }

    @Test func overlapsFromAClockMovedBackAreTrimmed() throws {
        let a = F.seg(0, 60, run: "0000000a")              // 0 ... 60
        let inside = F.seg(10, 20, run: "0000000c")        // 10 ... 30, wholly inside a: dropped
        let b = F.seg(30, 60, run: "0000000b")             // 30 ... 90: head trimmed to 60
        let plan = try #require(SpanPlanner.plan([a, inside, b], from: F.at(0), to: F.at(100)))
        #expect(plan.pieces == [
            SpanPiece(name: a.name, firstFrame: 0, frameCount: 960_000, joinBefore: false),
            SpanPiece(name: b.name, firstFrame: 480_000, frameCount: 480_000, joinBefore: false),
        ])
        #expect(plan.audioSeconds == 90)
        #expect(plan.missedSeconds == 0)
        #expect(plan.wallEnd == F.at(90))
    }

    @Test func missedSecondsAndTheThreeSecondMinimum() throws {
        #expect(SpanPlanner.plan([F.seg(0, 2.9)], from: F.at(0), to: F.at(10)) == nil)
        #expect(SpanPlanner.plan([F.seg(0, 3)], from: F.at(0), to: F.at(10))?.audioSeconds == 3)
        #expect(SpanPlanner.plan([F.seg(0, 60)], from: F.at(58), to: F.at(60)) == nil)    // 2 s inside the window
        #expect(SpanPlanner.plan([], from: F.at(0), to: F.at(10)) == nil)
        #expect(SpanPlanner.plan([F.seg(0, 60)], from: F.at(10), to: F.at(10)) == nil)

        let plan = try #require(SpanPlanner.plan([F.seg(0, 2, run: "0000000a"), F.seg(12, 2, run: "0000000b")],
                                                 from: F.at(0), to: F.at(20)))
        #expect(plan.audioSeconds == 4)
        #expect(plan.missedSeconds == 10)
    }

    @Test func anchorUsesTheNewestEndWhenTheClockIsBehindIt() {
        let segs = [F.seg(0, 60, run: "0000000a"), F.seg(40, 60, run: "0000000b")]   // newest end 100
        #expect(SpanPlanner.anchor(segs, now: F.at(50)) == F.at(100))
        #expect(SpanPlanner.anchor(segs, now: F.at(200)) == F.at(200))
        #expect(SpanPlanner.anchor([], now: F.at(5)) == F.at(5))
        // A frozen clock: the last 5 minutes still reach the newest audio.
        let run = F.run(0, 600, id: "0000000c")
        let anchor = SpanPlanner.anchor(run, now: F.at(30))
        let window = SaveChoices.window(for: .last(minutes: 5), anchor: anchor)
        #expect(SpanPlanner.plan(run, from: window.from, to: window.to)?.wallEnd == F.at(600))
    }

    @Test func byteCountCountsFramesAndJoins() throws {
        let plan = try #require(SpanPlanner.plan([F.seg(0, 3.5, run: "0000000a"), F.seg(10, 1.25, run: "0000000b")],
                                                 from: F.at(0), to: F.at(20)))
        #expect(plan.joinCount == 1)
        #expect(plan.audioFrames == 56_000 + 20_000)
        #expect(plan.byteCount == 44 + 2 * (76_000 + 8_000))
    }
}
