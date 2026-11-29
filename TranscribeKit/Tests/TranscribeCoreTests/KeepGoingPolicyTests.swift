import Foundation
import Testing
@testable import TranscribeCore

@Suite("Keep going parts")
struct KeepGoingPolicyTests {
    typealias F = BufferFixture

    @Test func aThreeHourCutFallsInsideASegment() throws {
        let segs = F.run(0, 3.5 * 3600, id: "0000000a")
        let parts = KeepGoingPolicy.dueParts(segs, keepFrom: F.at(20), open: nil)
        #expect(parts == [DateInterval(start: F.at(20), end: F.at(10_820))])
        // The cut is inside the segment that starts at 10 800 s, and saving the part copies exactly 3 h.
        let plan = try #require(SpanPlanner.plan(segs, from: parts[0].start, to: parts[0].end))
        #expect(plan.audioSeconds == 10_800)
        #expect(plan.pieces.first?.firstFrame == 320_000)
        #expect(plan.pieces.last?.frameCount == 320_000)
        #expect(plan.missedSeconds == 0)
        // After the controller moves keepFrom to the cut, the rest is not due yet.
        #expect(KeepGoingPolicy.dueParts(segs, keepFrom: parts[0].end, open: nil) == [])
    }

    @Test func aGapOfAnHourOrMoreEndsAPart() {
        let first = F.run(0, 600, id: "0000000a")
        let afterGap = F.run(600 + 3660, 120, id: "0000000b")          // 61 min later
        #expect(KeepGoingPolicy.dueParts(first + afterGap, keepFrom: F.at(0), open: nil)
                == [DateInterval(start: F.at(0), end: F.at(600))])
        let shortGap = F.run(600 + 3540, 120, id: "0000000c")         // 59 min: no part
        #expect(KeepGoingPolicy.dueParts(first + shortGap, keepFrom: F.at(0), open: nil) == [])
        let exactGap = F.run(600 + 3600, 120, id: "0000000d")         // exactly an hour
        #expect(KeepGoingPolicy.dueParts(first + exactGap, keepFrom: F.at(0), open: nil).count == 1)
    }

    @Test func theOpenSegmentIsNeverInAPart() {
        // 179 min closed plus an open minute: 3 h only with the open segment, so nothing is due.
        let segs = F.run(0, 3 * 3600, id: "0000000a")
        let open = segs.last!.name
        #expect(KeepGoingPolicy.dueParts(segs, keepFrom: F.at(0), open: open) == [])
        #expect(KeepGoingPolicy.dueParts(segs, keepFrom: F.at(0), open: nil)
                == [DateInterval(start: F.at(0), end: F.at(10_800))])
        // An open segment an hour after the last closed one shows the gap, but its audio is not included.
        let closed = F.run(0, 600, id: "0000000b")
        let late = F.seg(600 + 3700, 30, run: "0000000c")
        #expect(KeepGoingPolicy.dueParts(closed + [late], keepFrom: F.at(0), open: late.name)
                == [DateInterval(start: F.at(0), end: F.at(600))])
    }

    @Test func theRemainderIsNotAPart() {
        #expect(KeepGoingPolicy.dueParts(F.run(0, 2 * 3600, id: "0000000a"), keepFrom: F.at(0), open: nil) == [])
        #expect(KeepGoingPolicy.dueParts([], keepFrom: F.at(0), open: nil) == [])
    }

    @Test func twoPartsInOneCall() {
        let segs = F.run(0, 6.5 * 3600, id: "0000000a")
        #expect(KeepGoingPolicy.dueParts(segs, keepFrom: F.at(0), open: nil) == [
            DateInterval(start: F.at(0), end: F.at(10_800)),
            DateInterval(start: F.at(10_800), end: F.at(21_600)),
        ])
        // A gap part followed by a 3 h part.
        let short = F.run(0, 300, id: "0000000b")
        let long = F.run(300 + 4000, 3 * 3600 + 60, id: "0000000c")
        #expect(KeepGoingPolicy.dueParts(short + long, keepFrom: F.at(0), open: nil) == [
            DateInterval(start: F.at(0), end: F.at(300)),
            DateInterval(start: F.at(4300), end: F.at(4300 + 10_800)),
        ])
    }

    @Test func segmentsBeforeKeepFromDoNotCount() {
        let old = F.run(0, 3 * 3600, id: "0000000a")
        let newer = F.run(3 * 3600 + 10, 600, id: "0000000b")
        #expect(KeepGoingPolicy.dueParts(old + newer, keepFrom: F.at(3 * 3600), open: nil) == [])
    }
}
