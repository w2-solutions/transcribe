import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on spans cut into parts")
struct SpanPlannerPartsTests {
    typealias F = BufferFixture

    /// Every frame `plan(from, to)` copies, as (segment, frame) pairs, in order.
    func frames(_ plans: [SpanPlan]) -> [String: [ClosedRange<Int>]] {
        var out: [String: [ClosedRange<Int>]] = [:]
        for plan in plans {
            for p in plan.pieces { out[p.name, default: []].append(p.firstFrame ... p.firstFrame + p.frameCount - 1) }
        }
        return out
    }

    func audioFrames(_ plans: [SpanPlan]) -> Int { plans.reduce(0) { $0 + $1.audioFrames } }

    @Test func aShortSpanIsOnePart() {
        let segs = F.run(0, 600, id: "0000000a")
        #expect(SpanPlanner.parts(segs, from: F.at(0), to: F.at(600)) == [DateInterval(start: F.at(0), end: F.at(600))])
        // No audio still gives one part (its save reports nothing to save); an empty span none.
        #expect(SpanPlanner.parts([], from: F.at(0), to: F.at(10)) == [DateInterval(start: F.at(0), end: F.at(10))])
        #expect(SpanPlanner.parts(segs, from: F.at(10), to: F.at(10)).isEmpty)
        #expect(SpanPlanner.parts(segs, from: F.at(10), to: F.at(5)).isEmpty)
    }

    @Test func exactlyTheMostIsOnePart() {
        let segs = F.run(0, 600, id: "0000000a")
        #expect(SpanPlanner.parts(segs, from: F.at(0), to: F.at(600), maxAudio: 600).count == 1)
        #expect(SpanPlanner.parts(segs, from: F.at(0), to: F.at(600), maxAudio: 599).count == 2)
    }

    /// Parts of at most `maxAudio`, consecutive, and together exactly the frames of the whole span.
    @Test(arguments: [100.0, 150, 240.5, 333])
    func partsCoverTheSpanExactlyOnce(_ maxAudio: Double) throws {
        // Three runs with gaps (one under a second, joined directly), cut inside segments.
        let segs = F.run(0, 250, id: "0000000a") + F.run(250.4, 130, id: "0000000b") + F.run(500, 300.25, id: "0000000c")
        let from = F.at(12.3), to = F.at(790)
        let parts = SpanPlanner.parts(segs, from: from, to: to, maxAudio: maxAudio)
        #expect(parts.count > 1)
        #expect(F.same(parts.first?.start, from) && F.same(parts.last?.end, to))
        for (a, b) in zip(parts, parts.dropFirst()) { #expect(a.end == b.start) }
        let plans = parts.compactMap { SpanPlanner.plan(segs, from: $0.start, to: $0.end) }
        #expect(plans.count == parts.count)
        let maxFrames = Int((maxAudio * 16_000).rounded())
        for plan in plans { #expect(plan.audioFrames <= maxFrames) }
        for plan in plans.dropLast() { #expect(plan.audioFrames == maxFrames) }
        let whole = try #require(SpanPlanner.plan(segs, from: from, to: to))
        #expect(audioFrames(plans) == whole.audioFrames)
        // The same frames of the same segments, none twice.
        let byPart = frames(plans), byWhole = frames([whole])
        #expect(Set(byPart.keys) == Set(byWhole.keys))
        for (name, ranges) in byPart {
            let covered = ranges.reduce(0) { $0 + $1.count }
            let expected = byWhole[name]!.reduce(0) { $0 + $1.count }
            #expect(covered == expected, "\(name)")
            let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
            for (a, b) in zip(sorted, sorted.dropFirst()) { #expect(a.upperBound + 1 == b.lowerBound, "\(name)") }
        }
    }

    @Test func aDayIsCutIntoThreeHourParts() {
        let segs = F.run(0, 7 * 3600, id: "0000000a")
        let parts = SpanPlanner.parts(segs, from: F.at(0), to: F.at(7 * 3600))
        #expect(parts.count == 3)
        #expect(parts.map { SpanPlanner.audioSeconds(segs, from: $0.start, to: $0.end) } == [10_800, 10_800, 3600])
        #expect(parts[0].end == F.at(10_800) && parts[1].end == F.at(21_600))
    }

    /// A cut at a piece's very end falls on the next piece's first frame, so no part is empty.
    @Test func aCutAtAGapStartsTheNextPartAtTheNextSound() {
        let segs = F.run(0, 100, id: "0000000a") + F.run(500, 100, id: "0000000b")
        let parts = SpanPlanner.parts(segs, from: F.at(0), to: F.at(600), maxAudio: 100)
        #expect(parts == [DateInterval(start: F.at(0), end: F.at(500)), DateInterval(start: F.at(500), end: F.at(600))])
    }
}
