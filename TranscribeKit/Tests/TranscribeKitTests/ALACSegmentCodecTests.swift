@preconcurrency import AVFoundation
import CryptoKit
import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Real Apple Lossless through AVFoundation: what the Mac's always-on buffer keeps once a segment closes.
@Suite("Always-on: Apple Lossless segments")
struct ALACSegmentCodecTests {
    func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("alac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A WAV of `frames` samples, sample i = `value(i)`, written the way the buffer writes (`WAVFileWriter`).
    @discardableResult
    func writeWAV(_ url: URL, frames: Int, value: (Int) -> Int16) throws -> Data {
        var pcm = Data(capacity: 2 * frames)
        for i in 0 ..< frames {
            let v = UInt16(bitPattern: value(i))
            pcm.append(UInt8(truncatingIfNeeded: v)); pcm.append(UInt8(truncatingIfNeeded: v >> 8))
        }
        let writer = try WAVFileWriter(url: url, sampleRate: AlwaysOnBuffer.sampleRate)
        try writer.appendPCM16(pcm)
        try writer.finish()
        return pcm
    }

    /// Speech-like noise with full-scale extremes, so nothing is exact by luck: a pseudo-random walk, clipped.
    static func samples(_ i: Int) -> Int16 {
        if i % 4_001 == 0 { return .min }
        if i % 4_003 == 0 { return .max }
        var x = UInt64(truncatingIfNeeded: i) &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        x ^= x >> 29
        let noise = Int(Int16(truncatingIfNeeded: x)) / 4
        let tone = Int(8_000 * sin(Double(i) * 2 * .pi * 220 / 16_000))
        return Int16(clamping: tone + noise)
    }

    func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    @Test func aRoundTripIsBitIdenticalWithTheExactFrameCount() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        // A full 60 s segment plus an odd tail, to cross the codec's chunks and packet boundaries.
        let frames = AlwaysOnBuffer.segmentFrames + 12_345
        let wav = dir.appendingPathComponent("in.wav"), m4a = dir.appendingPathComponent("out.m4a")
        let pcm = try writeWAV(wav, frames: frames, value: Self.samples)
        let wavBefore = try Data(contentsOf: wav)

        let codec = ALACSegmentCodec()
        try codec.compress(wav, to: m4a)
        #expect(try Data(contentsOf: wav) == wavBefore, "the WAV is never touched")
        #expect(!FileManager.default.fileExists(atPath: ALACSegmentCodec.temporaryURL(for: m4a).path))
        let size = try #require(try m4a.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(size > 0 && size < wavBefore.count, "smaller than the WAV")

        let file = try ALACSegmentCodec.openForReading(m4a)
        #expect(file.length == Int64(frames))
        let decoded = try codec.readPCM16(m4a, firstFrame: 0, count: frames)
        #expect(decoded.count == pcm.count)
        #expect(sha(decoded) == sha(pcm))

        // Any range reads exactly the WAV's bytes for it, seeking included.
        for (first, count) in [(0, 1), (1, 7), (16_000, 16_000), (479_999, 70_001), (frames - 3, 3), (frames, 0)] {
            #expect(try codec.readPCM16(m4a, firstFrame: first, count: count)
                    == WAVFrameReader.read(url: wav, firstFrame: first, count: count), "\(first) +\(count)")
        }
        #expect(throws: WAVFormatError.tooShort) { try codec.readPCM16(m4a, firstFrame: frames - 2, count: 3) }
    }

    @Test func silenceAndAnUnpatchedHeaderRoundTrip() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wav = dir.appendingPathComponent("in.wav"), m4a = dir.appendingPathComponent("out.m4a")
        let pcm = try writeWAV(wav, frames: 48_000) { $0 < 16_000 ? 0 : Int16(truncatingIfNeeded: $0 &* 31) }
        // A crash before the first header flush: samples on disk, the header zeroed. Frames come from the size.
        let handle = try FileHandle(forWritingTo: wav)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Data(count: AlwaysOnBuffer.headerBytes))
        try handle.close()
        try ALACSegmentCodec().compress(wav, to: m4a)
        #expect(try ALACSegmentCodec().readPCM16(m4a, firstFrame: 0, count: 48_000) == pcm)
    }

    @Test func anEmptyWAVIsRefusedAndLeavesNothing() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wav = dir.appendingPathComponent("in.wav"), m4a = dir.appendingPathComponent("out.m4a")
        try writeWAV(wav, frames: 0) { _ in 0 }
        #expect(throws: SegmentCodecError.empty) { try ALACSegmentCodec().compress(wav, to: m4a) }
        #expect(!FileManager.default.fileExists(atPath: m4a.path))
        #expect(throws: (any Error).self) {
            try ALACSegmentCodec().compress(dir.appendingPathComponent("missing.wav"), to: m4a)
        }
        #expect(!FileManager.default.fileExists(atPath: m4a.path))
    }

    /// The saved recording is the same file, byte for byte, whether the buffer's segments are WAVs or Apple Lossless.
    @Test func aSaveIsByteIdenticalFromWAVAndFromM4A() async throws {
        let wavDir = try tempDir(), alacDir = try tempDir(), out = try tempDir()
        defer { for d in [wavDir, alacDir, out] { try? FileManager.default.removeItem(at: d) } }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // Two runs: 60 s + 30 s, then 4 s later 20 s more (a join of silence).
        let segments = [
            BufferSegment(name: SegmentName.make(start: t0, run: "0000000a", seq: 0), start: t0, run: "0000000a", seq: 0,
                          frames: AlwaysOnBuffer.segmentFrames),
            BufferSegment(name: SegmentName.make(start: t0.addingTimeInterval(60), run: "0000000a", seq: 1),
                          start: t0.addingTimeInterval(60), run: "0000000a", seq: 1, frames: 480_000),
            BufferSegment(name: SegmentName.make(start: t0.addingTimeInterval(94), run: "0000000b", seq: 0),
                          start: t0.addingTimeInterval(94), run: "0000000b", seq: 0, frames: 320_000),
        ]
        for (k, s) in segments.enumerated() {
            for dir in [wavDir, alacDir] {
                try writeWAV(dir.appendingPathComponent(s.name), frames: s.frames) { Self.samples($0 + 1_000_000 * k) }
            }
        }
        let compressor = SegmentCompressor(directory: alacDir, codec: ALACSegmentCodec())
        let (from, to) = (t0.addingTimeInterval(1.25), t0.addingTimeInterval(110))
        let wavPlan = try #require(SpanPlanner.plan(BufferIndex.scan(wavDir).segments, from: from, to: to))
        let wavOut = out.appendingPathComponent("wav.wav")
        let fromWAV = try SpanWriter.write(wavPlan, from: wavDir, to: wavOut)

        let done = await compressor.compressClosed(except: nil, pinned: [])
        #expect(done == segments.map(SegmentName.compressedName(for:)))
        let alacSegments = BufferIndex.scan(alacDir).segments
        #expect(alacSegments.allSatisfy(\.isCompressed) && alacSegments == done.compactMap {
            BufferSegment(name: $0, fileSize: 0)
        })
        let alacPlan = try #require(SpanPlanner.plan(alacSegments, from: from, to: to))
        let alacOut = out.appendingPathComponent("alac.wav")
        let fromALAC = try SpanWriter.write(alacPlan, from: alacDir, to: alacOut, codec: ALACSegmentCodec())
        #expect(sha(try Data(contentsOf: wavOut)) == sha(try Data(contentsOf: alacOut)))
        #expect(fromWAV.duration == fromALAC.duration && fromWAV.peaks == fromALAC.peaks)
    }
}

@Suite("Always-on: compressing closed segments")
struct SegmentCompressorTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aocomp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func segment(_ start: TimeInterval, frames: Int, run: String = "0000000a", seq: Int = 0) -> BufferSegment {
        let s = t0.addingTimeInterval(start)
        return BufferSegment(name: SegmentName.make(start: s, run: run, seq: seq), start: s, run: run, seq: seq,
                             frames: frames)
    }

    func write(_ s: BufferSegment, in dir: URL) throws {
        let writer = try WAVFileWriter(url: dir.appendingPathComponent(s.name), sampleRate: AlwaysOnBuffer.sampleRate)
        try writer.appendPCM16(Data((0 ..< s.frames).flatMap { i -> [UInt8] in
            let v = UInt16(bitPattern: Int16(truncatingIfNeeded: i &* 13))
            return [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)]
        }))
        try writer.finish()
    }

    func names(_ dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    }

    @Test func closedSegmentsAreCompressedAndTheOpenAndPinnedOnesAreLeft() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = segment(0, frames: 16_000, seq: 0), b = segment(1, frames: 16_000, seq: 1)
        let c = segment(2, frames: 16_000, seq: 2), d = segment(3, frames: 8_000, seq: 3)
        let empty = segment(10, frames: 0, run: "0000000b")
        for s in [a, b, c, d, empty] { try write(s, in: dir) }
        let compressor = SegmentCompressor(directory: dir, codec: ALACSegmentCodec())

        let done = await compressor.compressClosed(except: d.name, pinned: [b.name])
        #expect(done == [a, c].map(SegmentName.compressedName(for:)))
        let expected = [SegmentName.compressedName(for: a), b.name, SegmentName.compressedName(for: c), d.name, empty.name]
        #expect(try names(dir) == expected.sorted())
        // Calling again does nothing new; once unpinned and closed, the rest follow (the empty one is left to pruning).
        #expect(await compressor.compressClosed(except: d.name, pinned: [b.name]).isEmpty)
        #expect(await compressor.compressClosed(except: nil, pinned: []) == [b, d].map(SegmentName.compressedName(for:)))
        let segments = BufferIndex.scan(dir).segments
        #expect(segments.map(\.name) == [a, b, c, d].map(SegmentName.compressedName(for:)) + [empty.name])
        #expect(segments.map(\.frames) == [16_000, 16_000, 16_000, 8_000, 0])
    }

    /// A crash between the rename and the WAV's delete leaves both: the WAV goes, and nothing is compressed again.
    @Test func aWAVWhoseCompressedCopyExistsIsJustDeleted() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = segment(0, frames: 16_000)
        try write(a, in: dir)
        let codec = ALACSegmentCodec()
        let target = dir.appendingPathComponent(SegmentName.compressedName(for: a))
        try codec.compress(dir.appendingPathComponent(a.name), to: target)
        let before = try Data(contentsOf: target)
        let done = await SegmentCompressor(directory: dir, codec: codec).compressClosed(except: nil, pinned: [])
        #expect(done == [target.lastPathComponent])
        #expect(try names(dir) == [target.lastPathComponent])
        #expect(try Data(contentsOf: target) == before)
    }

    /// A codec that fails keeps the WAV, and the next call tries it again.
    @Test func aFailureKeepsTheWAV() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = segment(0, frames: 16_000)
        try write(a, in: dir)
        let failing = SegmentCompressor(directory: dir, codec: FailingCodec())
        #expect(await failing.compressClosed(except: nil, pinned: []).isEmpty)
        #expect(try names(dir) == [a.name])
        let real = SegmentCompressor(directory: dir, codec: ALACSegmentCodec())
        #expect(await real.compressClosed(except: nil, pinned: []) == [SegmentName.compressedName(for: a)])
    }
}

private struct FailingCodec: SegmentCodec {
    func compress(_ wav: URL, to m4a: URL) throws { throw SegmentCodecError.failed("test") }
    func readPCM16(_ url: URL, firstFrame: Int, count: Int) throws -> Data { throw SegmentCodecError.failed("test") }
}
