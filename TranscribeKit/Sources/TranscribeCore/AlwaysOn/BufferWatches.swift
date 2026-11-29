import Foundation

/// When a chunk of always-on audio cannot continue the current run, so a new run (a new file) must start.
public enum RunBreak {
    /// Host times further apart than this from where the run should be (a restart in place) break the run.
    public static let hostTolerance: TimeInterval = 0.25
    /// Wall time this far past where the run should end (a silent suspension, a Mac sleep with no notice) breaks it.
    public static let wallTolerance: TimeInterval = 2.0
    /// Wall time this far behind where the run should be (the clock was set back) breaks it, so the next run takes the
    /// corrected time. Far above the drift between the sample clock and the wall clock, and well under
    /// `AlwaysOnBuffer.futureTolerance`, so a live run's segments never read as future-dated and are never pruned as
    /// they close.
    public static let wallBehindTolerance: TimeInterval = 150

    /// - Parameters:
    ///   - expectedHost: host seconds where this chunk should begin (the last chunk's host time plus its length).
    ///   - chunkHost: this chunk's host seconds (of its first sample).
    ///   - expectedEnd: wall time where the run ends so far.
    ///   - wallNow: wall time the chunk arrived (just after its last sample).
    ///   - chunkSeconds: the chunk's length.
    /// A wall clock behind the run breaks it only past `wallBehindTolerance` (the clock moved back).
    public static func isBreak(expectedHost: Double?, chunkHost: Double?, expectedEnd: Date, wallNow: Date,
                               chunkSeconds: Double) -> Bool {
        if let expectedHost, let chunkHost, abs(chunkHost - expectedHost) > hostTolerance { return true }
        let ahead = wallNow.timeIntervalSince(expectedEnd) - chunkSeconds
        return ahead > wallTolerance || ahead < -wallBehindTolerance
    }
}

/// No audio for 3 s while capture should be running.
public struct StallWatch: Sendable, Equatable {
    public static let limit: TimeInterval = 3
    public private(set) var lastChunk: Date?

    public init(lastChunk: Date? = nil) { self.lastChunk = lastChunk }

    /// Audio arrived (also call it when capture starts, so a start that never delivers is caught).
    public mutating func chunk(at time: Date) { lastChunk = time }

    /// Forget the last chunk (capture paused or stopped).
    public mutating func reset() { lastChunk = nil }

    /// True when running and the last chunk is more than 3 s old. Nothing seen yet is not a stall.
    public func stalled(now: Date, running: Bool) -> Bool {
        guard running, let lastChunk else { return false }
        return now.timeIntervalSince(lastChunk) > StallWatch.limit
    }
}

/// 10 s of samples that are exactly zero (a closed lid, a hardware microphone switch). Counts samples, so it does not
/// depend on when chunks arrive.
public struct SilenceWatch: Sendable, Equatable {
    public static let limitFrames = 10 * AlwaysOnBuffer.sampleRate
    /// Exact zeros since the last non-zero sample.
    public private(set) var zeroFrames = 0
    /// Wall time the current run of zeros began, when known.
    public private(set) var silentSince: Date?
    private var fired = false

    public init() {}

    /// Feed a chunk that arrived at `at` (just after its last sample). True once, when the zeros reach 10 s; a
    /// non-zero sample starts the count again and allows it to fire again.
    public mutating func ingest(_ samples: [Float], at: Date) -> Bool {
        guard !samples.isEmpty else { return false }
        let chunkStart = at.addingTimeInterval(-AlwaysOnBuffer.seconds(samples.count))
        var fire = false
        if let lastNonZero = samples.lastIndex(where: { $0 != 0 }) {
            // Sound is back: zeros that ended inside this chunk never fire.
            fired = false
            zeroFrames = samples.count - 1 - lastNonZero
            silentSince = zeroFrames > 0 ? chunkStart.addingTimeInterval(AlwaysOnBuffer.seconds(lastNonZero + 1)) : nil
        } else {
            if zeroFrames == 0 { silentSince = chunkStart }
            zeroFrames += samples.count
        }
        if !fired, zeroFrames >= SilenceWatch.limitFrames {
            fired = true
            fire = true
        }
        return fire
    }

    public mutating func reset() {
        zeroFrames = 0; silentSince = nil; fired = false
    }
}
