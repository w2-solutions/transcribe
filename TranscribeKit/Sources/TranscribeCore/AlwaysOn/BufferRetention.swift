import Foundation

/// Which buffer segments to delete, by wall clock. Each segment is judged on its own, so the answer never depends on
/// the order of the input.
public enum BufferRetention {
    /// Names to delete, in segment order. Rules, first match wins:
    /// 1. the open segment, or a pinned one (a save is reading it) → keep;
    /// 2. no frames → delete;
    /// 3. held by Keep going (`keepFrom` set and the segment ends after it) → keep;
    /// 4. starts more than `futureTolerance` past now (the clock went back) → delete;
    /// 5. ended at or before now − `window` (an hour, or the Mac's "Keep sound for") → delete;
    /// 6. otherwise keep.
    public static func deletions(_ segments: [BufferSegment], now: Date, keepFrom: Date?, open: String?,
                                 pinned: Set<String>, window: TimeInterval = AlwaysOnBuffer.window) -> [String] {
        let future = now.addingTimeInterval(AlwaysOnBuffer.futureTolerance)
        let horizon = now.addingTimeInterval(-window)
        return segments.sorted().filter { s in
            if s.name == open || pinned.contains(s.name) { return false }
            if s.frames <= 0 { return true }
            if let keepFrom, s.end > keepFrom { return false }
            if s.start > future { return true }
            return s.end <= horizon
        }.map(\.name)
    }

    /// The size cap, after `deletions`: names to delete early, oldest first (segment order), while the buffer's
    /// segments together hold more than `AlwaysOnBuffer.maxBufferBytes`, or while `freeBytes` plus what is freed so
    /// far is under `AlwaysOnBuffer.minFreeBytes` (nil free space: the byte cap alone). The open segment, pinned ones
    /// and those Keep going holds (`keepFrom` set and the segment ends after it) are never deleted, though their bytes
    /// count, so the result can leave the buffer above the cap.
    public static func capDeletions(_ segments: [BufferSegment], keepFrom: Date?, open: String?, pinned: Set<String>,
                                    freeBytes: Int64?) -> [String] {
        var total = segments.reduce(Int64(0)) { $0 + Int64($1.bytes) }
        var freed: Int64 = 0
        func over() -> Bool {
            if total > AlwaysOnBuffer.maxBufferBytes { return true }
            if let freeBytes, freeBytes + freed < AlwaysOnBuffer.minFreeBytes { return true }
            return false
        }
        var doomed: [String] = []
        for s in segments.sorted() {
            guard over() else { break }
            if s.name == open || pinned.contains(s.name) { continue }
            if let keepFrom, s.end > keepFrom { continue }
            doomed.append(s.name)
            total -= Int64(s.bytes)
            freed += Int64(s.bytes)
        }
        return doomed
    }
}
