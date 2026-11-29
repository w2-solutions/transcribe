import Foundation

/// Reads raw frames from a 44-byte-header 16 kHz mono Int16 WAV (what `WAVFileWriter` writes), without parsing the
/// header, so it also reads a file whose header sizes were never patched.
public enum WAVFrameReader {
    /// The bytes of frames `firstFrame ..< firstFrame + count`: 2 × count bytes from offset 44 + 2 × firstFrame.
    /// Throws `WAVFormatError.tooShort` when the file ends before the last of them.
    public static func read(url: URL, firstFrame: Int, count: Int) throws -> Data {
        precondition(firstFrame >= 0 && count >= 0, "WAVFrameReader: negative range")
        guard count > 0 else { return Data() }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(AlwaysOnBuffer.headerBytes + 2 * firstFrame))
        let wanted = 2 * count
        let data = try handle.read(upToCount: wanted) ?? Data()
        guard data.count == wanted else { throw WAVFormatError.tooShort }
        return data
    }
}
