import CryptoKit
import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on span writer")
struct SpanWriterTests {
    typealias F = BufferFixture

    func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    @Test func theOutputIsTheSourceRangesWithSilenceAtJoins() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = F.seg(0, 10, run: "0000000a")                 // 0 ... 10
        let b = F.seg(10.5, 5, run: "0000000b")               // 0.5 s gap: joined directly
        let c = F.seg(20, 8, run: "0000000c")                 // 4.5 s gap: 0.5 s of silence
        try F.write(a, in: dir) { Int16(truncatingIfNeeded: $0 &* 7) }
        try F.write(b, in: dir) { Int16(truncatingIfNeeded: 1_000 - $0) }
        try F.write(c, in: dir) { Int16(truncatingIfNeeded: ($0 % 300) * 90 - 13_000) }
        let segments = BufferIndex.scan(dir).segments
        let plan = try #require(SpanPlanner.plan(segments, from: F.at(2), to: F.at(24)))
        #expect(plan.pieces.map(\.joinBefore) == [false, false, true])

        let out = dir.appendingPathComponent("out/saved.wav")
        let result = try SpanWriter.write(plan, from: dir, to: out)

        var expected = Data()
        expected += try F.pcm(dir.appendingPathComponent(a.name))[(2 * 32_000) ..< (2 * 160_000)]
        expected += try F.pcm(dir.appendingPathComponent(b.name))
        expected += Data(count: 16_000)
        expected += try F.pcm(dir.appendingPathComponent(c.name))[0 ..< (2 * 64_000)]
        let written = try Data(contentsOf: out)
        #expect(written.count == plan.byteCount)
        #expect(sha(written.dropFirst(44)) == sha(expected))
        #expect(written.prefix(44) == WAVFileWriter.header(dataBytes: expected.count, sampleRate: 16_000))

        #expect(result.duration == Double(128_000 + 80_000 + 8_000 + 64_000) / 16_000)
        #expect(result.peaks.count == SpanWriter.peakBins)
        #expect(result.peaks == (try WaveformPeaks.peaks(ofWAV: out, bins: 200)))
    }

    @Test func largePiecesAreCopiedInChunks() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = F.seg(0, 60)                                   // 1.92 MB: more than one 1 MB chunk
        try F.write(s, in: dir) { Int16(truncatingIfNeeded: $0) }
        let plan = try #require(SpanPlanner.plan(BufferIndex.scan(dir).segments, from: F.at(0.5), to: F.at(60)))
        let out = dir.appendingPathComponent("big.wav")
        let result = try SpanWriter.write(plan, from: dir, to: out)
        #expect(result.duration == 59.5)
        let source = try F.pcm(dir.appendingPathComponent(s.name))
        #expect(sha(try F.pcm(out)) == sha(source.dropFirst(16_000)))
    }

    @Test func aFailureLeavesNoFile() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let present = F.seg(0, 5, run: "0000000a")
        try F.write(present, in: dir)
        let out = dir.appendingPathComponent("failed.wav")

        // A segment that is gone.
        let missing = SpanPlan(pieces: [SpanPiece(name: present.name, firstFrame: 0, frameCount: 80_000, joinBefore: false),
                                        SpanPiece(name: F.seg(10, 5, run: "0000000b").name, firstFrame: 0,
                                                  frameCount: 80_000, joinBefore: true)],
                               audioSeconds: 10, missedSeconds: 5, wallStart: F.at(0), wallEnd: F.at(15), byteCount: 0)
        #expect(throws: (any Error).self) { try SpanWriter.write(missing, from: dir, to: out) }
        #expect(!FileManager.default.fileExists(atPath: out.path))

        // A segment shorter than planned.
        let short = SpanPlan(pieces: [SpanPiece(name: present.name, firstFrame: 40_000, frameCount: 80_000, joinBefore: false)],
                             audioSeconds: 5, missedSeconds: 0, wallStart: F.at(2.5), wallEnd: F.at(7.5), byteCount: 0)
        #expect(throws: WAVFormatError.tooShort) { try SpanWriter.write(short, from: dir, to: out) }
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }
}

@Suite("WAVFileWriter raw PCM and WAVFrameReader")
struct WAVFileWriterPCMTests {
    @Test func appendPCM16CountsFrames() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pcm16-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try WAVFileWriter(url: url)
        try writer.appendPCM16(Data([1, 0, 2, 0, 3, 0]))
        try writer.appendPCM16(Data())
        #expect(writer.framesWritten == 3)
        try writer.append([0.5])
        #expect(writer.framesWritten == 4)
        #expect(try writer.finish() == 4.0 / 16_000)
        let data = try Data(contentsOf: url)
        #expect(data.count == 44 + 8)
        #expect(Array(data[44 ..< 50]) == [1, 0, 2, 0, 3, 0])
        #expect(BufferFixture.le32(data, 40) == 8)

        #expect(try WAVFrameReader.read(url: url, firstFrame: 1, count: 2) == Data([2, 0, 3, 0]))
        #expect(try WAVFrameReader.read(url: url, firstFrame: 4, count: 0) == Data())
        #expect(throws: WAVFormatError.tooShort) { try WAVFrameReader.read(url: url, firstFrame: 3, count: 2) }
        #expect(throws: WAVFormatError.tooShort) { try WAVFrameReader.read(url: url, firstFrame: 100, count: 1) }
    }

    @Test func appendPCM16RejectsAnOddLength() async {
        await #expect(processExitsWith: .failure) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("pcm16-odd-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            let writer = try WAVFileWriter(url: url)
            try writer.appendPCM16(Data([1, 2, 3]))
        }
    }
}
