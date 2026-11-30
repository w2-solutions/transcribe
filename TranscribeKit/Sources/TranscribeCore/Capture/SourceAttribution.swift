import Foundation

/// The constants of `SourceAttribution` (Mac audio, 2026-11-26; the voiced gate 2026-11-30, issue #33). The first set
/// was chosen before any real call was recorded. Two real calls through built-in speakers (24 and 34 min, 2026-11-30)
/// showed the ungated share of a far side heard only on Mac audio at 0.75 and 0.80 (the pauses inside its clean spans
/// counted against it), which led to the voiced gate. Its constants, the speaker-echo hangover and the voiced-share
/// guard come from simulation only (synthetic audio and simulated echo through built-in speakers). Tune them from
/// the matching log (`systemShare` in each speaker's trace and the policy block) and the `attribution` log lines, never
/// per person.
public struct SourceAttributionPolicy: Sendable, Equatable, Codable {
    /// Length of one level frame.
    public var frameSeconds: Double = 0.020
    /// A frame at or below this level (dBFS) is silence, on the system stream and on the mix.
    public var silenceFloorDB: Float = -55
    /// The reference level is this percentile of the frames above the silence floor: of the system stem for the far
    /// side's speech level, and of the mix inside one speaker's clean spans for that speaker's voiced reference.
    public var referencePercentile: Double = 0.90
    /// A frame is system speech when it is no more than this many dB below the reference (and above the floor), so
    /// line noise from the far side is not counted as speech.
    public var relativeFloorDB: Float = 20
    /// A frame of a speaker's clean spans is voiced (the speaker is sounding, not a pause or a quiet consonant) when
    /// its level on the mix is above the floor and no more than this many dB below the speaker's voiced reference.
    /// Only voiced frames count in the share. Relative to the speaker's own level, so a far side much quieter or louder
    /// than the room still has voiced frames.
    public var voicedRelativeFloorDB: Float = 20
    /// Fewer voiced frames than this (1 s): too little sounding speech to say which stream it was on, so mixed.
    public var minVoicedFrames = 50
    /// Gated share only: a voiced frame also counts as system speech when the system stem was system speech in any of
    /// the frames up to this long before it (5 frames). Through the Mac's own speakers the microphone's echo keeps the
    /// mix loud for a few frames after each of the far side's words ends on the stem. In simulation (six voice pairs,
    /// synthetic speech) the far side's worst realistic share was 0.806 with no hangover, 0.971 with 0.1 s (0.945 with
    /// the echo 6 dB under the stem, 0.907 with it louder than the stem) and 0.999 with 0.2 s; but 0.2 s also lent the
    /// room the start of its words after far-side backchannels every 3 s (worst near share 0.29, against 0.23 with
    /// 0.1 s and 0.18 with none). Assumes an effective echo delay of about 100 ms or less.
    public var systemHangoverSeconds: Double = 0.1
    /// Gated share only: fewer voiced frames than this share of the covered frames makes the speaker mixed. A quiet
    /// voice whose cluster holds a little loud bleed of another voice takes its voiced reference from the bleed and
    /// gates its own voice out, so its share would be the bleed's (a confident wrong label). In simulation it removed
    /// every such label up to 30% bleed (it stops protecting at about 45%), and no honest speaker fell under it (lowest
    /// 0.48, typical 0.62–0.83).
    public var minVoicedShare: Double = 0.4
    /// Fewer frames than this above the floor: the system stream is silent and every speaker is on the microphone.
    public var minActiveFrames = 100
    /// A speaker whose clean speech is at least this share system speech was heard through Mac audio...
    public var systemShareMin: Float = 0.80
    /// ...and at most this share, on the microphone. Anything between is mixed.
    public var micShareMax: Float = 0.20
    /// Under this much clean speech a speaker is mixed: too little to say which stream it was on.
    public var minCleanSeconds: Double = 3.0
    /// A stem covering less than this share of a speaker's clean speech frames (a truncated stem) makes it mixed.
    public var minStemCoverage: Double = 0.5

    public init() {}
    public static let `default` = SourceAttributionPolicy()
}

/// Which stream each speaker of a recording that captured the microphone and Mac audio was heard on (decision D1),
/// from the level of the system stem over the speaker's voiced clean speech. Pure: it never reads a file except
/// through `levels(ofWAV:)`. Echo of the far side picked up by the microphone does not matter: only the system stem
/// decides whether a frame is system speech; the mix (`<id>.wav`, same rate, length and timeline as the stems) only
/// decides which frames the speaker is sounding in.
///
/// 1. The system stem and the mix are cut into the same 20 ms frames; each frame's RMS level in dBFS.
/// 2. `reference` = the 90th percentile of the system stem's frames above −55 dBFS. With fewer than 100 such frames
///    the stream is silent, and every speaker is `mic`.
/// 3. A frame is system speech when its system level is at least `max(−55, reference − 20)`.
/// 4. A speaker's span frames are the frames whose centre lies in one of its clean spans (each counted once).
/// 5. The speaker's `voicedReference` = the 90th percentile of its span frames' mix levels above −55 dBFS. A span frame
///    the system stem covers is voiced when its mix level is above −55 and at least `voicedReference − 20`: pauses
///    between words and quiet consonants fall out, which on two real calls had held a far side's share at 0.75–0.80.
/// 6. A voiced frame is system speech when the system stem was system speech in it or in any frame up to 0.1 s before
///    it (the hangover, for the microphone's echo of the far side through the Mac's own speakers).
/// 7. `share` = system-speech frames among the voiced frames ÷ voiced frames. `share ≥ 0.80` → `system`,
///    `share ≤ 0.20` → `mic`, otherwise `mixed`. Also `mixed`, in this order: when the stem covers under half of the
///    span frames, under 3.0 s of clean speech, under 50 voiced frames (1 s), or voiced frames under 0.4 of the covered
///    frames (a quiet voice gated out by louder bleed in its cluster).
/// 8. Without the mix's levels (unreadable, or another frame length) the share falls back to the ungated rule used
///    before 2026-11-30, with no hangover and no voiced guards: system-speech frames ÷ every covered span frame
///    (`Result.gated` false).
public enum SourceAttribution {
    /// The level of every frame of a stream, in dBFS (silence is −200).
    public struct Levels: Sendable, Equatable {
        public var frameSeconds: Double
        public var dbfs: [Float]
        public init(frameSeconds: Double, dbfs: [Float]) { self.frameSeconds = frameSeconds; self.dbfs = dbfs }
        public var duration: Double { Double(dbfs.count) * frameSeconds }
    }

    /// What the stream as a whole says, before any speaker.
    public struct Analysis: Sendable, Equatable {
        /// Frames above the silence floor.
        public var activeFrames: Int
        /// Fewer active frames than `minActiveFrames`: every speaker is on the microphone.
        public var silent: Bool
        /// The reference level (dBFS); nil when silent.
        public var reference: Float?
        /// The system-speech threshold (dBFS); nil when silent.
        public var threshold: Float?
        /// For each frame, the index of the latest frame at or before it whose level is at or above `threshold`, or
        /// −1: one pass over the stem, shared by every speaker's hangover. Empty when silent.
        public var lastSystemSpeech: [Int32] = []
    }

    /// Why a speaker got its source, for the log only (never stored or synced).
    public enum Reason: String, Sendable, Codable, Equatable {
        case silentStream, truncatedStem, shortSpeech, share
        /// Fewer voiced frames on the mix than `minVoicedFrames` (2026-11-30).
        case fewVoicedFrames
        /// Voiced frames under `minVoicedShare` of the covered frames (2026-11-30).
        case sparseVoiced
    }

    public struct Result: Sendable, Equatable {
        public var source: SpeakerSource
        /// System-speech frames ÷ voiced frames (gated), or ÷ covered span frames (ungated, without the mix); nil when
        /// the stream is silent or nothing is counted.
        public var share: Float?
        public var cleanSeconds: Double
        public var reason: Reason
        /// Frames whose centre lies in one of the clean spans, each counted once (0 for a silent stream).
        public var spanFrames = 0
        /// Of the span frames, those the system stem covers.
        public var coveredFrames = 0
        /// The frames the share counts over: covered frames voiced on the mix, or every covered frame when ungated.
        public var voicedFrames = 0
        /// Of the voiced frames, those that are system speech (with the hangover when gated).
        public var systemFrames = 0
        /// Whether the mix gated the share; false without the mix's levels (the ungated rule of before 2026-11-30).
        public var gated = false
        /// The speaker's voiced reference and threshold on the mix (dBFS); nil when ungated or nothing is above the floor.
        public var voicedReference: Float?
        public var voicedThreshold: Float?

        public init(source: SpeakerSource, share: Float?, cleanSeconds: Double, reason: Reason) {
            self.source = source; self.share = share; self.cleanSeconds = cleanSeconds; self.reason = reason
        }

        /// Voiced frames ÷ covered frames (1 when ungated, where every covered frame counts); nil when nothing is covered.
        public var voicedShare: Double? {
            coveredFrames > 0 ? Double(voicedFrames) / Double(coveredFrames) : nil
        }
    }

    static let silenceDB: Float = -200

    // MARK: Levels

    /// Frame levels of mono samples (any channel count would have been mixed down by the caller).
    public static func levels(samples: [Float], sampleRate: Int, policy: SourceAttributionPolicy = .default) -> Levels {
        let frame = Swift.max(1, Int((policy.frameSeconds * Double(sampleRate)).rounded()))
        var out: [Float] = []
        out.reserveCapacity(samples.count / frame + 1)
        var i = 0
        while i < samples.count {
            let end = Swift.min(samples.count, i + frame)
            var sum: Double = 0
            for k in i..<end { sum += Double(samples[k]) * Double(samples[k]) }
            out.append(dbfs(meanSquare: sum / Double(end - i)))
            i = end
        }
        return Levels(frameSeconds: Double(frame) / Double(sampleRate), dbfs: out)
    }

    /// Frame levels of a 16-bit PCM WAV (the stems are 16 kHz mono), streamed in chunks; with several channels the
    /// first channel is read.
    public static func levels(ofWAV url: URL, policy: SourceAttributionPolicy = .default) throws -> Levels {
        let info = try WAVHeaderInfo.read(url)
        let frame = Swift.max(1, Int((policy.frameSeconds * Double(info.sampleRate)).rounded()))
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(info.dataOffset))
        var out: [Float] = []
        out.reserveCapacity(info.frameCount / frame + 1)
        var sum: Double = 0, count = 0
        var remaining = info.frameCount
        let chunkFrames = frame * 512
        while remaining > 0 {
            let want = Swift.min(chunkFrames, remaining)
            guard let data = try handle.read(upToCount: want * info.blockAlign), !data.isEmpty else { break }
            let got = data.count / info.blockAlign
            data.withUnsafeBytes { raw in
                for f in 0..<got {
                    let o = f * info.blockAlign
                    let v = Double(Int16(bitPattern: UInt16(raw[o]) | UInt16(raw[o + 1]) << 8)) / 32768
                    sum += v * v
                    count += 1
                    if count == frame {
                        out.append(dbfs(meanSquare: sum / Double(count)))
                        sum = 0; count = 0
                    }
                }
            }
            remaining -= got
            if got < want { break }
        }
        if count > 0 { out.append(dbfs(meanSquare: sum / Double(count))) }
        return Levels(frameSeconds: Double(frame) / Double(info.sampleRate), dbfs: out)
    }

    static func dbfs(meanSquare: Double) -> Float {
        guard meanSquare > 0 else { return silenceDB }
        return Swift.max(silenceDB, Float(10 * log10(meanSquare)))
    }

    // MARK: Analysis

    public static func analyse(_ levels: Levels, policy: SourceAttributionPolicy = .default) -> Analysis {
        let active = levels.dbfs.filter { $0 > policy.silenceFloorDB }.sorted()
        guard active.count >= Swift.max(1, policy.minActiveFrames) else {
            return Analysis(activeFrames: active.count, silent: true, reference: nil, threshold: nil)
        }
        let reference = percentile(active, policy.referencePercentile)
        let threshold = Swift.max(policy.silenceFloorDB, reference - policy.relativeFloorDB)
        var last = [Int32](repeating: -1, count: levels.dbfs.count)
        var latest: Int32 = -1
        for (i, db) in levels.dbfs.enumerated() {
            if db >= threshold { latest = Int32(i) }
            last[i] = latest
        }
        return Analysis(activeFrames: active.count, silent: false, reference: reference, threshold: threshold,
                        lastSystemSpeech: last)
    }

    /// The `p` percentile of ascending, non-empty levels (the lower of the two neighbours).
    static func percentile(_ ascending: [Float], _ p: Double) -> Float {
        let q = Swift.min(1, Swift.max(0, p))
        return ascending[Int((Double(ascending.count - 1) * q).rounded(.down))]
    }

    /// The frames whose centre lies in one of the spans (`[start, end)`), each once, ascending.
    static func spanFrames(_ spans: [TimeRange], frameSeconds f: Double) -> [Int] {
        var seen = Set<Int>()
        for span in spans where span.duration > 0 {
            var i = Swift.max(0, Int((span.start / f - 0.5).rounded(.up)))
            while (Double(i) + 0.5) * f < span.end {
                if (Double(i) + 0.5) * f >= span.start { seen.insert(i) }
                i += 1
            }
        }
        return seen.sorted()
    }

    /// Whether the mix's levels can gate the system stem's: the same frame length (the same sample rate).
    public static func canGate(_ levels: Levels, with mix: Levels?) -> Bool {
        guard let mix else { return false }
        return abs(mix.frameSeconds - levels.frameSeconds) < 1e-9
    }

    // MARK: Attribution

    /// The source of one speaker from its clean spans. `mix` is the recording's own levels (`<id>.wav`, the same
    /// frames as the stem): only the frames where the speaker is sounding on it count. Without it (or with another
    /// frame length) every covered frame counts, as before 2026-11-30.
    public static func attribute(spans: [TimeRange], levels: Levels, analysis: Analysis, mix: Levels? = nil,
                                 policy: SourceAttributionPolicy = .default) -> Result {
        let clean = spans.reduce(0) { $0 + $1.duration }
        guard !analysis.silent, let threshold = analysis.threshold else {
            return Result(source: .mic, share: nil, cleanSeconds: clean, reason: .silentStream)
        }
        let frames = spanFrames(spans, frameSeconds: levels.frameSeconds)
        let covered = frames.filter { $0 < levels.dbfs.count }
        var counted = covered
        var voicedReference: Float?, voicedThreshold: Float?
        let gated = canGate(levels, with: mix)
        if gated, let mix {
            let inMix = frames.filter { $0 < mix.dbfs.count }
            let above = inMix.map { mix.dbfs[$0] }.filter { $0 > policy.silenceFloorDB }.sorted()
            if above.isEmpty {
                counted = []
            } else {
                // At or below the floor is silence, as on the system stem: the same frames make the reference and can
                // be voiced.
                let reference = percentile(above, policy.referencePercentile)
                let relative = reference - policy.voicedRelativeFloorDB
                voicedReference = reference
                voicedThreshold = Swift.max(policy.silenceFloorDB, relative)
                counted = covered.filter {
                    $0 < mix.dbfs.count && mix.dbfs[$0] > policy.silenceFloorDB && mix.dbfs[$0] >= relative
                }
            }
        }
        // The hangover (gated only): system speech in this frame or in the `hangover` frames before it.
        let hangover = gated ? Swift.max(0, Int((policy.systemHangoverSeconds / levels.frameSeconds).rounded())) : 0
        let shared = analysis.lastSystemSpeech.count == levels.dbfs.count
        func isSystem(_ i: Int) -> Bool {
            if levels.dbfs[i] >= threshold { return true }
            guard hangover > 0 else { return false }
            if shared {
                let last = Int(analysis.lastSystemSpeech[i])
                return last >= 0 && i - last <= hangover
            }
            // An analysis of other levels: look back on this stem.
            var j = i - 1
            while j >= Swift.max(0, i - hangover) {
                if levels.dbfs[j] >= threshold { return true }
                j -= 1
            }
            return false
        }
        let system = counted.reduce(0) { $0 + (isSystem($1) ? 1 : 0) }
        let share: Float? = counted.isEmpty ? nil : Float(system) / Float(counted.count)

        func result(_ source: SpeakerSource, _ reason: Reason) -> Result {
            var r = Result(source: source, share: share, cleanSeconds: clean, reason: reason)
            r.spanFrames = frames.count
            r.coveredFrames = covered.count
            r.voicedFrames = counted.count
            r.systemFrames = system
            r.gated = gated
            r.voicedReference = voicedReference
            r.voicedThreshold = voicedThreshold
            return r
        }
        if frames.isEmpty || Double(covered.count) < policy.minStemCoverage * Double(frames.count) {
            return result(.mixed, .truncatedStem)
        }
        if clean < policy.minCleanSeconds { return result(.mixed, .shortSpeech) }
        if gated && counted.count < Swift.max(1, policy.minVoicedFrames) { return result(.mixed, .fewVoicedFrames) }
        if gated && Double(counted.count) < policy.minVoicedShare * Double(covered.count) {
            return result(.mixed, .sparseVoiced)
        }
        let s = share ?? 0
        return result(s >= policy.systemShareMin ? .system : (s <= policy.micShareMax ? .mic : .mixed), .share)
    }

    /// Every speaker's source from one system stem (and, when given, the recording's mix).
    public static func attribute(speakers: [SpeakerKey: [TimeRange]], levels: Levels, mix: Levels? = nil,
                                 policy: SourceAttributionPolicy = .default) -> [SpeakerKey: Result] {
        let analysis = analyse(levels, policy: policy)
        return speakers.mapValues { attribute(spans: $0, levels: levels, analysis: analysis, mix: mix, policy: policy) }
    }

    /// The share rounded to two places, as traces and the log keep it.
    public static func rounded(_ share: Float?) -> Float? {
        share.map { ($0 * 100).rounded() / 100 }
    }
}
