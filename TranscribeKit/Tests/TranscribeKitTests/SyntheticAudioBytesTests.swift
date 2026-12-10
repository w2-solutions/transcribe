import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes

/// The fakes write synthetic audio from PCM16 tables converted once (`WAVFileWriter.pcm16`); the files must be exactly
/// what converting every Float sample through `WAVFileWriter.append` writes.
@Suite("Synthetic audio bytes")
struct SyntheticAudioBytesTests {
    func temp(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("synth-bytes-\(UUID().uuidString)-\(name).wav")
    }

    /// The reference: every sample of the same signal as Floats through `append`, in 1 s chunks.
    func reference(duration: TimeInterval, segments: [(TimeRange, SyntheticPerson)], to url: URL) throws {
        let rate = SyntheticAudio.sampleRate
        let total = Int((duration * Double(rate)).rounded())
        let writer = try WAVFileWriter(url: url, sampleRate: rate)
        var start = 0
        while start < total {
            let n = min(rate, total - start)
            var chunk = [Float](repeating: 0, count: n)
            for (range, person) in segments.sorted(by: { $0.0.start < $1.0.start }) {
                let a = Int(range.start * Double(rate)), b = Int(range.end * Double(rate))
                let table = SyntheticAudio.table(for: person)
                for s in max(a, start) ..< max(max(a, start), min(b, start + n)) { chunk[s - start] = table[s % rate] }
            }
            try writer.append(chunk)
            start += n
        }
        try writer.finish()
    }

    @Test func syntheticAudioWritesWhatAppendWrites() throws {
        let segments: [(TimeRange, SyntheticPerson)] = [
            (TimeRange(start: 0.3, end: 2.71), .liam), (TimeRange(start: 2.5, end: 4.05), .karan),
            (TimeRange(start: 5, end: 6.5), .stranger),
        ]
        let fast = temp("fast"), slow = temp("slow")
        defer { try? FileManager.default.removeItem(at: fast); try? FileManager.default.removeItem(at: slow) }
        _ = try SyntheticAudio.write(to: fast, duration: 7.3, segments: segments)
        try reference(duration: 7.3, segments: segments, to: slow)
        #expect(try Data(contentsOf: fast) == Data(contentsOf: slow))
    }

    @Test func seededBufferWritesWhatAppendWrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("synth-seed-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let segments = try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: Date(timeIntervalSince1970: 1_800_000_000), directory: dir)
        // Second t of the buffer: a 6 s turn (liam, karan, ...) then 1 s of silence.
        for (seq, segment) in segments.enumerated() {
            let slow = temp("seg\(seq)")
            defer { try? FileManager.default.removeItem(at: slow) }
            let writer = try WAVFileWriter(url: slow, sampleRate: AlwaysOnBuffer.sampleRate)
            for second in 0 ..< 60 {
                let t = seq * 60 + second
                if t % 7 < 6 {
                    try writer.append(SyntheticAudio.table(for: [SyntheticPerson.liam, .karan][(t / 7) % 2]))
                } else {
                    try writer.append([Float](repeating: 0, count: AlwaysOnBuffer.sampleRate))
                }
            }
            try writer.finish()
            #expect(try Data(contentsOf: dir.appendingPathComponent(segment.name)) == Data(contentsOf: slow))
        }
    }

    @Test func theScriptedToneIsTheTableFromAnyFrame() {
        let table = SyntheticAudio.table(for: .liam)
        for from in [0, 1, 15_999, 16_000, 31_999, 1_234_567] {
            let tone = ScriptedAlwaysOnCapture.tone(from: from, count: 40_000)
            #expect(tone == (0 ..< 40_000).map { table[(from + $0) % table.count] })
        }
    }
}
