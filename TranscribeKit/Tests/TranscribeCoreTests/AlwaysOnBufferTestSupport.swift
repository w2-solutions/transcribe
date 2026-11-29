import Foundation
@testable import TranscribeCore

/// Fixed dates and segment builders for the always-on buffer tests.
enum BufferFixture {
    /// A whole-second reference time (2027-01-15), so every offset below is exact.
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    /// The same instant within a microsecond (dates built by different arithmetic can differ in the last bit).
    static func same(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a.timeIntervalSince(b)) < 1e-6
    }

    /// A segment starting `start` seconds after t0 holding `seconds` of audio (whole frames).
    static func seg(_ start: TimeInterval, _ seconds: Double, run: String = "0000000a", seq: Int = 0) -> BufferSegment {
        let s = at(start)
        return BufferSegment(name: SegmentName.make(start: s, run: run, seq: seq), start: s, run: run, seq: seq,
                             frames: Int((seconds * 16_000).rounded()))
    }

    /// A contiguous run of segments covering `seconds` from `start`, split at 60 s like the writer.
    static func run(_ start: TimeInterval, _ seconds: Double, id: String) -> [BufferSegment] {
        var out: [BufferSegment] = []
        var left = Int((seconds * 16_000).rounded())
        var seq = 0
        var t = start
        while left > 0 {
            let n = Swift.min(left, AlwaysOnBuffer.segmentFrames)
            out.append(seg(t, Double(n) / 16_000, run: id, seq: seq))
            t += Double(n) / 16_000
            left -= n
            seq += 1
        }
        return out
    }

    static func tempDir(_ label: String = "aobuf") throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(label)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Writes `segment` into `dir` as a finished WAV whose sample i is `value(i)` as Int16.
    @discardableResult
    static func write(_ segment: BufferSegment, in dir: URL, value: (Int) -> Int16 = { Int16(truncatingIfNeeded: $0 &* 37) }) throws -> URL {
        let url = dir.appendingPathComponent(segment.name)
        let writer = try WAVFileWriter(url: url)
        var bytes = Data(capacity: segment.frames * 2)
        for i in 0 ..< segment.frames {
            let v = UInt16(bitPattern: value(i))
            bytes.append(UInt8(truncatingIfNeeded: v)); bytes.append(UInt8(truncatingIfNeeded: v >> 8))
        }
        try writer.appendPCM16(bytes)
        try writer.finish()
        return url
    }

    /// The raw PCM bytes after the 44-byte header.
    static func pcm(_ url: URL) throws -> Data { Data(try Data(contentsOf: url).dropFirst(44)) }

    static func le32(_ d: Data, _ i: Int) -> UInt32 {
        let b = [UInt8](d)
        return UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
}
