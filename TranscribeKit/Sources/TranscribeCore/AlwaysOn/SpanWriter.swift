import Foundation

/// Writes a saved span as one WAV: the planned frames copied byte for byte from the buffer's segments, with
/// `AlwaysOnBuffer.joinFrames` of silence before every piece marked `joinBefore`. A WAV segment is read as it is; a
/// compressed one (`ao2_…m4a`) is decoded through `codec`, one chunk at a time, so no large temporary file is made and
/// the output is the same bytes either way.
public enum SpanWriter {
    /// Bins of the peaks returned with the file (as a recording's waveform).
    public static let peakBins = 200
    /// Frames read per chunk (1 MB).
    static let chunkFrames = 512 * 1024

    /// Synchronous file IO; run it off the main actor. On a throw `url` is deleted. A compressed piece without a
    /// `codec` throws `SegmentCodecError.noCodec`.
    public static func write(_ plan: SpanPlan, from dir: URL, to url: URL,
                             codec: (any SegmentCodec)? = nil) throws -> (duration: TimeInterval, peaks: [Float]) {
        do {
            let writer = try WAVFileWriter(url: url, sampleRate: AlwaysOnBuffer.sampleRate)
            let silence = Data(count: 2 * AlwaysOnBuffer.joinFrames)
            for piece in plan.pieces {
                if piece.joinBefore { try writer.appendPCM16(silence) }
                let source = resolve(piece.name, in: dir)
                var done = 0
                while done < piece.frameCount {
                    let n = Swift.min(chunkFrames, piece.frameCount - done)
                    try writer.appendPCM16(read(source, firstFrame: piece.firstFrame + done, count: n, codec: codec))
                    done += n
                }
            }
            let duration = try writer.finish()
            let peaks = try WaveformPeaks.peaks(ofWAV: url, bins: peakBins)
            return (duration, peaks)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// The file a piece reads: the named segment, or, when a planned WAV is gone because it was compressed after the
    /// plan was made, its compressed copy (same start, run and seq).
    static func resolve(_ name: String, in dir: URL) -> URL {
        let url = dir.appendingPathComponent(name)
        guard let stem = SegmentName.compressedStem(ofWAV: name),
              !FileManager.default.fileExists(atPath: url.path),
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path),
              let compressed = names.sorted().first(where: { $0.hasPrefix(stem) && SegmentName.parseCompressed($0) != nil })
        else { return url }
        return dir.appendingPathComponent(compressed)
    }

    static func read(_ url: URL, firstFrame: Int, count: Int, codec: (any SegmentCodec)?) throws -> Data {
        guard SegmentName.parseCompressed(url.lastPathComponent) != nil else {
            return try WAVFrameReader.read(url: url, firstFrame: firstFrame, count: count)
        }
        guard let codec else { throw SegmentCodecError.noCodec }
        let data = try codec.readPCM16(url, firstFrame: firstFrame, count: count)
        guard data.count == 2 * count else { throw WAVFormatError.tooShort }
        return data
    }
}
