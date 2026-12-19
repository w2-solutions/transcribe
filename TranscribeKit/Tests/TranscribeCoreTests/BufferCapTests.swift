import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on buffer: window, size cap and summary")
struct BufferCapTests {
    typealias F = BufferFixture
    static let gb: Int64 = 1_000_000_000

    /// A segment of `seconds` from `start` whose file is `bytes` big.
    func seg(_ start: TimeInterval, bytes: Int64, run: String = "0000000a", seq: Int = 0) -> BufferSegment {
        var s = F.seg(start, 60, run: run, seq: seq)
        s.bytes = Int(bytes)
        return s
    }

    @Test func windows() {
        #expect(AlwaysOnWindow.hour.seconds == 3600)
        #expect(AlwaysOnWindow.day.seconds == 86_400)
        #expect(AlwaysOnWindow.week.seconds == 604_800)
        #expect(AlwaysOnWindow.allCases == [.hour, .day, .week])
        #expect(AlwaysOnWindow(rawValue: "day") == .day)
        #expect(AlwaysOnBuffer.maxBufferBytes == 10 * Self.gb && AlwaysOnBuffer.minFreeBytes == 5 * Self.gb)
    }

    @Test func retentionUsesTheWindow() {
        let now = F.at(200_000)
        let old = F.seg(200_000 - 7200, 60)                    // ended 1 h 59 min ago
        #expect(BufferRetention.deletions([old], now: now, keepFrom: nil, open: nil, pinned: []) == [old.name])
        #expect(BufferRetention.deletions([old], now: now, keepFrom: nil, open: nil, pinned: [],
                                          window: AlwaysOnWindow.day.seconds).isEmpty)
        let older = F.seg(200_000 - 86_400 - 60, 60, run: "0000000b")    // ended exactly a day ago
        #expect(BufferRetention.deletions([older], now: now, keepFrom: nil, open: nil, pinned: [],
                                          window: AlwaysOnWindow.day.seconds) == [older.name])
        #expect(BufferRetention.deletions([older], now: now, keepFrom: nil, open: nil, pinned: [],
                                          window: AlwaysOnWindow.week.seconds).isEmpty)
    }

    @Test func underBothLimitsNothingGoes() {
        let segs = (0 ..< 5).map { seg(Double($0) * 60, bytes: Self.gb, seq: $0) }
        #expect(BufferRetention.capDeletions(segs, keepFrom: nil, open: nil, pinned: [], freeBytes: 50 * Self.gb).isEmpty)
        #expect(BufferRetention.capDeletions(segs, keepFrom: nil, open: nil, pinned: [], freeBytes: nil).isEmpty)
        // Exactly 10 GB is not over.
        let ten = (0 ..< 10).map { seg(Double($0) * 60, bytes: Self.gb, seq: $0) }
        #expect(BufferRetention.capDeletions(ten, keepFrom: nil, open: nil, pinned: [], freeBytes: nil).isEmpty)
    }

    @Test func overTenGigabytesTheOldestGoFirst() {
        let segs = (0 ..< 12).map { seg(Double($0) * 60, bytes: Self.gb, seq: $0) }
        let doomed = BufferRetention.capDeletions(segs.reversed(), keepFrom: nil, open: nil, pinned: [], freeBytes: nil)
        #expect(doomed == [segs[0].name, segs[1].name])
    }

    @Test func lowFreeSpaceDeletesUntilFiveGigabytesAreFree() {
        let segs = (0 ..< 6).map { seg(Double($0) * 60, bytes: Self.gb, seq: $0) }
        // 2.5 GB free: three segments (3 GB) bring it to 5.5 GB.
        let doomed = BufferRetention.capDeletions(segs, keepFrom: nil, open: nil, pinned: [],
                                                  freeBytes: 2 * Self.gb + Self.gb / 2)
        #expect(doomed == segs.prefix(3).map(\.name))
        // Exactly 5 GB free is enough.
        #expect(BufferRetention.capDeletions(segs, keepFrom: nil, open: nil, pinned: [], freeBytes: 5 * Self.gb).isEmpty)
    }

    @Test func openPinnedAndKeepGoingsSegmentsAreExempt() {
        let segs = (0 ..< 12).map { seg(Double($0) * 60, bytes: Self.gb, seq: $0) }
        // The first two would go; the first is pinned and the second open, so the next two go instead.
        let doomed = BufferRetention.capDeletions(segs, keepFrom: nil, open: segs[1].name, pinned: [segs[0].name],
                                                  freeBytes: nil)
        #expect(doomed == [segs[2].name, segs[3].name])
        // Keep going holds everything that ends after its start: only what ends before it can go.
        let held = BufferRetention.capDeletions(segs, keepFrom: F.at(90), open: nil, pinned: [], freeBytes: nil)
        #expect(held == [segs[0].name])
        // Everything exempt: nothing goes, even far over the cap.
        #expect(BufferRetention.capDeletions(segs, keepFrom: F.at(0), open: nil, pinned: [], freeBytes: 0).isEmpty)
    }

    @Test func theSummaryCountsAudioBytesAndTheOldestSound() {
        var a = F.seg(100, 60, run: "0000000a"), b = F.seg(5000, 30, run: "0000000b"), empty = F.seg(50, 0, run: "0000000c")
        a.bytes = 1_000_000; b.bytes = 500_000; empty.bytes = 44
        let summary = BufferIndex.summary([b, empty, a])
        #expect(summary == BufferSummary(audioSeconds: 90, bytes: 1_500_044, oldest: F.at(100)))
        #expect(BufferIndex.summary([]) == BufferSummary(audioSeconds: 0, bytes: 0, oldest: nil))
    }

    @Test func aScanReadsBytesAndRepairLeavesCompressedSegmentsAlone() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wav = F.seg(0, 1, run: "0000000a")
        try F.write(wav, in: dir)
        let compressedName = SegmentName.compressedName(for: F.seg(60, 1, run: "0000000b"))
        let junk = Data(repeating: 7, count: 30)                    // under a WAV header: repair would delete it
        try junk.write(to: dir.appendingPathComponent(compressedName))
        let scanned = BufferIndex.scan(dir).segments
        #expect(scanned.map(\.bytes) == [44 + 32_000, 30])
        #expect(scanned.map(\.frames) == [16_000, 16_000])
        #expect(BufferIndex.repairAll(dir).isEmpty)
        #expect(try Data(contentsOf: dir.appendingPathComponent(compressedName)) == junk)
        BufferIndex.delete(names: [compressedName], in: dir)
        #expect(BufferIndex.scan(dir).segments.map(\.name) == [wav.name])
    }
}
