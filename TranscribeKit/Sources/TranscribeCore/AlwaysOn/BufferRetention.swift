import Foundation

/// Which buffer segments to delete, by wall clock. Each segment is judged on its own, so the answer never depends on
/// the order of the input.
public enum BufferRetention {
    /// Names to delete, in segment order. Rules, first match wins:
    /// 1. the open segment, or a pinned one (a save is reading it) → keep;
    /// 2. no frames → delete;
    /// 3. held by Keep going (`keepFrom` set and the segment ends after it) → keep;
    /// 4. starts more than `futureTolerance` past now (the clock went back) → delete;
    /// 5. ended at or before now − `window` → delete;
    /// 6. otherwise keep.
    public static func deletions(_ segments: [BufferSegment], now: Date, keepFrom: Date?, open: String?,
                                 pinned: Set<String>) -> [String] {
        let future = now.addingTimeInterval(AlwaysOnBuffer.futureTolerance)
        let horizon = now.addingTimeInterval(-AlwaysOnBuffer.window)
        return segments.sorted().filter { s in
            if s.name == open || pinned.contains(s.name) { return false }
            if s.frames <= 0 { return true }
            if let keepFrom, s.end > keepFrom { return false }
            if s.start > future { return true }
            return s.end <= horizon
        }.map(\.name)
    }
}
