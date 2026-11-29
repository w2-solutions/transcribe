import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on buffer index")
struct BufferIndexTests {
    typealias F = BufferFixture

    /// A segment's file as written by the writer, then canonicalised by a scan.
    func canonical(_ s: BufferSegment) -> BufferSegment { BufferSegment(name: s.name, fileSize: 44 + 2 * s.frames)! }

    @Test func scanFindsSegmentsAndIgnoresJunk() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = F.seg(0, 1, run: "0000000a"), b = F.seg(60, 0.5, run: "0000000b")
        try F.write(b, in: dir)
        try F.write(a, in: dir)
        try Data("junk".utf8).write(to: dir.appendingPathComponent("junk.txt"))
        try Data(count: 100).write(to: dir.appendingPathComponent("ao2_1800000000000_0000000a_0000.wav"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("ao1_1800000000000_0000000c_0000.wav"),
                                                withIntermediateDirectories: false)   // a folder, never a segment
        let result = BufferIndex.scan(dir)
        #expect(result.segments == [canonical(a), canonical(b)])
        #expect(result.segments.map(\.frames) == [16_000, 8_000])
        #expect(result.unknown.map(\.lastPathComponent) == ["ao2_1800000000000_0000000a_0000.wav", "junk.txt"])

        let missing = BufferIndex.scan(dir.appendingPathComponent("nope"))
        #expect(missing.segments.isEmpty && missing.unknown.isEmpty)
    }

    @Test func repairAllFixesHeadersAndDropsTinyOrBrokenFiles() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        // A crash before the first header flush: samples on disk, header zeroed.
        let crashed = F.seg(0, 2, run: "0000000a")
        let url = try F.write(crashed, in: dir)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Data(count: 44))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([0x01]))           // and a stray half frame
        try handle.close()
        let before = try F.pcm(url).prefix(64_000)

        let tiny = F.seg(100, 0.05, run: "0000000b")          // 800 frames
        try F.write(tiny, in: dir)
        let broken = F.seg(200, 1, run: "0000000c")
        let brokenURL = try F.write(broken, in: dir)
        var bytes = try Data(contentsOf: brokenURL)
        bytes.replaceSubrange(0 ..< 4, with: Data("JUNK".utf8))
        try bytes.write(to: brokenURL)
        let enough = F.seg(300, 0.1, run: "0000000d")         // exactly 1 600 frames: kept
        try F.write(enough, in: dir)

        let deleted = BufferIndex.repairAll(dir)
        #expect(Set(deleted) == [tiny.name, broken.name])
        #expect(BufferIndex.scan(dir).segments.map(\.name) == [crashed.name, enough.name])
        let repaired = try Data(contentsOf: url)
        #expect(repaired.count == 44 + 64_000)
        #expect(repaired.prefix(44) == WAVFileWriter.header(dataBytes: 64_000, sampleRate: 16_000))
        #expect(repaired.dropFirst(44) == before)
    }

    @Test func deleteUnknownByAge() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date()
        func file(_ name: String, age: TimeInterval) throws {
            let url = dir.appendingPathComponent(name)
            try Data(count: 10).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        try file("old.bin", age: 7200)
        try file("young.bin", age: 1800)
        try file("ao9_future_format.wav", age: 3601)
        let segment = F.seg(0, 0.5)
        let segmentURL = try F.write(segment, in: dir)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-86_400)], ofItemAtPath: segmentURL.path)

        let deleted = BufferIndex.deleteUnknown(dir, now: now)
        #expect(Set(deleted) == ["old.bin", "ao9_future_format.wav"])
        let left = BufferIndex.scan(dir)
        #expect(left.unknown.map(\.lastPathComponent) == ["young.bin"])
        #expect(left.segments.map(\.name) == [segment.name])
        #expect(BufferIndex.deleteUnknown(dir, olderThan: 600, now: now) == ["young.bin"])
    }

    @Test func deleteRemovesOnlySegmentNames() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = F.seg(0, 0.5, run: "0000000a"), b = F.seg(10, 0.5, run: "0000000b")
        try F.write(a, in: dir)
        try F.write(b, in: dir)
        try Data(count: 1).write(to: dir.appendingPathComponent("keep.txt"))
        BufferIndex.delete(names: [a.name, "keep.txt", "../keep.txt", F.seg(99, 1, run: "0000000f").name], in: dir)
        #expect(BufferIndex.scan(dir).segments.map(\.name) == [b.name])
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("keep.txt").path))
    }
}
