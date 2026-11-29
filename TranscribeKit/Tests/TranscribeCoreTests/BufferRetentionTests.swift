import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on buffer retention")
struct BufferRetentionTests {
    typealias F = BufferFixture
    let now = BufferFixture.at(7200)

    func deletes(_ s: BufferSegment, keepFrom: Date? = nil, open: String? = nil, pinned: Set<String> = []) -> Bool {
        BufferRetention.deletions([s], now: now, keepFrom: keepFrom, open: open, pinned: pinned) == [s.name]
    }

    @Test func aSegmentEndingExactlyAnHourAgoIsDeletedAndOneMillisecondLaterIsKept() {
        let exact = F.seg(7200 - 3600 - 60, 60)          // ends at now − 3600
        #expect(exact.end == now.addingTimeInterval(-3600))
        #expect(deletes(exact))
        let later = F.seg(7200 - 3600 - 60, 60.001, run: "0000000b")   // 16 more frames: ends 1 ms later
        #expect(!deletes(later))
    }

    @Test func openAndPinnedSegmentsAreNeverDeleted() {
        let old = F.seg(0, 60), empty = F.seg(7000, 0, run: "0000000b"), future = F.seg(7200 + 900, 10, run: "0000000c")
        for s in [old, empty, future] {
            #expect(deletes(s))
            #expect(!deletes(s, open: s.name))
            #expect(!deletes(s, pinned: [s.name]))
        }
    }

    @Test func keepGoingHoldsASegmentThatEndsAfterKeepFrom() {
        let old = F.seg(100, 60)                          // 100 ... 160, long past the hour
        #expect(deletes(old))
        #expect(!deletes(old, keepFrom: F.at(130)))       // keepFrom inside it
        #expect(!deletes(old, keepFrom: F.at(50)))
        #expect(deletes(old, keepFrom: F.at(160)))        // ends exactly at keepFrom: not held
    }

    @Test func futureSegmentsBeyondFiveMinutesAreDeleted() {
        #expect(deletes(F.seg(7200 + 301, 10)))
        #expect(!deletes(F.seg(7200 + 299, 10)))
        #expect(!deletes(F.seg(7200 + 300, 10)))          // exactly at the tolerance: kept
    }

    /// Rule 3 comes before rule 4 (the work package's order): audio Keep going holds is never deleted for its date,
    /// so moving the clock back while Keep going is on loses nothing it kept.
    @Test func keepGoingHoldsEvenAFutureDatedSegment() {
        let future = F.seg(7200 + 900, 10)
        #expect(deletes(future))
        #expect(!deletes(future, keepFrom: F.at(7200)))
        #expect(deletes(future, keepFrom: F.at(7200 + 910)))     // ends exactly at keepFrom: not held
    }

    @Test func zeroFrameSegmentsAreDeleted() {
        #expect(deletes(F.seg(7100, 0)))
        #expect(deletes(F.seg(7100, 0), keepFrom: F.at(0)))
        #expect(!deletes(F.seg(7100, 30)))
    }

    @Test func theResultDoesNotDependOnInputOrder() {
        var rng = SplitMix64(seed: 0xA1B2)
        for _ in 0 ..< 200 {
            let count = Int.random(in: 0 ... 40, using: &rng)
            var segs: [BufferSegment] = []
            for i in 0 ..< count {
                let start = Double(Int.random(in: -600 ... 8000, using: &rng))
                let seconds = [0, 0.5, 10, 60][Int.random(in: 0 ... 3, using: &rng)]
                segs.append(F.seg(start, seconds, run: String(format: "%08x", i), seq: 0))
            }
            let open = segs.randomElement(using: &rng)?.name
            let pinned = Set(segs.filter { _ in Int.random(in: 0 ... 9, using: &rng) == 0 }.map(\.name))
            let keepFrom: Date? = Bool.random(using: &rng) ? F.at(Double(Int.random(in: 0 ... 8000, using: &rng))) : nil
            let reference = BufferRetention.deletions(segs, now: now, keepFrom: keepFrom, open: open, pinned: pinned)
            for _ in 0 ..< 3 {
                let shuffled = segs.shuffled(using: &rng)
                #expect(BufferRetention.deletions(shuffled, now: now, keepFrom: keepFrom, open: open, pinned: pinned)
                        == reference)
            }
            #expect(!reference.contains { $0 == open || pinned.contains($0) })
        }
    }
}
