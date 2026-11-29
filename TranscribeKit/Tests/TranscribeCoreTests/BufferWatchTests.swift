import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on watches")
struct BufferWatchTests {
    typealias F = BufferFixture

    func isBreak(host: Double? = 100.1, expectedHost: Double? = 100.1, wallAhead: Double = 0) -> Bool {
        // The run ends at t0 + 10; a 0.1 s chunk arriving on time arrives at t0 + 10.1.
        RunBreak.isBreak(expectedHost: expectedHost, chunkHost: host, expectedEnd: F.at(10),
                         wallNow: F.at(10.1 + wallAhead), chunkSeconds: 0.1)
    }

    @Test func hostJumps() {
        #expect(!isBreak())
        #expect(!isBreak(host: 100.1 + 0.24))
        #expect(isBreak(host: 100.1 + 0.26))
        #expect(!isBreak(host: 100.1 - 0.24))
        #expect(isBreak(host: 100.1 - 0.26))
    }

    @Test func wallAhead() {
        #expect(!isBreak(wallAhead: 1.9))
        #expect(isBreak(wallAhead: 2.1))
    }

    @Test func wallBehindBreaksOnlyPastItsTolerance() {
        for behind in [0.5, 3.0, 60.0, 149.9] { #expect(!isBreak(wallAhead: -behind)) }
        for behind in [150.1, 1_800.0, 86_400.0] { #expect(isBreak(wallAhead: -behind)) }
        #expect(RunBreak.wallBehindTolerance < AlwaysOnBuffer.futureTolerance)
    }

    @Test func aMissingHostTimeChecksOnlyTheWallClock() {
        #expect(!isBreak(host: nil))
        #expect(!isBreak(expectedHost: nil))
        #expect(!isBreak(host: nil, expectedHost: nil))
        #expect(isBreak(host: nil, wallAhead: 2.1))
    }

    @Test func stallWatch() {
        var watch = StallWatch()
        #expect(!watch.stalled(now: F.at(100), running: true))        // nothing seen yet
        watch.chunk(at: F.at(0))
        #expect(!watch.stalled(now: F.at(2.9), running: true))
        #expect(watch.stalled(now: F.at(3.1), running: true))
        #expect(!watch.stalled(now: F.at(3.1), running: false))
        watch.chunk(at: F.at(3.0))
        #expect(!watch.stalled(now: F.at(3.1), running: true))
        watch.reset()
        #expect(!watch.stalled(now: F.at(100), running: true))
    }

    @Test func silenceWatch() {
        var watch = SilenceWatch()
        let zeros = [Float](repeating: 0, count: 1_600)              // 0.1 s
        var fired: [Int] = []
        for i in 1 ... 120 where watch.ingest(zeros, at: F.at(Double(i) * 0.1)) { fired.append(i) }
        #expect(fired == [100], "fires once, at exactly 10 s")
        #expect(watch.zeroFrames == 120 * 1_600)
        #expect(abs(watch.silentSince!.timeIntervalSince(F.at(0))) < 1e-6)

        var fresh = SilenceWatch()
        for i in 1 ... 99 { do { let r = fresh.ingest(zeros, at: F.at(Double(i) * 0.1)); #expect(!r) } }   // 9.9 s
        #expect(fresh.zeroFrames == 158_400)
        // A non-zero sample resets it: zeros after it count from there.
        var chunk = zeros
        chunk[800] = 0.001
        do { let r = fresh.ingest(chunk, at: F.at(10)); #expect(!r) }
        #expect(fresh.zeroFrames == 799)
        #expect(fresh.silentSince != nil)
        for i in 1 ... 99 { do { let r = fresh.ingest(zeros, at: F.at(10 + Double(i) * 0.1)); #expect(!r) } }
        do { let r = fresh.ingest(zeros, at: F.at(20)); #expect(r) }                     // 799 + 100 × 1600 frames ≥ 10 s
        // After a reset by sound it can fire again.
        do { let r = fresh.ingest([0.5], at: F.at(20.1)); #expect(!r) }
        #expect(fresh.zeroFrames == 0 && fresh.silentSince == nil)
        var count = 0
        for i in 1 ... 100 where fresh.ingest(zeros, at: F.at(20.1 + Double(i) * 0.1)) { count += 1 }
        #expect(count == 1)
    }

    @Test func silenceWatchIgnoresNearZeroSound() {
        var watch = SilenceWatch()
        let quiet = [Float](repeating: 1e-7, count: 16_000)
        for i in 1 ... 20 { do { let r = watch.ingest(quiet, at: F.at(Double(i))); #expect(!r) } }
        #expect(watch.zeroFrames == 0)
    }
}
