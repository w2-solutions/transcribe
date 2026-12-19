import Foundation

/// Compresses a closed always-on segment losslessly and reads frames back from the compressed file. The real one is
/// `ALACSegmentCodec` (TranscribeKit; Apple Lossless through AVFoundation, which TranscribeCore does not import).
/// Synchronous file IO: call it off the main actor.
public protocol SegmentCodec: Sendable {
    /// Compresses the 44-byte-header 16 kHz mono Int16 WAV `wav` (frames from its size, as `BufferSegment` counts
    /// them) into `m4a`. Leaves nothing at `m4a` unless the result decodes to exactly the WAV's samples; never touches
    /// `wav`.
    func compress(_ wav: URL, to m4a: URL) throws
    /// The bytes of frames `firstFrame ..< firstFrame + count` as 16-bit little-endian PCM, exactly what
    /// `WAVFrameReader.read` returns for the WAV the file was made from. Throws `WAVFormatError.tooShort` when the
    /// file ends before the last of them.
    func readPCM16(_ url: URL, firstFrame: Int, count: Int) throws -> Data
}

public enum SegmentCodecError: Error, Sendable, Equatable {
    /// A save needs a compressed segment and no codec was given.
    case noCodec
    /// The WAV holds no frames.
    case empty
    /// The compressed file does not decode to the WAV's frames (count or samples); it was not kept.
    case mismatch
    /// The encoder or decoder failed (the error's type).
    case failed(String)
}
