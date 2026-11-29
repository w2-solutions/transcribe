import Foundation

/// Writes a saved span as one WAV: the planned frames copied byte for byte from the buffer's segments, with
/// `AlwaysOnBuffer.joinFrames` of silence before every piece marked `joinBefore`.
public enum SpanWriter {
    /// Bins of the peaks returned with the file (as a recording's waveform).
    public static let peakBins = 200
    /// Frames read per chunk (1 MB).
    static let chunkFrames = 512 * 1024

    /// Synchronous file IO; run it off the main actor. On a throw `url` is deleted.
    public static func write(_ plan: SpanPlan, from dir: URL, to url: URL) throws -> (duration: TimeInterval, peaks: [Float]) {
        do {
            let writer = try WAVFileWriter(url: url, sampleRate: AlwaysOnBuffer.sampleRate)
            let silence = Data(count: 2 * AlwaysOnBuffer.joinFrames)
            for piece in plan.pieces {
                if piece.joinBefore { try writer.appendPCM16(silence) }
                let source = dir.appendingPathComponent(piece.name)
                var done = 0
                while done < piece.frameCount {
                    let n = Swift.min(chunkFrames, piece.frameCount - done)
                    try writer.appendPCM16(WAVFrameReader.read(url: source, firstFrame: piece.firstFrame + done, count: n))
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
}
