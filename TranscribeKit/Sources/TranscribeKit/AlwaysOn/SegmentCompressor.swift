import Foundation
import os
import TranscribeCore

/// Compresses the always-on buffer's closed WAV segments to Apple Lossless (Mac), as an actor so the work never runs on
/// the main actor. Each `ao1_…wav` becomes `ao2_<start>_<run>_<seq>_<frames>.m4a` (`SegmentName.compressedName`); the
/// WAV is deleted only once the codec has written and checked the compressed file, so a failure or a crash loses
/// nothing (the WAV stays and is tried again on the next call). Safe to call repeatedly and after a crash: a WAV whose
/// compressed copy already exists (a crash between the rename and the delete) is just deleted, since a compressed
/// name is only ever given to a checked file.
///
/// A save that planned a WAV which is compressed meanwhile still reads it: `SpanWriter` falls back to the compressed
/// copy with the same start, run and seq.
public actor SegmentCompressor {
    public let directory: URL
    private let codec: any SegmentCodec

    static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "alwaysOn")

    public init(directory: URL, codec: any SegmentCodec) {
        self.directory = directory
        self.codec = codec
    }

    /// Compresses every closed WAV segment with audio, leaving out the open one and pinned ones (a save is reading
    /// them). Returns the compressed names now in place of a WAV, oldest first. A segment that fails stays a WAV.
    @discardableResult
    public func compressClosed(except open: String?, pinned: Set<String>) -> [String] {
        let fm = FileManager.default
        var done: [String] = []
        var failed = 0
        for s in BufferIndex.scan(directory).segments
        where !s.isCompressed && s.frames > 0 && s.name != open && !pinned.contains(s.name) {
            let wav = directory.appendingPathComponent(s.name)
            let name = SegmentName.compressedName(for: s)
            let target = directory.appendingPathComponent(name)
            if !fm.fileExists(atPath: target.path) {
                do {
                    try codec.compress(wav, to: target)
                } catch {
                    failed += 1
                    Self.log.error("segment compression failed: \(String(describing: error), privacy: .public)")
                    continue
                }
            }
            // A WAV pruned while it was compressed leaves its compressed copy: the next prune deletes that by date.
            try? fm.removeItem(at: wav)
            done.append(name)
        }
        if !done.isEmpty || failed > 0 {
            Self.log.info("compressed \(done.count, privacy: .public) segments, \(failed, privacy: .public) failed")
        }
        return done
    }
}
