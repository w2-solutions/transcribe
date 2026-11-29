import Foundation

/// When Keep going saves a part on its own. Keep going holds everything from `keepFrom`; a part is due when the held
/// audio reaches 3 h (`keepPartAudio`), or at the end of the last segment before a gap of an hour or more
/// (`keepPartGap`). Each due part is saved as a recording, after which the controller moves `keepFrom` to its end.
public enum KeepGoingPolicy {
    /// The parts due now, oldest first. Only closed segments count: the open segment's audio is never in a part (its
    /// start still shows a gap before it). The remainder after the last due boundary is not a part; it waits for
    /// more audio, a gap, or Keep going being turned off.
    ///
    /// A 3 h cut can fall inside a segment; it is at a whole frame, so `SpanPlanner.plan` over consecutive parts
    /// copies every frame exactly once.
    public static func dueParts(_ segments: [BufferSegment], keepFrom: Date, open: String?) -> [DateInterval] {
        let sorted = segments.sorted()
        let closed = sorted.filter { $0.frames > 0 && $0.name != open && $0.end > keepFrom }
        let openStart = sorted.first { $0.name == open }?.start
        let partFrames = Int(AlwaysOnBuffer.keepPartAudio) * AlwaysOnBuffer.sampleRate

        var parts: [DateInterval] = []
        var partStart: Date?
        var held = 0                       // frames in the current part
        var previousEnd: Date?

        func endPart(at end: Date) {
            if let start = partStart, held > 0, end > start { parts.append(DateInterval(start: start, end: end)) }
            partStart = nil
            held = 0
        }

        for s in closed {
            var first = Swift.max(0, SpanPlanner.floorFrame(at: keepFrom, in: s))
            if let previousEnd, SpanPlanner.time(ofFrame: first, in: s) < previousEnd {
                first = Swift.max(first, SpanPlanner.ceilFrame(at: previousEnd, in: s))   // the clock moved back
            }
            guard first < s.frames else { continue }
            let pieceStart = SpanPlanner.time(ofFrame: first, in: s)
            if let previousEnd, pieceStart.timeIntervalSince(previousEnd) >= AlwaysOnBuffer.keepPartGap - 1e-6 {
                endPart(at: previousEnd)
            }
            if partStart == nil { partStart = pieceStart }
            while held + (s.frames - first) >= partFrames {
                let cut = first + (partFrames - held)
                held = partFrames
                let cutTime = SpanPlanner.time(ofFrame: cut, in: s)
                endPart(at: cutTime)
                first = cut
                if first < s.frames { partStart = cutTime }
            }
            if first < s.frames {
                if partStart == nil { partStart = SpanPlanner.time(ofFrame: first, in: s) }
                held += s.frames - first
            }
            previousEnd = Swift.max(previousEnd ?? s.end, s.end)
        }
        // The open segment, when an hour or more after the last closed one, shows the gap already.
        if let openStart, let previousEnd, openStart.timeIntervalSince(previousEnd) >= AlwaysOnBuffer.keepPartGap - 1e-6 {
            endPart(at: previousEnd)
        }
        return parts
    }
}
