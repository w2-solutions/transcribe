import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on compressed segment names")
struct SegmentCompressedNameTests {
    typealias F = BufferFixture

    @Test func roundTrips() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000.123)
        let s = BufferSegment(name: SegmentName.make(start: start, run: "0a1b2c3d", seq: 7),
                              start: SegmentName.canonical(start), run: "0a1b2c3d", seq: 7, frames: 960_000)
        let name = SegmentName.compressedName(for: s)
        #expect(name == "ao2_1800000000123_0a1b2c3d_0007_960000.m4a")
        let parsed = try #require(SegmentName.parseCompressed(name))
        #expect(parsed.start == SegmentName.date(milliseconds: 1_800_000_000_123))
        #expect(parsed.run == "0a1b2c3d" && parsed.seq == 7 && parsed.frames == 960_000)
        // `parse` reads both forms; `parseWAV` only the WAV's.
        #expect(SegmentName.parse(name)?.seq == 7)
        #expect(SegmentName.parseWAV(name) == nil)
        #expect(SegmentName.wavName(ofCompressed: name) == s.name)
        #expect(SegmentName.compressedStem(ofWAV: s.name) == "ao2_1800000000123_0a1b2c3d_0007_")
        #expect(name.hasPrefix(try #require(SegmentName.compressedStem(ofWAV: s.name))))
        #expect(SegmentName.makeCompressed(start: start, run: "0a1b2c3d", seq: 7, frames: 0)
                == "ao2_1800000000123_0a1b2c3d_0007_0.m4a")
    }

    @Test func rejectsOtherNames() {
        for name in [
            "ao2_1800000000123_0a1b2c3d_0007.m4a",               // no frames
            "ao2_1800000000123_0a1b2c3d_0007_960000.wav",        // another extension
            "ao1_1800000000123_0a1b2c3d_0007_960000.m4a",        // the WAV's prefix
            "ao2_1800000000123_0a1b2c3d_0007_0960000.m4a",       // frames padded
            "ao2_1800000000123_0a1b2c3d_0007_-5.m4a",
            "ao2_1800000000123_0a1b2c3d_0007_.m4a",
            "ao2_1800000000123_0a1b2c3d_0007_1234567890.m4a",    // 10 digits
            "ao2_1800000000123_0a1b2c3d_007_960000.m4a",         // seq too short
            "ao2_1800000000123_0A1B2C3D_0007_960000.m4a",        // upper case
            "ao2_1800000000123_0a1b2c3d_0007_960000.tmp.m4a",    // the codec's temporary file
            "ao2_1800000000123_0a1b2c3d_0007_960000.m4a.part",
        ] {
            #expect(SegmentName.parseCompressed(name) == nil, "\(name)")
            #expect(SegmentName.parse(name) == nil, "\(name)")
            #expect(BufferSegment(name: name, fileSize: 1_000) == nil, "\(name)")
        }
    }

    @Test func framesComeFromTheNameAndBytesFromTheSize() throws {
        let wav = try #require(BufferSegment(name: SegmentName.make(start: F.t0, run: "00000001", seq: 0),
                                             fileSize: 44 + 32_000))
        #expect(wav.frames == 16_000 && wav.bytes == 44 + 32_000 && !wav.isCompressed)
        let name = SegmentName.compressedName(for: wav)
        let compressed = try #require(BufferSegment(name: name, fileSize: 9_000))
        #expect(compressed.isCompressed)
        #expect(compressed.frames == 16_000 && compressed.bytes == 9_000)
        #expect(compressed.start == wav.start && compressed.run == wav.run && compressed.seq == wav.seq)
        #expect(compressed.end == wav.end)
    }

    /// `bytes` is disk metadata: a segment built from frames alone equals the scan's.
    @Test func equalityIgnoresBytes() {
        let a = F.seg(0, 1)
        var b = a
        b.bytes = 32_044
        #expect(a == b)
        #expect(Set([a, b]).count == 1)
    }

    @Test func compressedSegmentsSortWithTheirRun() throws {
        let a = F.seg(0, 60, run: "0000000a", seq: 0)
        let b = F.seg(60, 60, run: "0000000a", seq: 1)
        let c = try #require(BufferSegment(name: SegmentName.compressedName(for: a), fileSize: 100))
        #expect([b, c].sorted() == [c, b])
    }

    @Test func theOpenSegmentCountsItsBytes() throws {
        let dir = try F.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = SegmentWriter(directory: dir, makeRun: { "0000000a" })
        _ = try writer.ingest([Float](repeating: 0.1, count: 16_000), hostSeconds: nil, wallNow: F.at(1))
        #expect(writer.openSegment?.bytes == 44 + 32_000)
        _ = try writer.close()
    }
}
