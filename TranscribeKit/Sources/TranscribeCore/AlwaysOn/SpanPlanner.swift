import Foundation

/// One stretch of one segment that a save copies: frames `firstFrame ..< firstFrame + frameCount` of `name`.
public struct SpanPiece: Sendable, Equatable {
    public var name: String
    public var firstFrame: Int
    public var frameCount: Int
    /// Put `AlwaysOnBuffer.joinFrames` of silence before this piece (it starts a second or more after the last one).
    public var joinBefore: Bool

    public init(name: String, firstFrame: Int, frameCount: Int, joinBefore: Bool) {
        self.name = name; self.firstFrame = firstFrame; self.frameCount = frameCount; self.joinBefore = joinBefore
    }
}

/// What a save writes, worked out from the segments alone.
public struct SpanPlan: Sendable, Equatable {
    public var pieces: [SpanPiece]
    /// Audio copied from the buffer (joins not counted).
    public var audioSeconds: TimeInterval
    /// Wall time inside the span that has no audio (gaps between pieces), never negative.
    public var missedSeconds: TimeInterval
    /// Wall time of the first kept sample.
    public var wallStart: Date
    /// Wall time just after the last kept sample.
    public var wallEnd: Date
    /// Size of the WAV the plan makes: 44 + 2 × (frames + joins × 8000).
    public var byteCount: Int

    public var joinCount: Int { pieces.filter(\.joinBefore).count }
    public var audioFrames: Int { pieces.reduce(0) { $0 + $1.frameCount } }
}

public enum SpanPlanner {
    /// The end a save counts back from: now, or the newest segment's end when that is later (a frozen or lagging clock).
    public static func anchor(_ segments: [BufferSegment], now: Date) -> Date {
        let newest = segments.filter { $0.frames > 0 }.map(\.end).max()
        guard let newest, newest > now else { return now }
        return newest
    }

    /// The pieces of `segments` inside `[from, to]`, cut at whole frames, in order. A piece that starts before the
    /// previous one ends (the clock moved back) has its head trimmed to that end, and is dropped if nothing is left.
    /// Nil when it holds less than `minSaveAudio` of audio.
    public static func plan(_ segments: [BufferSegment], from: Date, to: Date) -> SpanPlan? {
        let built = build(segments, from: from, to: to)
        guard let first = built.first, let wallEnd = built.wallEnd else { return nil }
        let frames = built.pieces.reduce(0) { $0 + $1.frameCount }
        let audio = AlwaysOnBuffer.seconds(frames)
        guard audio + 1e-9 >= AlwaysOnBuffer.minSaveAudio else { return nil }
        let joins = built.pieces.filter(\.joinBefore).count
        return SpanPlan(pieces: built.pieces, audioSeconds: audio,
                        missedSeconds: Swift.max(0, wallEnd.timeIntervalSince(first) - audio),
                        wallStart: first, wallEnd: wallEnd,
                        byteCount: AlwaysOnBuffer.headerBytes + 2 * (frames + joins * AlwaysOnBuffer.joinFrames))
    }

    /// Audio inside `[from, to]`, overlaps counted once (no minimum).
    public static func audioSeconds(_ segments: [BufferSegment], from: Date, to: Date) -> TimeInterval {
        AlwaysOnBuffer.seconds(build(segments, from: from, to: to).pieces.reduce(0) { $0 + $1.frameCount })
    }

    /// `[from, to]` cut into consecutive parts of at most `maxAudio` of audio each (a span over 3 h is saved as several
    /// recordings, like Keep going's parts). Each cut is at a whole frame, at the wall time of the first frame of the
    /// next part, so `plan` over the parts copies every frame of `plan(from, to)` exactly once. One part when the span
    /// holds `maxAudio` or less (also when it holds no audio, so its save reports nothing to save); none when `to` is
    /// not after `from`. The last part can hold under `minSaveAudio`.
    public static func parts(_ segments: [BufferSegment], from: Date, to: Date,
                             maxAudio: TimeInterval = AlwaysOnBuffer.keepPartAudio) -> [DateInterval] {
        guard to > from else { return [] }
        let partFrames = Int((maxAudio * Double(AlwaysOnBuffer.sampleRate)).rounded())
        guard partFrames > 0 else { return [DateInterval(start: from, end: to)] }
        let byName = Dictionary(segments.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var cuts: [Date] = []
        var held = 0
        for piece in build(segments, from: from, to: to).pieces {
            guard let s = byName[piece.name] else { continue }
            var first = piece.firstFrame
            let end = piece.firstFrame + piece.frameCount
            while held + (end - first) > partFrames {
                let cut = first + (partFrames - held)
                cuts.append(time(ofFrame: cut, in: s))
                held = 0
                first = cut
            }
            held += end - first
        }
        let bounds = [from] + cuts + [to]
        return zip(bounds, bounds.dropFirst()).compactMap { start, end in
            end > start ? DateInterval(start: start, end: end) : nil
        }
    }

    /// The frame of `segment` at wall time `t`, rounded down (a hair of tolerance absorbs Date's rounding).
    public static func floorFrame(at t: Date, in segment: BufferSegment) -> Int {
        Int((t.timeIntervalSince(segment.start) * Double(AlwaysOnBuffer.sampleRate) + 0.01).rounded(.down))
    }

    /// The frame of `segment` at wall time `t`, rounded up (a hair of tolerance absorbs Date's rounding).
    public static func ceilFrame(at t: Date, in segment: BufferSegment) -> Int {
        Int((t.timeIntervalSince(segment.start) * Double(AlwaysOnBuffer.sampleRate) - 0.01).rounded(.up))
    }

    /// Wall time of `frame` in `segment`.
    public static func time(ofFrame frame: Int, in segment: BufferSegment) -> Date {
        segment.start.addingTimeInterval(AlwaysOnBuffer.seconds(frame))
    }

    struct Built {
        var pieces: [SpanPiece] = []
        var first: Date?
        var wallEnd: Date?
    }

    static func build(_ segments: [BufferSegment], from: Date, to: Date) -> Built {
        var out = Built()
        guard to > from else { return out }
        for s in segments.sorted() where s.frames > 0 && s.end > from && s.start < to {
            var first = Swift.max(0, floorFrame(at: from, in: s))
            let last = Swift.min(s.frames, floorFrame(at: to, in: s))
            if let previousEnd = out.wallEnd, time(ofFrame: first, in: s) < previousEnd {
                first = Swift.max(first, ceilFrame(at: previousEnd, in: s))
            }
            guard last > first else { continue }
            let pieceStart = time(ofFrame: first, in: s), pieceEnd = time(ofFrame: last, in: s)
            var join = false
            if let previousEnd = out.wallEnd {
                join = pieceStart.timeIntervalSince(previousEnd) >= AlwaysOnBuffer.joinGapThreshold - 1e-6
            } else {
                out.first = pieceStart
            }
            out.pieces.append(SpanPiece(name: s.name, firstFrame: first, frameCount: last - first, joinBefore: join))
            out.wallEnd = Swift.max(out.wallEnd ?? pieceEnd, pieceEnd)
        }
        return out
    }
}

/// A save the user can choose.
public enum SaveChoice: Sendable, Equatable, Hashable {
    /// The last N minutes (5, 15 or 60).
    case last(minutes: Int)
    /// Everything buffered: N is the reach rounded up to whole minutes (under 60 with the hour's window; with a longer
    /// window it can be more).
    case all(minutes: Int)
    /// A span the user chose inside what is kept (the Mac's Choose Span…).
    case span(from: Date, to: Date)

    /// The minutes the choice names; a span's length rounded up to whole minutes.
    public var minutes: Int {
        switch self {
        case .last(let m), .all(let m): m
        case .span(let from, let to): Swift.max(0, Int((to.timeIntervalSince(from) / 60 - 1e-9).rounded(.up)))
        }
    }
}

public enum SaveChoices {
    /// The save buttons for the buffer as it is now. reach = anchor − the oldest start among segments that end inside
    /// the window (the last hour, or the Mac's "Keep sound for"); heard = audio in that window.
    /// - heard under 3 s → none ("Nothing to save yet");
    /// - reach under 5 min → All N min;
    /// - under 15 min → 5, All N;
    /// - under 60 min → 5, 15, All N;
    /// - otherwise → 5, 15, Last hour; with a window over an hour and a reach over 60 min, All N as well (N over 60).
    public static func resolve(_ segments: [BufferSegment], now: Date,
                               window: TimeInterval = AlwaysOnBuffer.window) -> [SaveChoice] {
        let anchor = SpanPlanner.anchor(segments, now: now)
        let windowStart = anchor.addingTimeInterval(-window)
        let heard = SpanPlanner.audioSeconds(segments, from: windowStart, to: anchor)
        guard heard + 1e-9 >= AlwaysOnBuffer.minSaveAudio else { return [] }
        let inWindow = segments.filter { $0.frames > 0 && $0.end > windowStart }
        guard let oldest = inWindow.map(\.start).min() else { return [] }
        let reach = anchor.timeIntervalSince(oldest)
        let minutes = Swift.max(1, Int((reach / 60 - 1e-9).rounded(.up)))
        let all = SaveChoice.all(minutes: minutes)
        switch reach {
        case ..<300: return [all]
        case ..<900: return [.last(minutes: 5), all]
        case ..<3600: return [.last(minutes: 5), .last(minutes: 15), all]
        default:
            let hour: [SaveChoice] = [.last(minutes: 5), .last(minutes: 15), .last(minutes: 60)]
            return window > AlwaysOnBuffer.window && minutes > 60 ? hour + [all] : hour
        }
    }

    /// The span a choice saves: the last N minutes up to the anchor, never more than the window. All saves the whole
    /// window, so the plan starts at the oldest sound still in it: its minutes are the label's, worked out when the
    /// buttons were drawn, and the reach has grown since (counting back that many minutes would leave out the oldest
    /// seconds of "All"). A span is saved as chosen.
    public static func window(for choice: SaveChoice, anchor: Date,
                              window: TimeInterval = AlwaysOnBuffer.window) -> (from: Date, to: Date) {
        let seconds: TimeInterval
        switch choice {
        case .last(let minutes): seconds = Swift.min(Double(minutes) * 60, window)
        case .all: seconds = window
        case .span(let from, let to): return (from, to)
        }
        return (anchor.addingTimeInterval(-seconds), anchor)
    }

    /// Wall time of what the user chose that always-on was not listening for, for the toast: the plan's own gaps, plus
    /// any time with no sound after its last sample (a save during a recording, or while paused), and for the last N
    /// minutes (or a chosen span) any time before its first sample too. All starts at the oldest sound by definition, so
    /// nothing before it counts.
    public static func missedSeconds(_ plan: SpanPlan, choice: SaveChoice, window: (from: Date, to: Date)) -> TimeInterval {
        let trailing = Swift.max(0, window.to.timeIntervalSince(plan.wallEnd))
        switch choice {
        case .last, .span:
            return plan.missedSeconds + Swift.max(0, plan.wallStart.timeIntervalSince(window.from)) + trailing
        case .all: return plan.missedSeconds + trailing
        }
    }
}
