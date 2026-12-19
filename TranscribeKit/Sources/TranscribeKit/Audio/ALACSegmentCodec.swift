@preconcurrency import AVFoundation
import Foundation
import TranscribeCore

/// Apple Lossless for the always-on buffer's closed segments (Mac): 16 kHz, mono, 16-bit, in `.m4a`, through
/// `AVAudioFile`. Lossless, so a segment decodes to exactly the samples its WAV held, at about half the size.
///
/// `compress` reads the WAV's samples straight from the file (`WAVFrameReader`, so an unpatched header does not
/// matter), writes `<name>.tmp.m4a` beside the destination, decodes that whole file again and compares it with the WAV
/// frame for frame, and only then renames it into place: a failed, interrupted or inexact compression leaves nothing at
/// the destination, and the temporary name is not a segment name (launch's `BufferIndex.deleteUnknown` removes a crash's
/// leftover). Synchronous: call it off the main actor.
public struct ALACSegmentCodec: SegmentCodec {
    /// Frames read, written or compared at a time (64 k frames, 128 KB).
    static let chunkFrames = 65_536
    static let sampleRate = Double(AlwaysOnBuffer.sampleRate)

    public init() {}

    public func compress(_ wav: URL, to m4a: URL) throws {
        let fm = FileManager.default
        let size = try wav.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let frames = Swift.max(0, (size - AlwaysOnBuffer.headerBytes) / 2)
        guard frames > 0 else { throw SegmentCodecError.empty }
        let temp = Self.temporaryURL(for: m4a)
        try? fm.removeItem(at: temp)
        do {
            try Self.encode(wav, frames: frames, to: temp)
            try Self.verify(temp, against: wav, frames: frames)
            try? fm.removeItem(at: m4a)
            try fm.moveItem(at: temp, to: m4a)
        } catch {
            try? fm.removeItem(at: temp)
            switch error {
            case is SegmentCodecError, is WAVFormatError: throw error
            default: throw SegmentCodecError.failed(String(describing: type(of: error)))
            }
        }
    }

    public func readPCM16(_ url: URL, firstFrame: Int, count: Int) throws -> Data {
        precondition(firstFrame >= 0 && count >= 0, "ALACSegmentCodec: negative range")
        guard count > 0 else { return Data() }
        let file = try Self.openForReading(url)
        guard Int64(firstFrame) + Int64(count) <= file.length else { throw WAVFormatError.tooShort }
        file.framePosition = AVAudioFramePosition(firstFrame)
        var out = Data(capacity: 2 * count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(Swift.min(count, Self.chunkFrames)))
        else { throw SegmentCodecError.failed("buffer") }
        var left = count
        while left > 0 {
            let n = Swift.min(left, Self.chunkFrames)
            try file.read(into: buffer, frameCount: AVAudioFrameCount(n))
            let got = Int(buffer.frameLength)
            guard got > 0 else { throw WAVFormatError.tooShort }
            out.append(Self.bytes(of: buffer))
            left -= Swift.min(got, left)
        }
        guard out.count == 2 * count else { throw WAVFormatError.tooShort }
        return out
    }

    /// `<name>.tmp.m4a` beside `m4a` (the extension stays `.m4a`, which `AVAudioFile` takes the file type from).
    static func temporaryURL(for m4a: URL) -> URL {
        m4a.deletingPathExtension().appendingPathExtension("tmp").appendingPathExtension(SegmentName.compressedExtension)
    }

    /// The processing format both directions use: 16 kHz mono interleaved Int16, the WAV's own sample layout.
    static func pcmFormat() throws -> AVAudioFormat {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1,
                                         interleaved: true)
        else { throw SegmentCodecError.failed("format") }
        return format
    }

    static func openForReading(_ url: URL) throws -> AVAudioFile {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        let format = file.processingFormat
        guard format.sampleRate == sampleRate, format.channelCount == 1 else {
            throw SegmentCodecError.failed("format")
        }
        return file
    }

    private static func encode(_ wav: URL, frames: Int, to url: URL) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: sampleRate,
                                       AVNumberOfChannelsKey: 1, AVEncoderBitDepthHintKey: 16]
        let writer = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
        defer { writer.close() }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: writer.processingFormat,
                                            frameCapacity: AVAudioFrameCount(chunkFrames))
        else { throw SegmentCodecError.failed("buffer") }
        var done = 0
        while done < frames {
            let n = Swift.min(chunkFrames, frames - done)
            let data = try WAVFrameReader.read(url: wav, firstFrame: done, count: n)
            try fill(buffer, with: data)
            try writer.write(from: buffer)
            done += n
        }
    }

    /// Decodes all of `url` and compares it with the WAV's frames: the same count and the same bytes.
    private static func verify(_ url: URL, against wav: URL, frames: Int) throws {
        let file = try openForReading(url)
        guard file.length == AVAudioFramePosition(frames) else { throw SegmentCodecError.mismatch }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(chunkFrames))
        else { throw SegmentCodecError.failed("buffer") }
        var done = 0
        while done < frames {
            let n = Swift.min(chunkFrames, frames - done)
            try file.read(into: buffer, frameCount: AVAudioFrameCount(n))
            guard Int(buffer.frameLength) == n else { throw SegmentCodecError.mismatch }
            let expected = try WAVFrameReader.read(url: wav, firstFrame: done, count: n)
            guard bytes(of: buffer) == expected else { throw SegmentCodecError.mismatch }
            done += n
        }
    }

    /// Copies little-endian Int16 PCM into `buffer` and sets its length.
    private static func fill(_ buffer: AVAudioPCMBuffer, with data: Data) throws {
        let frames = data.count / 2
        guard frames <= Int(buffer.frameCapacity), let channel = buffer.int16ChannelData?[0] else {
            throw SegmentCodecError.failed("buffer")
        }
        data.withUnsafeBytes { raw in
            for i in 0 ..< frames {
                channel[i] = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: 2 * i, as: Int16.self))
            }
        }
        buffer.frameLength = AVAudioFrameCount(frames)
    }

    /// The buffer's frames as little-endian Int16 bytes (the WAV's layout).
    private static func bytes(of buffer: AVAudioPCMBuffer) -> Data {
        let frames = Int(buffer.frameLength)
        guard frames > 0, let channel = buffer.int16ChannelData?[0] else { return Data() }
        var out = Data(count: 2 * frames)
        out.withUnsafeMutableBytes { raw in
            for i in 0 ..< frames {
                raw.storeBytes(of: channel[i].littleEndian, toByteOffset: 2 * i, as: Int16.self)
            }
        }
        return out
    }
}
