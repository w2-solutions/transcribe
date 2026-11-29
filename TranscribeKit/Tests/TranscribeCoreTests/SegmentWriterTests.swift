import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on segment writer")
struct SegmentWriterTests {
    typealias F = BufferFixture

    /// Feeds `seconds` of 0.1 s chunks, wall and host time advancing together; returns the closed segments.
    @discardableResult
    func feed(_ writer: SegmentWriter, seconds: Double, wallStart: Double, hostStart: Double = 1000,
              value: Float = 0.25) throws -> [BufferSegment] {
        var closed: [BufferSegment] = []
        let chunk = [Float](repeating: value, count: 1_600)
        for i in 0 ..< Int((seconds * 10).rounded()) {
            let t = Double(i + 1) * 0.1
            closed += try writer.ingest(chunk, hostSeconds: hostStart + t - 0.1, wallNow: F.at(wallStart + t))
        }
        return closed
    }

    final class Runs: @unchecked Sendable {
        var ids: [String]
        init(_ ids: [String]) { self.ids = ids }
        func next() -> String { ids.isEmpty ? SegmentName.randomRun() : ids.removeFirst() }
    }

    @Test func oneHundredFiftySecondsMakesTwoClosedSegmentsAndOneOpen() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir)
        let closed = try feed(writer, seconds: 150, wallStart: 0)
        #expect(closed.count == 2)
        let open = try #require(writer.openSegment)
        #expect(closed.map(\.frames) == [960_000, 960_000])
        #expect(open.frames == 480_000)
        #expect(closed.map(\.frames).reduce(0, +) + open.frames == 150 * 16_000)
        #expect(writer.openName == open.name)

        // Contiguous within the run: one run id, seq 0, 1, 2, each starting where the last ended.
        #expect(Set((closed + [open]).map(\.run)).count == 1)
        #expect((closed + [open]).map(\.seq) == [0, 1, 2])
        #expect(closed[0].start == F.at(0))
        #expect(F.same(closed[1].start, closed[0].end))
        #expect(F.same(open.start, closed[1].end))

        // The files on disk agree with what was returned.
        let scanned = BufferIndex.scan(dir).segments
        #expect(scanned.map(\.name) == (closed + [open]).map(\.name))
        #expect(scanned.map(\.frames) == [960_000, 960_000, 480_000])
        #expect(scanned.map(\.start) == (closed + [open]).map(\.start))
    }

    @Test func aChunkIsSplitExactlyAtTheSegmentBoundary() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir)
        let big = (0 ..< 1_000_000).map { Float($0 % 100) / 1000 }
        let closed = try writer.ingest(big, hostSeconds: nil, wallNow: F.at(62.5))
        #expect(closed.map(\.frames) == [960_000])
        #expect(writer.openSegment?.frames == 40_000)
        #expect(closed[0].start == F.at(0))
        #expect(F.same(writer.openSegment?.start, F.at(60)))
        // The open file's first sample is input sample 960 000.
        _ = try writer.close()
        let tail = try WAVFrameReader.read(url: dir.appendingPathComponent(try #require(BufferIndex.scan(dir).segments.last).name),
                                           firstFrame: 0, count: 1)
        let v = Int16(bitPattern: UInt16(tail[0]) | UInt16(tail[1]) << 8)
        #expect(v == Int16((Float(960_000 % 100) / 1000 * 32767).rounded()))
    }

    @Test func aHostJumpStartsANewRun() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir, makeRun: Runs(["0000000a", "0000000b", "0000000c"]).next)
        try feed(writer, seconds: 10, wallStart: 0, hostStart: 1000)
        // A jump of 0.24 s keeps the run.
        let chunk = [Float](repeating: 0.1, count: 1_600)
        #expect(try writer.ingest(chunk, hostSeconds: 1010 + 0.24, wallNow: F.at(10.1)).isEmpty)
        #expect(writer.openSegment?.run == "0000000a")
        // 0.26 s past where the next chunk should begin breaks it.
        let closed = try writer.ingest(chunk, hostSeconds: 1010.34 + 0.26, wallNow: F.at(10.2))
        #expect(closed.count == 1)
        #expect(closed[0].run == "0000000a" && closed[0].frames == 161_600)
        let open = try #require(writer.openSegment)
        #expect(open.run == "0000000b")
        #expect(open.seq == 0)
        #expect(F.same(open.start, F.at(10.1)))           // wall time of its first sample
        #expect(open.frames == 1_600)
    }

    @Test func aWallClockRunningAheadStartsANewRun() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir, makeRun: Runs(["0000000a", "0000000b"]).next)
        try feed(writer, seconds: 5, wallStart: 0, hostStart: 1000)
        // Host time continues, but the wall clock says 30 s went by (a suspension with no notice).
        let closed = try writer.ingest([Float](repeating: 0.1, count: 1_600), hostSeconds: 1005, wallNow: F.at(35))
        #expect(closed.map(\.run) == ["0000000a"])
        #expect(writer.openSegment?.run == "0000000b")
        #expect(F.same(writer.openSegment?.start, F.at(34.9)))
    }

    @Test func aWallClockSetBackStartsANewRunAtTheCorrectedTime() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir, makeRun: Runs(["0000000a", "0000000b"]).next)
        try feed(writer, seconds: 90, wallStart: 3_600, hostStart: 1000)
        // Host time continues, but the wall clock was set back 30 min.
        let chunk = [Float](repeating: 0.1, count: 1_600)
        let closed = try writer.ingest(chunk, hostSeconds: 1090, wallNow: F.at(3_600 + 90 - 1_800 + 0.1))
        #expect(closed.map(\.run) == ["0000000a"] && closed.map(\.frames) == [480_000])
        let open = try #require(writer.openSegment)
        #expect(open.run == "0000000b" && open.seq == 0)
        #expect(F.same(open.start, F.at(3_600 + 90 - 1_800)))
    }

    @Test func aWallClockSlightlyBehindKeepsTheRun() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir, makeRun: Runs(["0000000a", "0000000b"]).next)
        try feed(writer, seconds: 5, wallStart: 0, hostStart: 1000)
        // A wall clock 60 s behind (drift, or a test clock moved after the audio) keeps the run.
        #expect(try writer.ingest([Float](repeating: 0.1, count: 1_600), hostSeconds: 1005, wallNow: F.at(5.1 - 60)).isEmpty)
        #expect(writer.openSegment?.run == "0000000a")
    }

    struct FinishFailed: Error {}

    /// A file that fails to finish when the run breaks (an interruption, an input loss, a stall) is still reported, so
    /// its owner prunes it; a rotation that fails to finish throws, so the capture ends and its owner rescans.
    @Test func aSegmentWhoseFileFailsToFinishIsStillReported() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir, makeRun: Runs(["0000000a", "0000000b"]).next)
        try feed(writer, seconds: 10, wallStart: 0)
        writer.finishFile = { _ in throw FinishFailed() }
        let closed = try #require(try writer.breakRun())
        #expect(closed.run == "0000000a" && closed.frames == 160_000)
        #expect(writer.openSegment == nil)
        #expect(BufferIndex.scan(dir).segments.map(\.name) == [closed.name], "its frames are on disk")

        try feed(writer, seconds: 59.9, wallStart: 20, hostStart: 2000)
        #expect(throws: FinishFailed.self) { try self.feed(writer, seconds: 0.2, wallStart: 79.9, hostStart: 2059.9) }
    }

    @Test func breakRunMidSegment() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir, makeRun: Runs(["0000000a", "0000000b"]).next)
        try feed(writer, seconds: 10, wallStart: 0)
        let closed = try #require(try writer.breakRun())
        #expect(closed.frames == 160_000 && closed.run == "0000000a")
        #expect(writer.openName == nil)
        #expect(try writer.breakRun() == nil)
        try feed(writer, seconds: 1, wallStart: 10, hostStart: 1010)   // continuous in time, but a new run
        #expect(writer.openSegment?.run == "0000000b")
        #expect(writer.openSegment?.seq == 0)
        // The closed file is finished: its header matches its length.
        let data = try Data(contentsOf: dir.appendingPathComponent(closed.name))
        #expect(data.count == 44 + 320_000)
        #expect(F.le32(data, 40) == 320_000)
    }

    @Test func theHeaderIsFlushedEveryFiveSeconds() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir)
        try feed(writer, seconds: 4.9, wallStart: 0)
        let url = dir.appendingPathComponent(try #require(writer.openName))
        #expect(F.le32(try Data(contentsOf: url), 40) == 0)
        #expect(writer.flushCount == 0)
        try feed(writer, seconds: 0.1, wallStart: 4.9, hostStart: 1004.9)
        let mid = try Data(contentsOf: url)
        #expect(mid.count == 44 + 160_000)
        #expect(F.le32(mid, 4) == 36 + 160_000)
        #expect(F.le32(mid, 40) == 160_000)
        #expect(writer.flushCount == 1)
    }

    @Test func namesAreUniqueWhenTheWallClockIsFrozen() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        // The second run's first id is taken already, so the writer asks for another.
        let writer = SegmentWriter(directory: dir, makeRun: Runs(["0000000a", "0000000a", "0000000b", "0000000c"]).next)
        let chunk = [Float](repeating: 0.2, count: 3_200)
        var names: [String] = []
        for _ in 0 ..< 3 {
            _ = try writer.ingest(chunk, hostSeconds: nil, wallNow: F.at(100))
            names.append(try #require(try writer.breakRun()).name)
        }
        #expect(Set(names).count == 3)
        #expect(names.map { SegmentName.parse($0)?.run } == ["0000000a", "0000000b", "0000000c"])
        let scanned = BufferIndex.scan(dir).segments
        #expect(scanned.count == 3)
        #expect(scanned.allSatisfy { $0.frames == 3_200 })

        // With random run ids too.
        let random = SegmentWriter(directory: dir)
        var more: Set<String> = []
        for _ in 0 ..< 3 {
            _ = try random.ingest(chunk, hostSeconds: nil, wallNow: F.at(100))
            more.insert(try #require(try random.breakRun()).name)
        }
        #expect(more.count == 3 && more.isDisjoint(with: names))
        #expect(BufferIndex.scan(dir).segments.count == 6)
    }

    @Test func recorderStopsBelowTheHardFloor() async throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let recorder = BufferRecorder(directory: dir, freeBytes: { _ in 149_000_000 })
        let chunk = [Float](repeating: 0.1, count: 16_000)
        for i in 1 ... 4 { _ = try await recorder.ingest(chunk, hostSeconds: nil, wallNow: F.at(Double(i))) }
        #expect(await recorder.openName != nil)
        await #expect(throws: BufferRecorderError.lowStorage) {
            _ = try await recorder.ingest(chunk, hostSeconds: nil, wallNow: F.at(5))
        }
        #expect(await recorder.openName == nil)
        #expect(BufferIndex.scan(dir).segments.map(\.frames) == [80_000])
        #expect(F.le32(try Data(contentsOf: dir.appendingPathComponent(BufferIndex.scan(dir).segments[0].name)), 40)
                == 160_000)
    }

    @Test func recorderClosesAndRethrowsOnAWriteError() async throws {
        let dir = try F.tempDir()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let recorder = BufferRecorder(directory: dir, freeBytes: { _ in 10_000_000_000 },
                                      makeRun: Runs(["0000000a", "0000000b"]).next)
        let second = [Float](repeating: 0.1, count: 16_000)
        for i in 1 ... 59 { _ = try await recorder.ingest(second, hostSeconds: nil, wallNow: F.at(Double(i))) }
        // The folder turns read-only, so the rotation at 60 s cannot create the next segment.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        await #expect(throws: (any Error).self) {
            _ = try await recorder.ingest(second + second, hostSeconds: nil, wallNow: F.at(61))
        }
        #expect(await recorder.openName == nil)
        let kept = BufferIndex.scan(dir).segments
        #expect(kept.map(\.frames) == [960_000])                  // the full segment was finished before the error
        #expect(F.le32(try Data(contentsOf: dir.appendingPathComponent(kept[0].name)), 40) == 1_920_000)

        // Once the folder is writable again, capture carries on in a new run.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        _ = try await recorder.ingest(second, hostSeconds: nil, wallNow: F.at(62))
        let open = try #require(await recorder.openSegment)
        #expect(open.run == "0000000b" && open.seq == 0)
    }

    @Test func recorderRollsAndCloses() async throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let recorder = BufferRecorder(directory: dir, freeBytes: { _ in 10_000_000_000 })
        let chunk = [Float](repeating: 0.1, count: 16_000)
        for i in 1 ... 6 { _ = try await recorder.ingest(chunk, hostSeconds: nil, wallNow: F.at(Double(i))) }
        let rolled = try #require(try await recorder.roll())
        #expect(rolled.frames == 96_000)
        #expect(await recorder.openName == nil)
        _ = try await recorder.ingest(chunk, hostSeconds: nil, wallNow: F.at(7))
        let open = try #require(await recorder.openSegment)
        #expect(open.run != rolled.run)
        #expect(try await recorder.close()?.name == open.name)
        #expect(try await recorder.close() == nil)
    }
}
