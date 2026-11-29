import Foundation

public enum BufferRecorderError: Error, Sendable, Equatable {
    /// A header flush found less than `AlwaysOnBuffer.hardFloorBytes` free; the open segment was closed first.
    case lowStorage
}

/// The always-on buffer's writer, as an actor so audio never crosses the main actor. Wraps `SegmentWriter` and, at
/// every header flush, checks free space against the 150 MB hard floor.
///
/// When `ingest` throws (low storage or a write error) the open segment has been closed, and any segments closed
/// earlier in that call are on disk but not returned: the owner rescans the folder (`BufferIndex.scan`).
public actor BufferRecorder {
    public let directory: URL
    private let writer: SegmentWriter
    private let freeBytes: @Sendable (URL) -> Int64?

    public init(directory: URL,
                freeBytes: @escaping @Sendable (URL) -> Int64? = BufferRecorder.volumeFreeBytes,
                makeRun: @escaping @Sendable () -> String = SegmentName.randomRun) {
        self.directory = directory
        self.freeBytes = freeBytes
        self.writer = SegmentWriter(directory: directory, makeRun: makeRun)
    }

    public var openName: String? { writer.openName }
    public var openSegment: BufferSegment? { writer.openSegment }

    /// Writes a chunk; returns the segments it closed.
    public func ingest(_ samples: [Float], hostSeconds: Double?, wallNow: Date) throws -> [BufferSegment] {
        let flushesBefore = writer.flushCount
        let closed: [BufferSegment]
        do {
            closed = try writer.ingest(samples, hostSeconds: hostSeconds, wallNow: wallNow)
        } catch {
            _ = try? writer.close()
            throw error
        }
        if writer.flushCount != flushesBefore, let free = freeBytes(directory), free < AlwaysOnBuffer.hardFloorBytes {
            _ = try? writer.close()
            throw BufferRecorderError.lowStorage
        }
        return closed
    }

    /// Closes the open segment; the next chunk starts a new run.
    @discardableResult public func breakRun() throws -> BufferSegment? { try writer.breakRun() }

    /// Closes the open segment now so a save can read it (the same as `breakRun`).
    @discardableResult public func roll() throws -> BufferSegment? { try writer.breakRun() }

    @discardableResult public func close() throws -> BufferSegment? { try writer.close() }

    /// Free space for important usage on the volume holding `url` (falling back to plain available capacity).
    public static let volumeFreeBytes: @Sendable (URL) -> Int64? = { url in
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                       .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }
}
