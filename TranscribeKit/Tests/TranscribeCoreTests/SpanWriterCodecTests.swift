import Foundation
import Testing
@testable import TranscribeCore

/// A stand-in for Apple Lossless: the "compressed" file is the WAV's raw PCM with no header, and a read counts.
final class RawPCMCodec: SegmentCodec, @unchecked Sendable {
    private let lock = NSLock()
    private var _reads = 0
    var reads: Int { lock.withLock { _reads } }

    func compress(_ wav: URL, to m4a: URL) throws {
        let pcm = try Data(contentsOf: wav).dropFirst(AlwaysOnBuffer.headerBytes)
        guard !pcm.isEmpty else { throw SegmentCodecError.empty }
        try Data(pcm).write(to: m4a)
    }

    func readPCM16(_ url: URL, firstFrame: Int, count: Int) throws -> Data {
        lock.withLock { _reads += 1 }
        let data = try Data(contentsOf: url)
        guard 2 * (firstFrame + count) <= data.count else { throw WAVFormatError.tooShort }
        return data.subdata(in: (2 * firstFrame) ..< (2 * (firstFrame + count)))
    }
}

@Suite("Always-on span writer over compressed segments")
struct SpanWriterCodecTests {
    typealias F = BufferFixture

    /// Three segments, as WAVs in one folder; the plan is the same for any folder holding them.
    func writeBuffer(in dir: URL) throws -> [BufferSegment] {
        let a = F.seg(0, 70.5, run: "0000000a")                    // over a 1 MB read chunk
        let b = F.seg(71, 5, run: "0000000b")
        let c = F.seg(80, 8, run: "0000000c")
        try F.write(a, in: dir) { Int16(truncatingIfNeeded: $0 &* 7) }
        try F.write(b, in: dir) { Int16(truncatingIfNeeded: 1_000 - $0) }
        try F.write(c, in: dir) { Int16(truncatingIfNeeded: ($0 % 300) * 90 - 13_000) }
        return [a, b, c]
    }

    /// Compresses every WAV in `dir` the way `SegmentCompressor` does: the compressed name, then the WAV deleted.
    func compressAll(in dir: URL, codec: any SegmentCodec, except keep: Set<String> = []) throws {
        for s in BufferIndex.scan(dir).segments where !s.isCompressed && !keep.contains(s.name) {
            let wav = dir.appendingPathComponent(s.name)
            try codec.compress(wav, to: dir.appendingPathComponent(SegmentName.compressedName(for: s)))
            try FileManager.default.removeItem(at: wav)
        }
    }

    @Test func theOutputIsTheSameBytesWhetherSegmentsAreWAVOrCompressed() throws {
        let wavDir = try F.tempDir(), mixedDir = try F.tempDir(), out = try F.tempDir()
        defer { for d in [wavDir, mixedDir, out] { try? FileManager.default.removeItem(at: d) } }
        let segs = try writeBuffer(in: wavDir)
        _ = try writeBuffer(in: mixedDir)
        let codec = RawPCMCodec()
        try compressAll(in: mixedDir, codec: codec, except: [segs[1].name])   // one stays a WAV

        let wavPlan = try #require(SpanPlanner.plan(BufferIndex.scan(wavDir).segments, from: F.at(2), to: F.at(86)))
        let mixedSegments = BufferIndex.scan(mixedDir).segments
        #expect(mixedSegments.map(\.isCompressed) == [true, false, true])
        let mixedPlan = try #require(SpanPlanner.plan(mixedSegments, from: F.at(2), to: F.at(86)))
        #expect(mixedPlan.audioFrames == wavPlan.audioFrames && mixedPlan.byteCount == wavPlan.byteCount)
        #expect(mixedPlan.pieces.map(\.joinBefore) == wavPlan.pieces.map(\.joinBefore))

        let fromWAV = out.appendingPathComponent("wav.wav"), fromMixed = out.appendingPathComponent("mixed.wav")
        let a = try SpanWriter.write(wavPlan, from: wavDir, to: fromWAV)
        let b = try SpanWriter.write(mixedPlan, from: mixedDir, to: fromMixed, codec: codec)
        #expect(try Data(contentsOf: fromWAV) == (try Data(contentsOf: fromMixed)))
        #expect(a.duration == b.duration && a.peaks == b.peaks)
        #expect(codec.reads >= 3)                                    // a's two chunks and c's
    }

    /// A save that planned a WAV which was compressed before it was read still reads the same audio.
    @Test func aWAVCompressedAfterThePlanIsReadFromItsCompressedCopy() throws {
        let dir = try F.tempDir(), out = try F.tempDir()
        defer { for d in [dir, out] { try? FileManager.default.removeItem(at: d) } }
        _ = try writeBuffer(in: dir)
        let plan = try #require(SpanPlanner.plan(BufferIndex.scan(dir).segments, from: F.at(0), to: F.at(90)))
        let before = out.appendingPathComponent("before.wav")
        _ = try SpanWriter.write(plan, from: dir, to: before)

        let codec = RawPCMCodec()
        try compressAll(in: dir, codec: codec)
        let after = out.appendingPathComponent("after.wav")
        _ = try SpanWriter.write(plan, from: dir, to: after, codec: codec)
        #expect(try Data(contentsOf: before) == (try Data(contentsOf: after)))
    }

    @Test func aCompressedPieceWithoutACodecFailsAndLeavesNoFile() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try writeBuffer(in: dir)
        try compressAll(in: dir, codec: RawPCMCodec())
        let plan = try #require(SpanPlanner.plan(BufferIndex.scan(dir).segments, from: F.at(0), to: F.at(90)))
        let url = dir.appendingPathComponent("out.wav")
        #expect(throws: SegmentCodecError.noCodec) { try SpanWriter.write(plan, from: dir, to: url) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aShortCompressedFileFails() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = F.seg(0, 5, run: "0000000a")
        // Named for 5 s, holding 4 s.
        try Data(count: 2 * 64_000).write(to: dir.appendingPathComponent(SegmentName.compressedName(for: s)))
        let plan = try #require(SpanPlanner.plan(BufferIndex.scan(dir).segments, from: F.at(0), to: F.at(5)))
        let url = dir.appendingPathComponent("out.wav")
        #expect(throws: WAVFormatError.tooShort) { try SpanWriter.write(plan, from: dir, to: url, codec: RawPCMCodec()) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
