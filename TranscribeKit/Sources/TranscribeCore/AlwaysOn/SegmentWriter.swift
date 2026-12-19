import Foundation

/// Writes always-on audio into 60 s segment files. Not Sendable: one owner (`BufferRecorder`).
///
/// A run is one continuous stretch of capture. The first chunk of a run starts it at the wall time of its first
/// sample (the arrival time minus the chunk's length, rounded to the millisecond), with a fresh run id and seq 0; within a
/// run each segment starts exactly where the one before ended, so gaps lie only between runs. A host-time jump or a
/// wall clock running ahead of the run or far behind it (`RunBreak`), `breakRun()` and `close()` end the run.
public final class SegmentWriter {
    public let directory: URL
    private let makeRun: () -> String

    private struct Run {
        var id: String
        var nextSeq: Int
        /// Where the next segment of the run starts (the end of the last closed one).
        var nextStart: Date
        /// Host seconds where the next chunk should begin, when the last chunk had a host time.
        var expectedHost: Double?
    }

    private struct Open {
        var segment: BufferSegment
        var writer: WAVFileWriter
    }

    private var run: Run?
    private var open: Open?
    private var framesSinceFlush = 0
    /// Header flushes so far (one every `flushFrames`). The owner compares it across an ingest to check free space.
    public private(set) var flushCount = 0
    /// Finishes a segment's file (a test seam, to make finishing fail).
    var finishFile: (WAVFileWriter) throws -> Void = { try $0.finish() }

    public init(directory: URL, makeRun: @escaping () -> String = SegmentName.randomRun) {
        self.directory = directory
        self.makeRun = makeRun
    }

    /// The open segment's file name.
    public var openName: String? { open?.segment.name }
    /// The open segment as written so far.
    public var openSegment: BufferSegment? { open?.segment }

    /// Writes a chunk that arrived at `wallNow`; `hostSeconds` is the host time of its first sample. Returns the
    /// segments this closed (rotation at 60 s, or the run breaking).
    public func ingest(_ samples: [Float], hostSeconds: Double?, wallNow: Date) throws -> [BufferSegment] {
        guard !samples.isEmpty else { return [] }
        let chunkSeconds = AlwaysOnBuffer.seconds(samples.count)
        var closed: [BufferSegment] = []

        if let current = run {
            let end = open?.segment.end ?? current.nextStart
            if RunBreak.isBreak(expectedHost: current.expectedHost, chunkHost: hostSeconds, expectedEnd: end,
                                wallNow: wallNow, chunkSeconds: chunkSeconds) {
                if let s = try breakRun() { closed.append(s) }
            }
        }
        if run == nil {
            let start = SegmentName.canonical(wallNow.addingTimeInterval(-chunkSeconds))
            run = Run(id: freshRun(start: start), nextSeq: 0, nextStart: start, expectedHost: nil)
        }

        var offset = 0
        while offset < samples.count {
            if open == nil { try openNext() }
            guard var o = open else { break }
            let n = Swift.min(samples.count - offset, AlwaysOnBuffer.segmentFrames - o.segment.frames)
            try o.writer.append(Array(samples[offset ..< offset + n]))
            o.segment.frames += n
            o.segment.bytes = AlwaysOnBuffer.headerBytes + 2 * o.segment.frames
            open = o
            offset += n
            framesSinceFlush += n
            if o.segment.frames >= AlwaysOnBuffer.segmentFrames {
                if let s = try closeOpen(throwOnFailure: true) { closed.append(s) }
                flushCount += 1                                  // finishing a file syncs it too
            } else if framesSinceFlush >= AlwaysOnBuffer.flushFrames {
                try o.writer.flushHeader()
                framesSinceFlush = 0
                flushCount += 1
            }
        }
        run?.expectedHost = hostSeconds.map { $0 + chunkSeconds }
        return closed
    }

    /// Closes the open segment (nil if none); the next chunk starts a new run. The segment is returned even when its
    /// file fails to finish (its frames are on disk, and launch repair patches its header), so the owner learns of it
    /// and prunes it like any other: an interruption, an input loss or a stall closes it this way and capture goes on.
    @discardableResult public func breakRun() throws -> BufferSegment? {
        run = nil
        return try closeOpen(throwOnFailure: false)
    }

    /// Closes the open segment and ends the run (nil if none). Writing again afterwards starts a new run.
    @discardableResult public func close() throws -> BufferSegment? {
        try breakRun()
    }

    private func openNext() throws {
        guard var current = run else { return }
        // The start the name holds, so this segment equals what a later scan of the folder reads.
        let start = SegmentName.canonical(current.nextStart)
        let name = SegmentName.make(start: start, run: current.id, seq: current.nextSeq)
        let writer = try WAVFileWriter(url: directory.appendingPathComponent(name), sampleRate: AlwaysOnBuffer.sampleRate)
        open = Open(segment: BufferSegment(name: name, start: start, run: current.id,
                                           seq: current.nextSeq, frames: 0, bytes: AlwaysOnBuffer.headerBytes),
                    writer: writer)
        current.nextSeq += 1
        run = current
        framesSinceFlush = 0
    }

    /// Finishes the open file. A file that fails to finish is still given up: its frames are on disk, and launch
    /// repair patches its header. With `throwOnFailure` (a rotation inside `ingest`) the failure is thrown, so the
    /// capture ends and its owner rescans the folder; otherwise the segment is returned all the same.
    private func closeOpen(throwOnFailure: Bool) throws -> BufferSegment? {
        guard let o = open else { return nil }
        open = nil
        framesSinceFlush = 0
        if var current = run {
            current.nextStart = o.segment.end
            run = current
        }
        do {
            try finishFile(o.writer)
        } catch {
            if throwOnFailure { throw error }
        }
        return o.segment
    }

    /// A run id whose first file does not exist yet (`WAVFileWriter` replaces an existing file).
    private func freshRun(start: Date) -> String {
        var id = makeRun()
        for _ in 0 ..< 16 {
            let name = SegmentName.make(start: start, run: id, seq: 0)
            if !FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) { break }
            id = makeRun()
        }
        return id
    }
}
