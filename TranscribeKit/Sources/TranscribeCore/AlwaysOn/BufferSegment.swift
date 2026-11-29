import Foundation

/// The always-on rolling buffer's fixed numbers. The buffer is 16 kHz mono Int16 WAV files of at most 60 s each, in
/// `<root>/AlwaysOn/`, named by `SegmentName`. Times are wall-clock.
public enum AlwaysOnBuffer {
    public static let sampleRate = 16_000
    /// A segment rotates at 60 s of audio.
    public static let segmentFrames = 960_000
    /// The open segment's header is patched (and the file synced) every 5 s of audio.
    public static let flushFrames = 80_000
    /// The rolling window: a segment that ended this long ago is deleted.
    public static let window: TimeInterval = 3600
    /// A segment that starts more than this far past now (the clock went back) is deleted.
    public static let futureTolerance: TimeInterval = 300
    /// Silence put between two saved pieces that are a second or more apart (0.5 s).
    public static let joinFrames = 8_000
    /// Pieces this far apart or more are joined with `joinFrames` of silence; nearer pieces are joined directly.
    public static let joinGapThreshold: TimeInterval = 1.0
    /// A save needs at least this much audio.
    public static let minSaveAudio: TimeInterval = 3.0
    /// Keep going saves a part at 3 h of kept audio (`AudioImporter.maxDuration`).
    public static let keepPartAudio: TimeInterval = 10_800
    /// Keep going also ends a part before a gap this long or longer.
    public static let keepPartGap: TimeInterval = 3600
    /// Capture stops when a header flush finds less free space than this.
    public static let hardFloorBytes: Int64 = 150_000_000
    /// Bytes before the first sample of every segment (the canonical header `WAVFileWriter` writes).
    public static let headerBytes = 44

    /// `frames` of audio as seconds.
    public static func seconds(_ frames: Int) -> TimeInterval { Double(frames) / Double(sampleRate) }
}

/// One file of the rolling buffer. Within a run (one continuous stretch of capture) segment n+1 starts exactly where
/// segment n ends, so gaps lie only between runs.
public struct BufferSegment: Sendable, Equatable, Hashable, Comparable {
    public var name: String
    /// Wall time of the first sample, to the millisecond (what the name holds).
    public var start: Date
    /// The run's id: 8 lowercase hex digits.
    public var run: String
    /// The segment's place in its run, from 0.
    public var seq: Int
    public var frames: Int

    public var end: Date { start.addingTimeInterval(AlwaysOnBuffer.seconds(frames)) }
    public var seconds: TimeInterval { AlwaysOnBuffer.seconds(frames) }

    public init(name: String, start: Date, run: String, seq: Int, frames: Int) {
        self.name = name; self.start = start; self.run = run; self.seq = seq; self.frames = frames
    }

    /// A segment from its file name and size: frames = (size − 44) / 2, so no header read is needed and it also works
    /// for the open file and for a crash's leftovers. Nil when the name is not a segment name.
    public init?(name: String, fileSize: Int) {
        guard let parsed = SegmentName.parse(name) else { return nil }
        self.init(name: name, start: parsed.start, run: parsed.run, seq: parsed.seq,
                  frames: Swift.max(0, (fileSize - AlwaysOnBuffer.headerBytes) / 2))
    }

    /// Sort order: start, then run, then seq (then name, which those determine).
    public static func < (a: BufferSegment, b: BufferSegment) -> Bool {
        if a.start != b.start { return a.start < b.start }
        if a.run != b.run { return a.run < b.run }
        if a.seq != b.seq { return a.seq < b.seq }
        return a.name < b.name
    }
}

/// `ao1_<start, Unix ms>_<run, 8 lowercase hex>_<seq, at least 4 digits>.wav`.
public enum SegmentName {
    public static let prefix = "ao1_"
    public static let fileExtension = "wav"
    /// The longest start field `parse` accepts.
    static let maxMillisecondDigits = 15

    /// Whole Unix milliseconds of `start` (rounded).
    public static func milliseconds(_ start: Date) -> Int64 {
        Int64((start.timeIntervalSince1970 * 1000).rounded())
    }

    /// `date` rounded to the millisecond, exactly as `parse` reads it back from a name.
    public static func canonical(_ date: Date) -> Date { self.date(milliseconds: milliseconds(date)) }

    /// The date of whole Unix milliseconds.
    public static func date(milliseconds ms: Int64) -> Date {
        Date(timeIntervalSince1970: Double(ms) / 1000)
    }

    public static func make(start: Date, run: String, seq: Int) -> String {
        precondition(isRun(run), "SegmentName: run must be 8 lowercase hex digits")
        precondition(seq >= 0, "SegmentName: negative seq")
        let s = String(seq)
        let padded = String(repeating: "0", count: Swift.max(0, 4 - s.count)) + s
        return "\(prefix)\(milliseconds(start))_\(run)_\(padded).\(fileExtension)"
    }

    /// Nil for anything that is not exactly a segment name made by `make`.
    public static func parse(_ name: String) -> (start: Date, run: String, seq: Int)? {
        guard name.hasPrefix(prefix), name.hasSuffix(".\(fileExtension)") else { return nil }
        let body = name.dropFirst(prefix.count).dropLast(fileExtension.count + 1)
        let parts = body.split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let msText = parts[0], run = String(parts[1]), seqText = parts[2]
        // At most 15 digits (about 31,000 years): every such value survives Double exactly, and a junk name near
        // Int64.max would otherwise trap converting back to Int64 in `make`, crashing every scan of the folder.
        guard !msText.isEmpty, msText.count <= maxMillisecondDigits, msText.allSatisfy({ $0.isASCII && $0.isNumber }),
              let ms = Int64(msText) else { return nil }
        guard isRun(run) else { return nil }
        guard seqText.count >= 4, seqText.allSatisfy({ $0.isASCII && $0.isNumber }), let seq = Int(seqText) else { return nil }
        // Only the canonical spelling: no extra leading zeros beyond the 4-digit padding.
        guard make(start: date(milliseconds: ms), run: run, seq: seq) == name else { return nil }
        return (date(milliseconds: ms), run, seq)
    }

    /// 8 lowercase hex digits.
    public static func isRun(_ run: String) -> Bool {
        run.utf8.count == 8 && run.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    /// A fresh random run id.
    public static func randomRun() -> String {
        let v = UInt32.random(in: .min ... .max)
        let hex = String(v, radix: 16)
        return String(repeating: "0", count: 8 - hex.count) + hex
    }
}
