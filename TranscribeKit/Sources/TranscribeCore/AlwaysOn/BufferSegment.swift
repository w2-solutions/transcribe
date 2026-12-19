import Foundation

/// The always-on rolling buffer's fixed numbers. The buffer is 16 kHz mono Int16 segments of at most 60 s each, in
/// `<root>/AlwaysOn/`, named by `SegmentName`: the open segment is a WAV, and on the Mac a closed one is compressed to
/// Apple Lossless (`SegmentCodec`, `SegmentCompressor`). Times are wall-clock.
public enum AlwaysOnBuffer {
    public static let sampleRate = 16_000
    /// A segment rotates at 60 s of audio.
    public static let segmentFrames = 960_000
    /// The open segment's header is patched (and the file synced) every 5 s of audio.
    public static let flushFrames = 80_000
    /// The rolling window: a segment that ended this long ago is deleted. The iPhone's always; the Mac's default
    /// (`AlwaysOnWindow`).
    public static let window: TimeInterval = 3600
    /// Above the window: once the buffer passes this many bytes, the oldest sound is deleted early (10 GB).
    public static let maxBufferBytes: Int64 = 10_000_000_000
    /// Above the window: while free space is under this, the oldest sound is deleted early (5 GB).
    public static let minFreeBytes: Int64 = 5_000_000_000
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

/// How long always-on keeps sound ("Keep sound for", Mac only; the iPhone is always `.hour`). Per Mac, never synced.
public enum AlwaysOnWindow: String, CaseIterable, Sendable, Codable {
    case hour, day, week

    /// The window in seconds: 3,600, 86,400 or 604,800.
    public var seconds: TimeInterval {
        switch self {
        case .hour: 3600
        case .day: 86_400
        case .week: 604_800
        }
    }
}

/// One file of the rolling buffer. Within a run (one continuous stretch of capture) segment n+1 starts exactly where
/// segment n ends, so gaps lie only between runs.
///
/// Equality and hashing ignore `bytes`: a segment is the same audio whether it is a WAV or its compressed copy's size
/// was read, and segments built from frames alone (tests, the writer's open segment) compare equal to a scan's.
public struct BufferSegment: Sendable, Equatable, Hashable, Comparable {
    public var name: String
    /// Wall time of the first sample, to the millisecond (what the name holds).
    public var start: Date
    /// The run's id: 8 lowercase hex digits.
    public var run: String
    /// The segment's place in its run, from 0.
    public var seq: Int
    public var frames: Int
    /// The file's size on disk (0 when not read from a file).
    public var bytes: Int

    public var end: Date { start.addingTimeInterval(AlwaysOnBuffer.seconds(frames)) }
    public var seconds: TimeInterval { AlwaysOnBuffer.seconds(frames) }
    /// Compressed to Apple Lossless (`ao2_…m4a`); otherwise a WAV (`ao1_…wav`).
    public var isCompressed: Bool { name.hasPrefix(SegmentName.compressedPrefix) }

    public init(name: String, start: Date, run: String, seq: Int, frames: Int, bytes: Int = 0) {
        self.name = name; self.start = start; self.run = run; self.seq = seq; self.frames = frames; self.bytes = bytes
    }

    /// A segment from its file name and size. A WAV's frames = (size − 44) / 2, so no header read is needed and it
    /// also works for the open file and for a crash's leftovers; a compressed segment's frames are in its name. Nil
    /// when the name is not a segment name.
    public init?(name: String, fileSize: Int) {
        if let parsed = SegmentName.parseCompressed(name) {
            self.init(name: name, start: parsed.start, run: parsed.run, seq: parsed.seq, frames: parsed.frames,
                      bytes: fileSize)
            return
        }
        guard let parsed = SegmentName.parse(name) else { return nil }
        self.init(name: name, start: parsed.start, run: parsed.run, seq: parsed.seq,
                  frames: Swift.max(0, (fileSize - AlwaysOnBuffer.headerBytes) / 2), bytes: fileSize)
    }

    public static func == (a: BufferSegment, b: BufferSegment) -> Bool {
        a.name == b.name && a.start == b.start && a.run == b.run && a.seq == b.seq && a.frames == b.frames
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name); hasher.combine(start); hasher.combine(run); hasher.combine(seq); hasher.combine(frames)
    }

    /// Sort order: start, then run, then seq (then name, which those determine).
    public static func < (a: BufferSegment, b: BufferSegment) -> Bool {
        if a.start != b.start { return a.start < b.start }
        if a.run != b.run { return a.run < b.run }
        if a.seq != b.seq { return a.seq < b.seq }
        return a.name < b.name
    }
}

/// `ao1_<start, Unix ms>_<run, 8 lowercase hex>_<seq, at least 4 digits>.wav`, and once compressed
/// `ao2_<start>_<run>_<seq>_<frames>.m4a` (Apple Lossless; the frames are in the name, since the size no longer
/// gives them).
public enum SegmentName {
    public static let prefix = "ao1_"
    public static let fileExtension = "wav"
    public static let compressedPrefix = "ao2_"
    public static let compressedExtension = "m4a"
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

    /// The compressed segment's name for `segment`: its start, run and seq, and its frames.
    public static func compressedName(for segment: BufferSegment) -> String {
        makeCompressed(start: segment.start, run: segment.run, seq: segment.seq, frames: segment.frames)
    }

    public static func makeCompressed(start: Date, run: String, seq: Int, frames: Int) -> String {
        precondition(frames >= 0, "SegmentName: negative frames")
        let wav = make(start: start, run: run, seq: seq)
        let body = wav.dropFirst(prefix.count).dropLast(fileExtension.count + 1)
        return "\(compressedPrefix)\(body)_\(frames).\(compressedExtension)"
    }

    /// The start, run and seq of a segment name of either form (a WAV's or a compressed one's); nil for anything else.
    public static func parse(_ name: String) -> (start: Date, run: String, seq: Int)? {
        if let c = parseCompressed(name) { return (c.start, c.run, c.seq) }
        return parseWAV(name)
    }

    /// Nil for anything that is not exactly a compressed segment name made by `makeCompressed`.
    public static func parseCompressed(_ name: String) -> (start: Date, run: String, seq: Int, frames: Int)? {
        guard name.hasPrefix(compressedPrefix), name.hasSuffix(".\(compressedExtension)") else { return nil }
        let body = name.dropFirst(compressedPrefix.count).dropLast(compressedExtension.count + 1)
        guard let cut = body.lastIndex(of: "_") else { return nil }
        let framesText = body[body.index(after: cut)...]
        // At most 9 digits (far above a 60 s segment's 960,000), so the value always fits.
        guard !framesText.isEmpty, framesText.count <= 9, framesText.allSatisfy({ $0.isASCII && $0.isNumber }),
              let frames = Int(framesText) else { return nil }
        guard let wav = parseWAV("\(prefix)\(body[..<cut]).\(fileExtension)") else { return nil }
        guard makeCompressed(start: wav.start, run: wav.run, seq: wav.seq, frames: frames) == name else { return nil }
        return (wav.start, wav.run, wav.seq, frames)
    }

    /// The WAV segment name with the same start, run and seq as a compressed one (nil when `name` is not one).
    public static func wavName(ofCompressed name: String) -> String? {
        parseCompressed(name).map { make(start: $0.start, run: $0.run, seq: $0.seq) }
    }

    /// The prefix every compressed name with the start, run and seq of the WAV segment `name` begins with (nil when
    /// `name` is not a WAV segment name): `ao2_<start>_<run>_<seq>_`.
    public static func compressedStem(ofWAV name: String) -> String? {
        guard parseWAV(name) != nil else { return nil }
        return "\(compressedPrefix)\(name.dropFirst(prefix.count).dropLast(fileExtension.count + 1))_"
    }

    /// Nil for anything that is not exactly a WAV segment name made by `make`.
    public static func parseWAV(_ name: String) -> (start: Date, run: String, seq: Int)? {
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
