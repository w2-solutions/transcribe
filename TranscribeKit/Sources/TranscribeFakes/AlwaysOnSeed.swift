import Foundation
import TranscribeCore

/// A ready-made always-on buffer for fake-engine runs and UI tests (`TRANSCRIBE_ALWAYS_ON=buffer:<min>`): as if the app
/// had been listening for the last `minutes`.
public enum AlwaysOnSeed {
    /// How the seeded audio talks: turns of `turnSeconds` with `pauseSeconds` of silence between them, the voices
    /// taking turns in this order, so a saved span looks like a conversation.
    static let turnSeconds = 6
    static let pauseSeconds = 1
    static let voices: [SyntheticPerson] = [.liam, .karan]

    /// Writes `minutes` contiguous 60 s segments of one new run into `directory` (created if missing), named by
    /// `SegmentName`, the last one ending at `endingAt` rounded to the millisecond (`SegmentName.canonical`), which is
    /// exactly where a scan of the folder reads it ending. Returns the segments, oldest first. Nothing for 0 or fewer.
    @discardableResult
    public static func writeBuffer(minutes: Int, endingAt: Date, directory: URL,
                                   run: String = SegmentName.randomRun()) throws -> [BufferSegment] {
        guard minutes > 0 else { return [] }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let segmentSeconds = AlwaysOnBuffer.seconds(AlwaysOnBuffer.segmentFrames)
        let end = SegmentName.canonical(endingAt)
        let first = end.addingTimeInterval(-Double(minutes) * segmentSeconds)
        // Each voice's 1 s table and a silent second, converted once (the bytes `append` would write for them).
        let tables = voices.map { Data(WAVFileWriter.pcm16(SyntheticAudio.cachedTable(for: $0))) }
        let silence = Data(count: AlwaysOnBuffer.sampleRate * 2)
        var written: [BufferSegment] = []
        for seq in 0 ..< minutes {
            let start = SegmentName.canonical(first.addingTimeInterval(Double(seq) * segmentSeconds))
            let name = SegmentName.make(start: start, run: run, seq: seq)
            let writer = try WAVFileWriter(url: directory.appendingPathComponent(name), sampleRate: AlwaysOnBuffer.sampleRate)
            // One second at a time: second s of the whole buffer is part of a turn or a pause.
            for second in 0 ..< Int(segmentSeconds) {
                let t = seq * Int(segmentSeconds) + second
                let cycle = turnSeconds + pauseSeconds
                if t % cycle < turnSeconds {
                    try writer.appendPCM16(tables[(t / cycle) % tables.count])     // the table is exactly 1 s, periodic
                } else {
                    try writer.appendPCM16(silence)
                }
            }
            try writer.finish()
            written.append(BufferSegment(name: name, start: start, run: run, seq: seq,
                                         frames: AlwaysOnBuffer.segmentFrames))
        }
        return written
    }
}
