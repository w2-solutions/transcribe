import Foundation
import Testing
@testable import TranscribeCore

/// Which stream each speaker of a Both recording was heard on (`SourceAttribution`, Mac audio, decision D1). Built on
/// hand-made frame levels, so every share is exact; the constants themselves are untested on real calls.
@Suite("Mac audio: source attribution")
struct SourceAttributionTests {
    static let f = 0.02
    static let speech: Float = -20, noise: Float = -45, silence: Float = -200

    /// Levels over `seconds`, silent except where `loud` says (ranges in seconds → level).
    static func levels(_ seconds: Double, _ loud: [(TimeRange, Float)], floor: Float = silence) -> SourceAttribution.Levels {
        let n = Int((seconds / f).rounded())
        var db = [Float](repeating: floor, count: n)
        for (range, level) in loud {
            for i in 0..<n where (Double(i) + 0.5) * f >= range.start && (Double(i) + 0.5) * f < range.end { db[i] = level }
        }
        return SourceAttribution.Levels(frameSeconds: f, dbfs: db)
    }

    static func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

    @Test func headphonesPutTheFarSideOnMacAudioAndTheRoomOnTheMicrophone() {
        // The far side speaks 10–20 s; on the system stem nothing else.
        let levels = Self.levels(30, [(Self.r(10, 20), Self.speech)])
        let out = SourceAttribution.attribute(speakers: ["S1": [Self.r(0, 9.5), Self.r(21, 29)], "S2": [Self.r(10, 20)]],
                                              levels: levels)
        #expect(out["S1"]?.source == .mic && out["S1"]?.share == 0 && out["S1"]?.reason == .share)
        #expect(out["S2"]?.source == .system && out["S2"]?.share == 1)
    }

    /// On a loudspeaker the microphone also hears the far side (echo), but only the system stem is read: the far side
    /// is still `system` and the room still `mic`.
    @Test func loudspeakerEchoDoesNotMatter() {
        let levels = Self.levels(30, [(Self.r(10, 20), Self.speech)])
        let analysis = SourceAttribution.analyse(levels)
        #expect(SourceAttribution.attribute(spans: [Self.r(10, 20)], levels: levels, analysis: analysis).source == .system)
        #expect(SourceAttribution.attribute(spans: [Self.r(0, 9)], levels: levels, analysis: analysis).source == .mic)
    }

    /// A noisy line hisses through the whole call 25 dB under the far side's speech: the relative floor (reference −
    /// 20 dB) keeps that hiss from counting as system speech.
    @Test func aNoisyFarLineIsNotSpeech() {
        let levels = Self.levels(30, [(Self.r(10, 20), Self.speech)], floor: Self.speech - 25)
        let analysis = SourceAttribution.analyse(levels)
        #expect(analysis.reference == Self.speech && analysis.threshold == Self.speech - 20)
        let out = SourceAttribution.attribute(speakers: ["room": [Self.r(0, 9)], "far": [Self.r(10, 20)]], levels: levels)
        #expect(out["room"]?.source == .mic && out["far"]?.source == .system)
    }

    @Test func aSilentStreamPutsEveryoneOnTheMicrophone() {
        // 99 frames of sound is under the 100-frame minimum: the stream is silent (no permission, nothing playing).
        let levels = Self.levels(30, [(Self.r(10, 10 + 99 * Self.f), Self.speech)])
        let analysis = SourceAttribution.analyse(levels)
        #expect(analysis.silent && analysis.activeFrames == 99 && analysis.threshold == nil)
        let out = SourceAttribution.attribute(spans: [Self.r(10, 12)], levels: levels, analysis: analysis)
        #expect(out == SourceAttribution.Result(source: .mic, share: nil, cleanSeconds: 2, reason: .silentStream))
        // At 100 it is not.
        let heard = Self.levels(30, [(Self.r(10, 10 + 100 * Self.f), Self.speech)])
        #expect(!SourceAttribution.analyse(heard).silent)
    }

    @Test func underThreeSecondsOfSpeechIsMixed() {
        let levels = Self.levels(30, [(Self.r(10, 20), Self.speech)])
        let analysis = SourceAttribution.analyse(levels)
        let short = SourceAttribution.attribute(spans: [Self.r(10, 12.9)], levels: levels, analysis: analysis)
        #expect(short.source == .mixed && short.reason == .shortSpeech && short.share == 1)
        #expect(SourceAttribution.attribute(spans: [Self.r(10, 13)], levels: levels, analysis: analysis).source == .system)
    }

    @Test func aTruncatedStemIsMixed() {
        // The stem stops at 20 s: a speaker at 18–30 s is covered for 2 of 12 seconds.
        let levels = Self.levels(20, [(Self.r(10, 20), Self.speech)])
        let analysis = SourceAttribution.analyse(levels)
        let cut = SourceAttribution.attribute(spans: [Self.r(18, 30)], levels: levels, analysis: analysis)
        #expect(cut.source == .mixed && cut.reason == .truncatedStem)
        // Covered for exactly half: the share decides, over the covered frames only.
        let half = SourceAttribution.attribute(spans: [Self.r(14, 26)], levels: levels, analysis: analysis)
        #expect(half.reason == .share && half.source == .system && half.share == 1)
    }

    /// 150 frames (3 s) of clean speech, `system` of them loud on the system stem.
    static func share(_ system: Int) -> SourceAttribution.Result {
        let loud = [(r(10, 13), speech), (r(20, 20 + Double(system) * f), speech)]
        let levels = levels(40, loud)
        let span = r(20, 23)
        return SourceAttribution.attribute(spans: [span], levels: levels, analysis: SourceAttribution.analyse(levels))
    }

    @Test func shareEdges() {
        #expect(Self.share(30).share == 0.2 && Self.share(30).source == .mic)
        #expect(Self.share(31).source == .mixed)
        #expect(Self.share(119).source == .mixed)
        #expect(Self.share(120).share == 0.8 && Self.share(120).source == .system)
    }

    @Test func framesBelongToTheSpanHoldingTheirCentreAndCountOnce() {
        let levels = Self.levels(10, [(Self.r(0, 10), Self.speech)])
        let analysis = SourceAttribution.analyse(levels)
        // Overlapping spans count each frame once: 4 s of frames, not 6.
        let out = SourceAttribution.attribute(spans: [Self.r(1, 4), Self.r(2, 5)], levels: levels, analysis: analysis)
        #expect(out.share == 1 && out.cleanSeconds == 6)
        // A span shorter than a frame's centre spacing that holds no centre covers nothing.
        let none = SourceAttribution.attribute(spans: [Self.r(1.001, 1.009)], levels: levels, analysis: analysis)
        #expect(none.reason == .truncatedStem && none.share == nil)
    }

    @Test func wavLevelsMatchSampleLevels() throws {
        let rate = 16_000
        // 1 s of silence, then 1 s of a 0.25-amplitude 440 Hz tone, then 10 ms.
        var samples = [Float](repeating: 0, count: rate)
        samples += (0..<rate).map { Float(0.25 * sin(2 * .pi * 440 * Double($0) / Double(rate))) }
        samples += [Float](repeating: 0.1, count: 160)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("attr-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try WAVFileWriter(url: url)
        try writer.append(samples)
        try writer.finish()
        let fromFile = try SourceAttribution.levels(ofWAV: url)
        let fromSamples = SourceAttribution.levels(samples: samples, sampleRate: rate)
        #expect(fromFile.frameSeconds == 0.02 && fromFile.dbfs.count == 101 && fromSamples.dbfs.count == 101)
        for (a, b) in zip(fromFile.dbfs, fromSamples.dbfs) where b > -100 { #expect(abs(a - b) < 0.05) }
        #expect(fromFile.dbfs[0] == -200)
        // A sine of amplitude A has an RMS of A/√2: 0.25 → −15.05 dBFS.
        #expect(abs(fromFile.dbfs[75] - (-15.05)) < 0.05)
    }

    // MARK: The voiced gate (issue #33, 2026-11-30)

    /// Speech-like levels: inside each range, every fourth frame is a pause at `gap` (a gap between words), the rest
    /// at `level`. So a quarter of the span frames are far under the speech, as on real calls.
    static func speechy(_ seconds: Double, _ talk: [(TimeRange, Float)], gap: Float = silence,
                        floor: Float = silence) -> SourceAttribution.Levels {
        let n = Int((seconds / f).rounded())
        var db = [Float](repeating: floor, count: n)
        for (range, level) in talk {
            var k = 0
            for i in 0..<n where (Double(i) + 0.5) * f >= range.start && (Double(i) + 0.5) * f < range.end {
                db[i] = k % 4 == 3 ? gap : level
                k += 1
            }
        }
        return SourceAttribution.Levels(frameSeconds: f, dbfs: db)
    }

    /// The bug: a far side heard only on Mac audio, with pauses between its words. Counting every frame of its clean
    /// spans, the pauses held its share at 0.75, so it was `mixed` (ask-only, nothing learned), as on two real calls
    /// (0.75 and 0.80). Counting only the frames where it is sounding on the mix, its share is 1.0.
    @Test func aFarSideWithPausesIsSystemOnceOnlyVoicedFramesCount() {
        // Pauses 35 dB down on the mix (the room's quiet hiss) and digital silence on the system stem.
        let system = Self.speechy(30, [(Self.r(10, 20), Self.speech)])
        let mix = Self.speechy(30, [(Self.r(10, 20), Self.speech)], gap: Self.speech - 35, floor: Self.speech - 35)
        let analysis = SourceAttribution.analyse(system)

        let ungated = SourceAttribution.attribute(spans: [Self.r(10, 20)], levels: system, analysis: analysis)
        #expect(ungated.source == .mixed && ungated.share == 0.75 && !ungated.gated)

        let gated = SourceAttribution.attribute(spans: [Self.r(10, 20)], levels: system, analysis: analysis, mix: mix)
        #expect(gated.source == .system && gated.share == 1 && gated.reason == .share && gated.gated)
        #expect(gated.spanFrames == 500 && gated.coveredFrames == 500 && gated.voicedFrames == 375 && gated.systemFrames == 375)
        #expect(gated.voicedReference == Self.speech && gated.voicedThreshold == Self.speech - 20)
    }

    /// The pauses may also be quiet consonants 30 dB down rather than silence: still not voiced, still `system`.
    @Test func quietConsonantsThirtyDecibelsDownAreNotVoiced() {
        let system = Self.speechy(30, [(Self.r(10, 20), Self.speech)], gap: Self.speech - 30)
        let mix = Self.speechy(30, [(Self.r(10, 20), Self.speech)], gap: Self.speech - 30)
        let out = SourceAttribution.attribute(speakers: ["far": [Self.r(10, 20)]], levels: system, mix: mix)["far"]
        #expect(out?.source == .system && out?.share == 1)
        #expect(SourceAttribution.attribute(speakers: ["far": [Self.r(10, 20)]], levels: system)["far"]?.share == 0.75)
    }

    /// The room speaks with pauses while the system stem is silent under it (the far side talks elsewhere): `mic`.
    @Test func aNearSideOverASilentSystemStemIsMic() {
        let system = Self.speechy(30, [(Self.r(10, 20), Self.speech)])
        let mix = Self.speechy(30, [(Self.r(0, 9), Self.speech), (Self.r(10, 20), Self.speech)], gap: -70, floor: -70)
        let out = SourceAttribution.attribute(speakers: ["room": [Self.r(0, 9)], "far": [Self.r(10, 20)]],
                                              levels: system, mix: mix)
        #expect(out["room"]?.source == .mic && out["room"]?.share == 0 && out["room"]?.voicedFrames == 338)
        #expect(out["far"]?.source == .system && out["far"]?.share == 1)
    }

    /// A cluster that is really two people, half near and half far: still `mixed`, gated or not.
    @Test func aClusterHalfNearHalfFarIsMixed() {
        // 20–25 s the far side (on the system stem and the mix), 25–30 s the room (on the mix only).
        let system = Self.speechy(40, [(Self.r(20, 25), Self.speech)])
        let mix = Self.speechy(40, [(Self.r(20, 30), Self.speech)], gap: -70, floor: -70)
        let out = SourceAttribution.attribute(speakers: ["blend": [Self.r(20, 30)]], levels: system, mix: mix)["blend"]
        // 188 frames of the far half, plus the hangover's 4 voiced frames in the first 0.1 s of the near half: 0.51.
        #expect(out?.source == .mixed && out?.reason == .share && out?.share == Float(192) / 375)
        #expect(out?.voicedFrames == 375 && out?.systemFrames == 192)
    }

    /// The far side 25 dB quieter than the room in the mix (a quiet call against a loud room). Its voiced reference is
    /// its own level, not the file's, so it keeps its voiced frames and is `system`; the room stays `mic`.
    @Test func aFarSideMuchQuieterThanTheRoomIsStillSystem() {
        let quiet = Self.speech - 25
        let system = Self.speechy(30, [(Self.r(10, 20), quiet)])
        let mix = Self.speechy(30, [(Self.r(0, 9), Self.speech), (Self.r(10, 20), quiet)], gap: -70, floor: -70)
        #expect(SourceAttribution.analyse(system).reference == quiet)
        let out = SourceAttribution.attribute(speakers: ["room": [Self.r(0, 9)], "far": [Self.r(10, 20)]],
                                              levels: system, mix: mix)
        #expect(out["far"]?.source == .system && out["far"]?.share == 1 && out["far"]?.voicedReference == quiet)
        #expect(out["far"]?.voicedFrames == 375)
        #expect(out["room"]?.source == .mic && out["room"]?.voicedReference == Self.speech)
        // A reference taken over the whole file (the room's −20) would have left the far side no voiced frame at all.
        #expect(quiet < Self.speech - SourceAttributionPolicy.default.voicedRelativeFloorDB)
    }

    /// Under 50 voiced frames (1 s) there is too little sounding speech to judge: `mixed`, whatever the share.
    @Test func tooFewVoicedFramesIsMixed() {
        let system = Self.levels(30, [(Self.r(10, 20), Self.speech)])
        // 4 s of clean speech, but the mix sounds for 49 frames of it only (the rest under the floor).
        let fortyNine = Self.levels(30, [(Self.r(10, 10 + 49 * Self.f), Self.speech)])
        let few = SourceAttribution.attribute(speakers: ["S": [Self.r(10, 14)]], levels: system, mix: fortyNine)["S"]
        #expect(few?.source == .mixed && few?.reason == .fewVoicedFrames && few?.voicedFrames == 49 && few?.share == 1)
        // 50 is enough for this guard; 50 of 200 covered frames is then too sparse for the next one (0.25 < 0.4)...
        let fifty = Self.levels(30, [(Self.r(10, 10 + 50 * Self.f), Self.speech)])
        let enough = SourceAttribution.attribute(speakers: ["S": [Self.r(10, 14)]], levels: system, mix: fifty)["S"]
        #expect(enough?.source == .mixed && enough?.reason == .sparseVoiced && enough?.voicedFrames == 50)
        // ...and without that guard the share decides.
        var noShareGuard = SourceAttributionPolicy.default
        noShareGuard.minVoicedShare = 0
        let shareDecides = SourceAttribution.attribute(speakers: ["S": [Self.r(10, 14)]], levels: system, mix: fifty,
                                                       policy: noShareGuard)["S"]
        #expect(shareDecides?.source == .system && shareDecides?.reason == .share)
        // A mix that is silent over the whole span: no voiced reference, no voiced frame, no share.
        let silentMix = Self.levels(30, [])
        let none = SourceAttribution.attribute(speakers: ["S": [Self.r(10, 14)]], levels: system, mix: silentMix)["S"]
        #expect(none?.reason == .fewVoicedFrames && none?.share == nil && none?.voicedReference == nil && none?.gated == true)
    }

    /// Without the mix's levels (unreadable) or with another frame length, the share is the ungated one of before.
    @Test func withoutUsableMixLevelsTheOldShareStands() {
        let system = Self.speechy(30, [(Self.r(10, 20), Self.speech)])
        let analysis = SourceAttribution.analyse(system)
        let old = SourceAttribution.attribute(spans: [Self.r(10, 20)], levels: system, analysis: analysis)
        #expect(old.source == .mixed && old.share == 0.75 && !old.gated && old.voicedFrames == old.coveredFrames)
        #expect(old.voicedReference == nil && old.voicedThreshold == nil)
        let otherRate = SourceAttribution.Levels(frameSeconds: 0.016, dbfs: system.dbfs)
        #expect(!SourceAttribution.canGate(system, with: otherRate))
        let mismatched = SourceAttribution.attribute(spans: [Self.r(10, 20)], levels: system, analysis: analysis, mix: otherRate)
        #expect(mismatched == old)
    }

    /// The guards before the gate still hold with the mix: a truncated stem and short speech are `mixed`.
    @Test func aTruncatedStemAndShortSpeechStayMixedWithTheMix() {
        let system = Self.speechy(20, [(Self.r(10, 20), Self.speech)])
        let mix = Self.speechy(30, [(Self.r(10, 30), Self.speech)])
        let analysis = SourceAttribution.analyse(system)
        let cut = SourceAttribution.attribute(spans: [Self.r(18, 30)], levels: system, analysis: analysis, mix: mix)
        #expect(cut.source == .mixed && cut.reason == .truncatedStem && cut.coveredFrames == 100 && cut.spanFrames == 600)
        let short = SourceAttribution.attribute(spans: [Self.r(10, 12.9)], levels: system, analysis: analysis, mix: mix)
        #expect(short.source == .mixed && short.reason == .shortSpeech && short.share == 1)
        // A silent system stream still puts everyone on the microphone, mix or not.
        let quiet = Self.levels(30, [])
        let silent = SourceAttribution.attribute(spans: [Self.r(10, 20)], levels: quiet,
                                                 analysis: SourceAttribution.analyse(quiet), mix: mix)
        #expect(silent.source == .mic && silent.reason == .silentStream)
    }

    /// Known gap (seen in simulation only): a far side that plays steady music or noise within about 20 dB of its
    /// speech counts as system speech under the room's voice too, so the room drifts towards `system`.
    @Test func aSteadyBedOnMacAudioPullsTheRoomTowardsSystem() {
        // The far side speaks 10–20 s at −20; music at −32 plays on Mac audio for the whole call.
        let system = Self.speechy(30, [(Self.r(10, 20), Self.speech)], gap: -32, floor: -32)
        let mix = Self.speechy(30, [(Self.r(0, 9), Self.speech), (Self.r(10, 20), Self.speech)], gap: -32, floor: -32)
        let room = SourceAttribution.attribute(speakers: ["room": [Self.r(0, 9)]], levels: system, mix: mix)["room"]
        withKnownIssue("steady sound on Mac audio within 20 dB of the far side's speech counts as system speech") {
            #expect(room?.source == .mic)
        }
    }

    // MARK: Speaker echo, loud minorities and the voiced share (review of 2026-11-30)

    /// Frame by frame: `frame(i)` gives (system stem, mix) for frame i.
    static func build(_ seconds: Double, _ frame: (Int) -> (system: Float, mix: Float))
        -> (system: SourceAttribution.Levels, mix: SourceAttribution.Levels) {
        let n = Int((seconds / f).rounded())
        let pairs = (0..<n).map(frame)
        return (SourceAttribution.Levels(frameSeconds: f, dbfs: pairs.map(\.system)),
                SourceAttribution.Levels(frameSeconds: f, dbfs: pairs.map(\.mix)))
    }

    static func policy(hangover: Double? = nil, minVoicedShare: Double? = nil) -> SourceAttributionPolicy {
        var p = SourceAttributionPolicy.default
        if let hangover { p.systemHangoverSeconds = hangover }
        if let minVoicedShare { p.minVoicedShare = minVoicedShare }
        return p
    }

    /// Through the Mac's own speakers the microphone hears the far side too, so the mix stays loud for a few frames
    /// after each word ends on the system stem. Those frames are voiced but not system speech: without the hangover the
    /// far side falls back under 0.80; with it (0.1 s, 5 frames) it is `system`: every echo frame counts for tails of
    /// up to 5 frames, and a 6-frame tail keeps one frame per word out (14 of 15).
    @Test(arguments: [3, 4, 5, 6])
    func speakerEchoAfterEachWordIsCoveredByTheHangover(echoFrames: Int) {
        // Syllables of 9 frames of speech (−20 on both), `echoFrames` of echo (silent on the stem, −30 on the mix,
        // within 20 dB of the speech) and 2 frames of silence (the room at −70).
        let cycle = 9 + echoFrames + 2
        let (system, mix) = Self.build(30) { i in
            guard (Double(i) + 0.5) * Self.f >= 10, (Double(i) + 0.5) * Self.f < 20 else { return (Self.silence, -70) }
            let k = (i - 500) % cycle
            if k < 9 { return (Self.speech, Self.speech) }
            if k < 9 + echoFrames { return (Self.silence, Self.speech - 10) }
            return (Self.silence, -70)
        }
        let far = SourceAttribution.attribute(speakers: ["far": [Self.r(10, 20)]], levels: system, mix: mix)["far"]
        let expected = Double(9 + Swift.min(echoFrames, 5)) / Double(9 + echoFrames)
        #expect(far?.source == .system && abs(Double(far?.share ?? 0) - expected) < 0.01)
        let noHangover = SourceAttribution.attribute(speakers: ["far": [Self.r(10, 20)]], levels: system, mix: mix,
                                                     policy: Self.policy(hangover: 0))["far"]
        #expect(noHangover?.source == .mixed && (noHangover?.share ?? 1) < 0.80)
        #expect(abs(Double(noHangover?.share ?? 0) - 9.0 / Double(9 + echoFrames)) < 0.02)
    }

    /// The hangover never makes the room `system`: near turns starting the very frame after a far turn ends (the
    /// stem loud up to its last frame, no gap, no edge trim) get at most the first 0.1 s counted as system speech.
    /// Worst case pinned: 4 of 45 voiced frames (0.089) for 1.2 s turns, 4 of 150 (0.027) for 4 s turns.
    @Test(arguments: [(1.2, Float(4) / 45), (4.0, Float(4) / 150)])
    func theHangoverDoesNotPullTheRoomTowardsSystem(turn: Double, worst: Float) {
        let farFrames = 100, nearFrames = Int((turn / Self.f).rounded())
        let cycle = farFrames + nearFrames
        // Four cycles: far 2 s (pauses every fourth frame, but its last frame loud), then the room for `turn` s.
        let (system, mix) = Self.build(Double(4 * cycle) * Self.f + 1) { i in
            guard i < 4 * cycle else { return (Self.silence, -70) }
            let k = i % cycle
            if k < farFrames {
                let loud = k % 4 != 3 || k == farFrames - 1
                return loud ? (Self.speech, Self.speech) : (Self.silence, -70)
            }
            return (k - farFrames) % 4 == 3 ? (Self.silence, -70) : (Self.silence, Self.speech)
        }
        let near = (0..<4).map { c in
            Self.r(Double(c * cycle + farFrames) * Self.f, Double((c + 1) * cycle) * Self.f)
        }
        let far = (0..<4).map { c in Self.r(Double(c * cycle) * Self.f, Double(c * cycle + farFrames) * Self.f) }
        let out = SourceAttribution.attribute(speakers: ["room": near, "far": far], levels: system, mix: mix)
        #expect(out["room"]?.source == .mic && out["room"]?.share == worst && (out["room"]?.share ?? 1) <= 0.20)
        #expect(out["room"]?.systemFrames == 16)
        #expect(out["far"]?.source == .system)
    }

    /// A quiet room voice (−42 on the mix) whose cluster holds 10% loud far-side bleed (−18: backchannels, bleed at the
    /// turn edges). Its voiced reference comes from the bleed, which gates its own voice out, so the share is the
    /// bleed's: `system`, a confident wrong label (the old rule said `mic`). The voiced-share guard makes it `mixed`.
    @Test func aQuietVoiceWithLoudBleedIsMixedNotTheBleedsLabel() {
        let loud: Float = -18, quiet: Float = -42
        // The far side speaks 20–30 s at −18; the cluster is 0–10 s.
        let (system, mix) = Self.build(30) { i in
            let t = (Double(i) + 0.5) * Self.f
            if t >= 20 { return i % 4 == 3 ? (Self.silence, -70) : (loud, loud) }
            if t >= 10 { return (Self.silence, -70) }
            if i % 10 == 0 { return (loud, loud) }             // the bleed: 10% of the frames
            return i % 4 == 3 ? (Self.silence, -70) : (Self.silence, quiet)
        }
        let span = ["blend": [Self.r(0, 10)]]
        let out = SourceAttribution.attribute(speakers: span, levels: system, mix: mix)["blend"]
        #expect(out?.source == .mixed && out?.reason == .sparseVoiced && out?.voicedReference == loud)
        #expect(out?.voicedFrames == 50 && (out?.voicedShare ?? 1) < 0.4)
        let unguarded = SourceAttribution.attribute(speakers: span, levels: system, mix: mix,
                                                    policy: Self.policy(minVoicedShare: 0))["blend"]
        #expect(unguarded?.source == .system && (unguarded?.share ?? 0) >= 0.8)
        #expect(SourceAttribution.attribute(speakers: span, levels: system)["blend"]?.source == .mic)
    }

    /// The mirror: a far-side cluster 24 dB under the room (−44 on the stem and the mix) with 10% loud room bleed
    /// (−20, on the mix only; one 1 s block, as a backchannel at a turn edge). Without the guard it would be `mic`
    /// (the hangover lends the block's first 0.1 s to the far side: 5 of 50 frames, 0.10); with it, `mixed`.
    @Test func aQuietFarSideWithLoudRoomBleedIsMixedNotMic() {
        let (system, mix) = Self.build(30) { i in
            let t = (Double(i) + 0.5) * Self.f
            if t >= 10 { return (Self.silence, i % 4 == 3 ? -70 : Self.speech) }   // the room, 10–30 s
            if t >= 9 { return (Self.silence, Self.speech) }                        // room bleed, 9–10 s (10%)
            return i % 4 == 3 ? (Self.silence, -70) : (-44, -44)
        }
        let span = ["far": [Self.r(0, 10)]]
        let out = SourceAttribution.attribute(speakers: span, levels: system, mix: mix)["far"]
        #expect(out?.source == .mixed && out?.reason == .sparseVoiced)
        let unguarded = SourceAttribution.attribute(speakers: span, levels: system, mix: mix,
                                                    policy: Self.policy(minVoicedShare: 0))["far"]
        #expect(unguarded?.source == .mic && unguarded?.voicedFrames == 50 && unguarded?.share == 0.1)
    }

    /// An ordinary speaker, pauses and all, keeps far more than 40% of its frames voiced: 0.75 here.
    @Test func anOrdinarySpeakerKeepsMostFramesVoiced() {
        let system = Self.speechy(30, [(Self.r(10, 20), Self.speech)])
        let mix = Self.speechy(30, [(Self.r(0, 9), Self.speech), (Self.r(10, 20), Self.speech)], gap: -70, floor: -70)
        let out = SourceAttribution.attribute(speakers: ["room": [Self.r(0, 9)], "far": [Self.r(10, 20)]],
                                              levels: system, mix: mix)
        #expect(out["far"]?.voicedShare == 0.75 && out["room"]?.voicedShare == Double(338) / 450)
    }

    /// Without the mix, the new constants change nothing: the ungated share is exactly the rule of before 2026-11-30
    /// (no hangover, no voiced guards), whatever they are set to.
    @Test func theUngatedPathIgnoresTheHangoverAndTheVoicedGuards() {
        let system = Self.speechy(40, [(Self.r(10, 20), Self.speech), (Self.r(25, 30), Self.speech)])
        let speakers: [SpeakerKey: [TimeRange]] = ["far": [Self.r(10, 20)], "room": [Self.r(0, 9)],
                                                  "edge": [Self.r(20, 25)], "blend": [Self.r(25, 35)]]
        let old = SourceAttribution.attribute(speakers: speakers, levels: system,
                                              policy: Self.policy(hangover: 0, minVoicedShare: 0))
        for policy in [SourceAttributionPolicy.default, Self.policy(hangover: 2, minVoicedShare: 1)] {
            #expect(SourceAttribution.attribute(speakers: speakers, levels: system, policy: policy) == old)
        }
        // The old numbers: frames at or above the threshold ÷ every covered frame, nothing carried over.
        #expect(old["far"]?.share == 0.75 && old["room"]?.share == 0 && old["edge"]?.share == 0)
        #expect(old["blend"]?.share == Float(188) / 500 && old.values.allSatisfy { !$0.gated && $0.voicedShare == 1 })
    }

    /// A frame at exactly the floor is silence on the mix as on the stem: never in the reference, never voiced.
    @Test func aMixFrameAtTheFloorIsSilence() {
        let floor = SourceAttributionPolicy.default.silenceFloorDB
        // The speaker's mix sits at −50 (its reference) with pauses at exactly −55 (= max(−55, −70)).
        let system = Self.speechy(30, [(Self.r(10, 20), -50)])
        let mix = Self.speechy(30, [(Self.r(10, 20), -50)], gap: floor, floor: -70)
        let out = SourceAttribution.attribute(speakers: ["far": [Self.r(10, 20)]], levels: system, mix: mix)["far"]
        #expect(out?.voicedReference == -50 && out?.voicedThreshold == floor)
        #expect(out?.voicedFrames == 375 && out?.source == .system)
    }

    /// The mix ends before the stem (a failed write): speakers after its end have no voiced frames and are `mixed`,
    /// and one mostly after it is too sparse to judge; none gets a confident label.
    @Test func aMixShorterThanTheStemNeverGivesAConfidentLabelAfterItEnds() {
        let system = Self.speechy(40, [(Self.r(0, 10), Self.speech), (Self.r(20, 40), Self.speech)])
        let full = Self.speechy(40, [(Self.r(0, 40), Self.speech)], gap: -70, floor: -70)
        let mix = SourceAttribution.Levels(frameSeconds: Self.f, dbfs: Array(full.dbfs.prefix(1000)))   // ends at 20 s
        let out = SourceAttribution.attribute(speakers: ["before": [Self.r(0, 10)], "room": [Self.r(10, 19)],
                                                         "after": [Self.r(25, 35)], "straddle": [Self.r(15, 30)]],
                                              levels: system, mix: mix)
        #expect(out["before"]?.source == .system && out["room"]?.source == .mic)
        #expect(out["after"]?.source == .mixed && out["after"]?.reason == .fewVoicedFrames)
        #expect(out["straddle"]?.source == .mixed && out["straddle"]?.reason == .sparseVoiced)
    }

    @Test func roundedShareKeepsTwoPlaces() {
        #expect(SourceAttribution.rounded(0.83333) == 0.83 && SourceAttribution.rounded(nil) == nil)
    }
}
