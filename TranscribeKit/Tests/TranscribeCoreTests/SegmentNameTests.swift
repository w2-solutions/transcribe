import Foundation
import Testing
@testable import TranscribeCore

@Suite("Always-on segment names")
struct SegmentNameTests {
    @Test func roundTrips() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000.123)
        let name = SegmentName.make(start: start, run: "0a1b2c3d", seq: 7)
        #expect(name == "ao1_1800000000123_0a1b2c3d_0007.wav")
        let parsed = try #require(SegmentName.parse(name))
        #expect(parsed.start == SegmentName.date(milliseconds: 1_800_000_000_123))
        #expect(abs(parsed.start.timeIntervalSince(start)) < 0.0005)
        #expect(parsed.run == "0a1b2c3d")
        #expect(parsed.seq == 7)

        let wide = SegmentName.make(start: start, run: "ffffffff", seq: 12_345)
        #expect(wide == "ao1_1800000000123_ffffffff_12345.wav")
        #expect(SegmentName.parse(wide)?.seq == 12_345)

        // The longest start accepted (15 digits) still round-trips.
        let far = "ao1_999999999999999_0a1b2c3d_0000.wav"
        #expect(SegmentName.parse(far)?.start == SegmentName.date(milliseconds: 999_999_999_999_999))
    }

    @Test func rejectsOtherNames() {
        for name in [
            "ao2_1800000000123_0a1b2c3d_0007.wav",          // another format
            "ao1_1800000000123_0a1b2c3d.wav",               // no seq
            "ao1_1800000000123_0a1b2c3g_0007.wav",          // not hex
            "ao1_1800000000123_0A1B2C3D_0007.wav",          // upper case
            "ao1_1800000000123_0a1b2c3_0007.wav",           // 7 digits
            "ao1_1800000000123_0a1b2c3d_0007.m4a",          // another extension
            "ao1_1800000000123_0a1b2c3d_007.wav",           // seq too short
            "ao1_1800000000123_0a1b2c3d_00007.wav",         // seq padded beyond 4
            "ao1_-5_0a1b2c3d_0007.wav",                     // negative time
            "ao1__0a1b2c3d_0007.wav",
            "ao1_1800000000123_0a1b2c3d_0007_x.wav",
            ".DS_Store", "ao1_1800000000123_0a1b2c3d_0007.wav.part",
            "ao1_9223372036854775807_0a1b2c3d_0007.wav",    // Int64.max: must not trap
            "ao1_9223372036854775808_0a1b2c3d_0007.wav",    // past Int64
            "ao1_1000000000000000_0a1b2c3d_0007.wav",       // 16 digits
        ] {
            #expect(SegmentName.parse(name) == nil, "\(name)")
            #expect(BufferSegment(name: name, fileSize: 1_000) == nil, "\(name)")
        }
    }

    @Test func framesComeFromTheFileSize() throws {
        let name = SegmentName.make(start: BufferFixture.t0, run: "00000001", seq: 0)
        #expect(try #require(BufferSegment(name: name, fileSize: 44 + 32_000)).frames == 16_000)
        #expect(try #require(BufferSegment(name: name, fileSize: 44 + 32_001)).frames == 16_000)   // half frame
        #expect(try #require(BufferSegment(name: name, fileSize: 44)).frames == 0)
        #expect(try #require(BufferSegment(name: name, fileSize: 10)).frames == 0)
        let s = try #require(BufferSegment(name: name, fileSize: 44 + 32_000))
        #expect(s.end == BufferFixture.t0.addingTimeInterval(1))
        #expect(s.run == "00000001" && s.seq == 0 && s.start == BufferFixture.t0)
    }

    @Test func sortsByStartThenRunThenSeq() {
        let a = BufferFixture.seg(0, 60, run: "00000002", seq: 0)
        let b = BufferFixture.seg(0, 60, run: "00000002", seq: 1)       // same start (a frozen clock), later seq
        let c = BufferFixture.seg(0, 60, run: "00000003", seq: 0)
        let d = BufferFixture.seg(-1, 60, run: "ffffffff", seq: 9)
        let e = BufferFixture.seg(60, 60, run: "00000001", seq: 0)
        #expect([e, c, b, a, d].sorted() == [d, a, b, c, e])
    }

    @Test func randomRunsAreValid() {
        for _ in 0 ..< 100 { #expect(SegmentName.isRun(SegmentName.randomRun())) }
    }
}
