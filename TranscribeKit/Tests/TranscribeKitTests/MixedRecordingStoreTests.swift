import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// A fake engine that records which file each voice embedding was read from (the pipeline embeds each speaker of a
/// Both recording from its own stream). Everything else is the fake engine's.
actor StreamSpyEngine: SpeechEngine {
    nonisolated let inner: FakeSpeechEngine
    nonisolated var info: EngineInfo { inner.info }
    /// The file of each `embedVoice` call and the midpoint of its first span.
    private(set) var embeds: [(file: String, firstMid: Double)] = []

    init(_ inner: FakeSpeechEngine) { self.inner = inner }

    func modelStatus() async -> ModelStatus { await inner.modelStatus() }
    func prepareModels() async throws { try await inner.prepareModels() }
    func microphonePermission() async -> MicPermission { await inner.microphonePermission() }
    func requestMicrophonePermission() async -> Bool { await inner.requestMicrophonePermission() }
    func startRecording(_ request: RecordingRequest) async throws -> any LiveRecording { try await inner.startRecording(request) }
    func transcribe(_ audio: URL, language: LanguageHint, progress: @escaping @Sendable (Double) -> Void) async throws -> [TimedWord] {
        try await inner.transcribe(audio, language: language, progress: progress)
    }
    func separateSpeakers(_ audio: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> SpeakerSeparation {
        try await inner.separateSpeakers(audio, progress: progress)
    }
    func embedVoice(_ audio: URL, spans: [TimeRange]) async throws -> [VoiceVector] {
        embeds.append((audio.lastPathComponent, spans.first?.mid ?? -1))
        return try await inner.embedVoice(audio, spans: spans)
    }

    /// The file each speaker was embedded from, by the script's segment holding the first span.
    func files(script: FakeScript) -> [SpeakerKey: String] {
        var out: [SpeakerKey: String] = [:]
        for e in embeds {
            if let key = script.segments.first(where: { $0.range.contains(e.firstMid) })?.speakerKey { out[key] = e.file }
        }
        return out
    }
}

/// Recordings that captured Mac audio (decisions D1 and D2): which stream each speaker was heard on, which file each is
/// embedded from, what a voice heard on both streams may and may not do, and the temporary stems.
@Suite("Mac audio: mixed recordings in the store and the pipeline")
@MainActor
struct MixedRecordingStoreTests {
    static let mac = CaptureChannel.mac

    static func detail(_ sources: CaptureSources) -> CaptureDetail {
        CaptureDetail(hardwareModel: "Mac15,3", input: sources.detailInput ?? CaptureDetail.Input.builtInMic,
                      sources: sources == .microphone ? nil : sources.detailValue,
                      outputRoute: sources == .microphone ? nil : CaptureDetail.OutputRoute.headphones)
    }

    // MARK: Pipeline

    /// A coordinator on the `callVoices` script with a spy engine, and a captured recording with its audio and, unless
    /// `stems` is false, its stems written as the Both capture would.
    @MainActor
    final class Rig {
        let h: WP3Harness
        let spy: StreamSpyEngine
        let coordinator: ProcessingCoordinator
        let script = FakeScript.named(.callVoices)

        init(seed: SeedName = .library, cancelsEcho: Bool = false) async throws {
            h = try WP3Harness(channel: MixedRecordingStoreTests.mac)
            try h.seed(seed)
            let engine = FakeSpeechEngine(config: LaunchConfig(arguments: ["-useFakeEngine", "-uiTesting"], environment: [:]),
                                          script: script)
            try await engine.prepareModels()
            spy = StreamSpyEngine(engine)
            let settings = AppSettings(defaults: UserDefaults(suiteName: "mixed-\(UUID().uuidString)")!)
            coordinator = ProcessingCoordinator(engine: spy, store: h.store, monitor: ProcessingMonitor(), settings: settings,
                                                paths: h.paths, background: SpyBackgroundBridge(), cancelsEcho: cancelsEcho)
        }

        func capture(_ sources: CaptureSources, stems: Bool = true) throws -> UUID {
            let id = UUID()
            let file = h.paths.newAudioFileName(for: id)
            try h.store.createRecording(id: id, createdAt: Seeds.Dates.d, audioFileName: file, source: .microphone)
            let audio = h.paths.audioURL(fileName: file)
            let peaks = try SyntheticAudio.write(to: audio, duration: script.duration, segments: script.audioSegments)
            let stemURLs = h.paths.stems(recordingID: id)
            if sources == .both && stems { try SyntheticAudio.writeStems(for: script, to: stemURLs) }
            try h.store.finishCapture(id: id, audio: CapturedAudio(url: audio, duration: script.duration, marks: [], peaks: peaks,
                                                                  detail: MixedRecordingStoreTests.detail(sources),
                                                                  stems: sources == .both ? stemURLs : nil),
                                      language: .automatic)
            return id
        }

        func run(_ id: UUID) async throws -> Recording {
            await coordinator.enqueue(id)
            await coordinator.waitUntilIdle()
            return try h.recording(id)
        }

        func trace(_ s: RecordingSpeaker?) -> MatchTrace? {
            s?.matchTraceData.flatMap { try? JSONDecoder().decode(MatchTrace.self, from: $0) }
        }
    }

    @Test func bothModeAttributesEachSpeakerAndEmbedsItFromItsOwnStream() async throws {
        let rig = try await Rig()
        defer { rig.h.cleanup() }
        let id = try rig.capture(.both)
        let stems = rig.h.paths.stems(recordingID: id)
        let r = try await rig.run(id)
        #expect(r.stage == .ready)

        // The room voice on the microphone, the far side through Mac audio, the voice on both mixed.
        #expect(r.speaker("S1")?.captureSource == "mic" && r.speaker("S1")?.source == .mic)
        #expect(r.speaker("S2")?.captureSource == "system" && r.speaker("S2")?.source == .system)
        #expect(r.speaker("S3")?.captureSource == "mixed" && r.speaker("S3")?.source == .mixed)
        // Each from its own file: the microphone stem, the system stem, and the mixed recording.
        let files = await rig.spy.files(script: rig.script)
        #expect(files["S1"] == stems.mic.lastPathComponent)
        #expect(files["S2"] == stems.system.lastPathComponent)
        #expect(files["S3"] == r.audioFileName)

        // The traces say so (v3), with the system share rounded to two places.
        let t1 = try #require(rig.trace(r.speaker("S1"))), t2 = try #require(rig.trace(r.speaker("S2")))
        let t3 = try #require(rig.trace(r.speaker("S3")))
        #expect(t1.speakerSource == "mic" && (t1.systemShare ?? 1) <= 0.2)
        #expect(t2.speakerSource == "system" && (t2.systemShare ?? 0) >= 0.8)
        #expect(t3.speakerSource == "mixed" && (t3.systemShare ?? 0) > 0.2 && (t3.systemShare ?? 1) < 0.8)
        #expect([t1, t2, t3].allSatisfy { $0.version >= MatchTrace.groupsVersion })
        // Liam is still recognised on the microphone; the blended voice is never an automatic label.
        #expect(r.speaker("S1")?.label == .autoLabelled && r.speaker("S1")?.profile?.id == Seeds.ID.liam)
        #expect(r.speaker("S3")?.label != .autoLabelled && t3.kind != .auto)

        // The stems were temporary: gone once the recording is ready. The recording itself stays.
        #expect(!FileManager.default.fileExists(atPath: stems.mic.path))
        #expect(!FileManager.default.fileExists(atPath: stems.system.path))
        #expect(FileManager.default.fileExists(atPath: rig.h.paths.audioURL(fileName: r.audioFileName).path))
    }

    /// Issue #33 end to end: the fake call's voices pause between syllables, so the far side (Karan, only ever on Mac
    /// audio) scores under 0.80 when every frame of its clean spans counts, and `mixed` would make it ask-only and
    /// learn nothing. The pipeline's share counts only the frames where it is sounding on the mix: `system`, near 1.0.
    @Test func theFarSideOfACallWithPausesIsSystemNotMixed() async throws {
        let rig = try await Rig()
        defer { rig.h.cleanup() }
        let id = try rig.capture(.both)
        let audio = rig.h.paths.audioURL(fileName: try rig.h.recording(id).audioFileName)
        let keys = Set(rig.script.segments.map(\.speakerKey))
        let spans = Dictionary(uniqueKeysWithValues: keys.map { ($0, CleanSpeech.spans(for: $0, in: rig.script.segments)) })
        let plan = ProcessingPipeline.sourcePlan(sources: .both, audio: audio, spans: spans,
                                                 policy: ProcessingCoordinator.attributionPolicy)
        #expect(plan.gated && plan.mixFrames == plan.stemFrames && plan.stemFrames == 2000)
        #expect(plan.attribution.mapValues(\.source) == ["S1": .mic, "S2": .system, "S3": .mixed])
        let far = try #require(plan.attribution["S2"])
        #expect(far.gated && (far.share ?? 0) >= 0.95 && far.voicedFrames >= 50 && far.voicedFrames < far.coveredFrames)
        // An ordinary speaker keeps about three quarters of its frames voiced, far above the 0.4 guard (pinned: the
        // fake voices sound for 70% of each syllable). The third voice, on the system stem for the first half of
        // each segment, gets 0.517 with the hangover (244 of 472 voiced frames), still in the middle band.
        #expect(plan.attribution.values.allSatisfy { abs(($0.voicedShare ?? 0) - 0.761) < 0.01 })
        #expect(far.voicedFrames == 491 && far.systemFrames == 491 && far.coveredFrames == 645)
        let third = try #require(plan.attribution["S3"])
        #expect(third.voicedFrames == 472 && third.systemFrames == 244 && third.source == .mixed)
        // The rule before the fix, on the same files: the far side is mixed.
        let old = ProcessingPipeline.sourcePlan(sources: .both, audio: audio, spans: spans,
                                                policy: ProcessingCoordinator.attributionPolicy, readMix: false)
        #expect(!old.gated && old.mixFrames == nil)
        #expect(old.attribution["S2"]?.source == .mixed && (old.attribution["S2"]?.share ?? 1) < 0.80)

        // Through the whole pipeline: stored as system, traced with the gated share, and learnable.
        let r = try await rig.run(id)
        #expect(r.speaker("S2")?.captureSource == "system")
        #expect((rig.trace(r.speaker("S2"))?.systemShare ?? 0) >= 0.95)
    }

    @Test func bothModeWithoutStemsMakesEverySpeakerMixed() async throws {
        let rig = try await Rig()
        defer { rig.h.cleanup() }
        let r = try await rig.run(try rig.capture(.both, stems: false))
        #expect(r.sortedSpeakers.count == 3 && r.sortedSpeakers.allSatisfy { $0.source == .mixed })
        #expect(r.sortedSpeakers.allSatisfy { $0.label != .autoLabelled })
        let files = Set(await rig.spy.files(script: rig.script).values)
        #expect(files == [r.audioFileName])
    }

    @Test func macAudioOnlyMakesEverySpeakerSystem() async throws {
        let rig = try await Rig()
        defer { rig.h.cleanup() }
        let r = try await rig.run(try rig.capture(.macAudio))
        #expect(r.sortedSpeakers.allSatisfy { $0.captureSource == "system" })
        #expect(Set(await rig.spy.files(script: rig.script).values) == [r.audioFileName])
        #expect(r.sortedSpeakers.allSatisfy { rig.trace($0).map { $0.speakerSource == "system" && $0.systemShare == nil } ?? true })
    }

    /// A microphone recording is exactly as before: no source stored (so nothing new syncs) and no source in traces.
    @Test func microphoneOnlyStoresNoSourceAndLeavesTracesAsBefore() async throws {
        let rig = try await Rig()
        defer { rig.h.cleanup() }
        let r = try await rig.run(try rig.capture(.microphone))
        #expect(r.sortedSpeakers.count == 3 && r.sortedSpeakers.allSatisfy { $0.captureSource == nil && $0.source == .mic })
        for s in r.sortedSpeakers {
            guard let t = rig.trace(s) else { continue }
            #expect(t.speakerSource == nil && t.systemShare == nil && t.version == MatchTrace.currentVersion)
        }
    }

    // MARK: Store: a Both recording built through the store API

    /// A separated Both recording on `callConversation`: S1 (mic), S2 (system), S3 (mixed), with the given vectors.
    func bothRecording(_ h: WP3Harness, _ vectors: [SpeakerKey: VoiceVector], sources: [SpeakerKey: SpeakerSource] = [
        "S1": .mic, "S2": .system, "S3": .mixed,
    ], capture: CaptureSources = .both, clean: Double = 12) throws -> UUID {
        let id = UUID()
        let file = h.paths.newAudioFileName(for: id)
        try h.store.createRecording(id: id, createdAt: Seeds.Dates.d, audioFileName: file, source: .microphone)
        try Data("RIFF".utf8).write(to: h.paths.audioURL(fileName: file))
        try h.store.finishCapture(id: id, audio: CapturedAudio(url: h.paths.audioURL(fileName: file), duration: 40, marks: [],
                                                              peaks: [], detail: Self.detail(capture)), language: .automatic)
        let turns = SeedContent.callConversation
        try h.store.checkpointTranscript(id: id, document: WP3Docs.paragraphs(turns))
        let drafts = ["S1", "S2", "S3"].enumerated().map { i, key in
            var d = WP3Docs.draft(key, i + 1, clean: clean, turns: 2, vector: vectors[key])
            d.source = sources[key]
            return d
        }
        try h.store.checkpointSeparation(id: id, document: WP3Docs.speakers(turns), speakers: drafts)
        return id
    }

    static let liamVoice = SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 40)
    static let karanVoice = SyntheticVoices.vector(near: .karan, cosine: 0.9, variant: 41)
    static let blend = SyntheticVoices.mix([(.liam, 0.6), (.karan, 0.6)], variant: 42)

    @Test func sourcesAreWrittenWithTheSpeakersAndProbesOfMixedVoicesAreAskOnly() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.library)
        let id = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        let r = try h.recording(id)
        #expect(r.stage == .separated)
        #expect(r.sortedSpeakers.map(\.captureSource) == ["mic", "system", "mixed"])
        let probes = try h.store.probes(for: id)
        #expect(probes.map(\.askOnly) == [false, false, true])
        #expect(probes.allSatisfy { $0.channel == Self.mac })   // Mac audio stays on the recording's channel (D2)
        #expect(try h.store.snapshot(of: id).captureSources == .both)
    }

    /// Even when the matcher would auto-label a mixed voice, the store only asks. (The matcher reads `askOnly` itself
    /// once sound-group scoring lands; this keeps the rule on this branch too.)
    @Test func aMixedVoiceIsNeverAutoLabelledAndLearnsNoAutomaticSample() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.library)
        let id = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        let karan = try #require(try h.profile(named: "Karan"))
        let before = karan.samples.count
        _ = try h.store.applyMatches(id: id, decisions: ["S3": .autoLabel(profileID: karan.id, score: 0.9, margin: 0.5)],
                                     policy: .default)
        let s3 = try #require(try h.recording(id).speaker("S3"))
        #expect(s3.label == .suggested && s3.suggestedProfileID == karan.id && s3.profile == nil)
        #expect(karan.samples.count == before)
    }

    @Test func namingAMixedVoiceSavesTheNameOnlyAndLearnsNothing() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.library)
        let id = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        _ = try h.store.applyMatches(id: id, decisions: [:], policy: .default)
        let karan = try #require(try h.profile(named: "Karan"))
        let samplesBefore = try h.count(VoiceSample.self), negativesBefore = try h.count(VoiceNegative.self)

        // A new person: the name is kept on the speaker, but no voice is saved.
        let asNew = try h.store.nameSpeaker(recordingID: id, key: "S3", as: .newPerson(name: "Priya"), remember: true)
        #expect(asNew == NameResult(profileID: nil, sampleStored: false, skipReason: .mixedSource))
        #expect(try h.recording(id).speaker("S3")?.displayName == "Priya")
        #expect(try h.profile(named: "Priya") == nil)

        // A saved voice: the speaker is labelled, but nothing is learned (no sample, no negative for the old name).
        let asKaran = try h.store.nameSpeaker(recordingID: id, key: "S3", as: .existing(profileID: karan.id), remember: true)
        #expect(asKaran == NameResult(profileID: karan.id, sampleStored: false, skipReason: .mixedSource))
        #expect(try h.recording(id).speaker("S3")?.profile?.id == karan.id)
        #expect(try h.count(VoiceSample.self) == samplesBefore)
        #expect(try h.count(VoiceNegative.self) == negativesBefore)

        // Adding it from the voice screen is refused the same way, and it is never offered there.
        let s3 = try #require(try h.recording(id).speaker("S3"))
        #expect(try h.store.addSample(profileID: karan.id, fromSpeaker: s3.id).skipReason == .mixedSource)
        #expect(try !h.store.sampleCandidates(for: karan.id).contains { $0.id == s3.id })
    }

    @Test func rejectingASuggestionForAMixedVoiceStoresNoNegative() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.library)
        let id = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        let karan = try #require(try h.profile(named: "Karan"))
        _ = try h.store.applyMatches(id: id, decisions: ["S3": .ask(profileID: karan.id, score: 0.5)], policy: .default)
        try h.store.rejectSuggestion(recordingID: id, key: "S3")
        #expect(karan.negatives.isEmpty)
        #expect(try h.recording(id).speaker("S3")?.rejectedProfileIDs == [karan.id])   // never asked again
    }

    @Test func aVoiceHeardThroughMacAudioLearnsOnTheRecordingsChannelAsSystemAudio() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.library)
        let id = try bothRecording(h, ["S1": Self.liamVoice, "S2": SyntheticVoices.vector(near: .stranger, cosine: 0.9, variant: 43),
                                       "S3": Self.blend])
        _ = try h.store.applyMatches(id: id, decisions: ["S2": .ask(profileID: Seeds.ID.karan, score: 0.45)], policy: .default)
        // "Not Karan": the negative says it was heard through Mac audio.
        try h.store.rejectSuggestion(recordingID: id, key: "S2")
        let negative = try #require(try h.profile(named: "Karan")?.negatives.first)
        #expect(negative.captureInput == CaptureDetail.Input.systemAudio && negative.captureChannel == Self.mac)
        let result = try h.store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: "Tom"), remember: true)
        #expect(result.sampleStored)
        let tom = try #require(try h.profile(named: "Tom"))
        let sample = try #require(tom.samples.first)
        #expect(sample.captureChannel == Self.mac)                              // D2: no channel of its own
        #expect(sample.captureInput == CaptureDetail.Input.systemAudio)
        // The room voice of the same recording keeps the recording's input.
        _ = try h.store.nameSpeaker(recordingID: id, key: "S1", as: .newPerson(name: "Sam"), remember: true)
        let sam = try #require(try h.profile(named: "Sam")?.samples.first)
        #expect(sam.captureInput == CaptureDetail.Input.micAndSystem && sam.captureChannel == Self.mac)
    }

    @Test func mixedVoicesStayOutOfTheCohort() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.empty)
        let stranger = SyntheticVoices.vector(near: .stranger, cosine: 0.9, variant: 44)
        let id = try bothRecording(h, ["S1": Self.liamVoice, "S2": stranger, "S3": Self.blend])
        _ = try h.store.applyMatches(id: id, decisions: [:], policy: .default)
        let cohort = try h.store.matchCohort(modelKey: EmbeddingModelID.fake.key, excludingRecording: UUID())
        #expect(cohort.count == 2)
        #expect(!cohort.contains(Self.blend))
    }

    @Test func sameAsAcrossStreamsMakesTheSpeakerMixed() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.empty)
        let stranger = SyntheticVoices.vector(near: .stranger, cosine: 0.9, variant: 45)
        let id = try bothRecording(h, ["S1": Self.liamVoice, "S2": stranger, "S3": Self.blend],
                                   sources: ["S1": .mic, "S2": .system, "S3": .system])
        _ = try h.store.applyMatches(id: id, decisions: [:], policy: .default)
        // Same stream: the speaker stays as it was.
        try h.store.moveAllTurns(recordingID: id, from: "S3", to: "S2")
        #expect(try h.recording(id).speaker("S2")?.source == .system)
        // Different streams: from now on the speaker is mixed, and asks only.
        try h.store.moveAllTurns(recordingID: id, from: "S2", to: "S1")
        let s1 = try #require(try h.recording(id).speaker("S1"))
        #expect(s1.captureSource == "mixed")
        #expect(try h.store.probes(for: id).first { $0.key == "S1" }?.askOnly == true)
    }

    @Test func aSpeakerTheUserMakesFollowsTheRecordingsSources() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.empty)
        let both = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        let macOnly = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend],
                                        sources: ["S1": .system, "S2": .system, "S3": .system], capture: .macAudio)
        for id in [both, macOnly] {
            _ = try h.store.applyMatches(id: id, decisions: [:], policy: .default)
            let turn = try #require(try h.recording(id).transcript?.turns.first)
            try h.store.reassignTurn(recordingID: id, turnID: turn.id, to: .newName("Priya"))
        }
        #expect(try h.recording(both).speaker("U1")?.source == .mixed)
        #expect(try h.recording(macOnly).speaker("U1")?.source == .system)
    }

    // MARK: Echo

    static func samples(_ url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url).dropFirst(44)
        return data.withUnsafeBytes { raw in
            (0..<(raw.count / 2)).map { Float(Int16(bitPattern: UInt16(raw[2 * $0]) | UInt16(raw[2 * $0 + 1]) << 8)) / 32768 }
        }
    }

    static func write(_ samples: [Float], to url: URL) throws {
        let writer = try WAVFileWriter(url: url, sampleRate: 16_000)
        try writer.append(samples)
        try writer.finish()
    }

    /// Level in dB of `samples` over `ranges` (seconds).
    static func level(_ samples: [Float], in ranges: [TimeRange]) -> Double {
        var sum = 0.0, n = 0
        for range in ranges {
            for i in Int(range.start * 16_000)..<Swift.min(samples.count, Int(range.end * 16_000)) { sum += Double(samples[i] * samples[i]); n += 1 }
        }
        return 10 * log10(sum / Double(Swift.max(1, n)) + 1e-20)
    }

    /// Puts the call on loudspeakers: the microphone stem also hears the Mac audio stem 55 ms late, and the audio is
    /// their sum, as the capture would have written it. Returns the stretches where only the far side speaks.
    static func playThroughSpeakers(_ rig: Rig, _ id: UUID) throws -> [TimeRange] {
        let stems = rig.h.paths.stems(recordingID: id)
        let audio = rig.h.paths.audioURL(fileName: try rig.h.recording(id).audioFileName)
        let system = try samples(stems.system)
        var mic = try samples(stems.mic)
        let delay = 880
        for i in delay..<Swift.min(mic.count, system.count) { mic[i] += 0.6 * system[i - delay] + 0.2 * system[i - delay + 31] }
        try write(mic, to: stems.mic)
        try write(zip(mic, system).map { Swift.max(-1, Swift.min(1, $0 + $1)) }, to: audio)
        let onMic = rig.script.stemSegments(.mic).map(\.0)
        return rig.script.stemSegments(.system).map(\.0).filter { far in !onMic.contains { $0.start < far.end && far.start < $0.end } }
            .map { TimeRange(start: $0.start + 0.3, end: $0.end - 0.3) }.filter { $0.duration > 0.5 }
    }

    /// Issue #35 end to end: on loudspeakers the far side used to be in the recording twice. With the canceller on,
    /// processing takes the Mac's sound out of the microphone first, rebuilds the audio, and embeds the microphone's
    /// speakers from the cleaned stem.
    @Test func aCallOnSpeakersHasItsEchoTakenOutBeforeItIsProcessed() async throws {
        let rig = try await Rig(cancelsEcho: true)
        defer { rig.h.cleanup() }
        let id = try rig.capture(.both)
        let stems = rig.h.paths.stems(recordingID: id)
        let farOnly = try Self.playThroughSpeakers(rig, id)
        #expect(!farOnly.isEmpty)
        let audio = rig.h.paths.audioURL(fileName: try rig.h.recording(id).audioFileName)
        let system = try Self.samples(stems.system)
        let before = try Self.samples(audio)

        let r = try await rig.run(id)
        #expect(r.stage == .ready)
        let after = try Self.samples(audio)
        #expect(after.count == before.count)
        // Where only the far side speaks, what the audio holds besides Mac audio is the echo: it has gone down.
        func extra(_ mix: [Float]) -> Double { Self.level(zip(mix, system).map { $0 - $1 }, in: farOnly) }
        #expect(extra(before) - extra(after) > 10)
        // The far side is still Mac audio's, the room is still the microphone's, now read from the cleaned stem.
        #expect(r.speaker("S2")?.source == .system && r.speaker("S1")?.source == .mic)
        let files = await rig.spy.files(script: rig.script)
        #expect(files["S1"] == stems.cleanedMic.lastPathComponent)
        #expect(files["S2"] == stems.system.lastPathComponent)
        // Every stem file, the cleaned one too, goes when the recording is ready.
        #expect(stems.all.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    /// The same call with the canceller off (as in every fake-engine run): the audio is the one the capture wrote.
    @Test func withTheCancellerOffTheAudioIsLeftAsCaptured() async throws {
        let rig = try await Rig()
        defer { rig.h.cleanup() }
        let id = try rig.capture(.both)
        _ = try Self.playThroughSpeakers(rig, id)
        let audio = rig.h.paths.audioURL(fileName: try rig.h.recording(id).audioFileName)
        let before = try Data(contentsOf: audio)
        let r = try await rig.run(id)
        #expect(r.stage == .ready)
        #expect(try Data(contentsOf: audio) == before)
        let files = await rig.spy.files(script: rig.script)
        #expect(files["S1"] == rig.h.paths.stems(recordingID: id).mic.lastPathComponent)
    }

    /// On headphones the canceller finds nothing, so the audio is byte for byte the capture's.
    @Test func aCallOnHeadphonesIsProcessedAsCaptured() async throws {
        let rig = try await Rig(cancelsEcho: true)
        defer { rig.h.cleanup() }
        var script = rig.script
        script.speakerSources = script.speakerSources.mapValues { $0 == .mixed ? .mic : $0 }   // nobody on both streams
        let id = UUID()
        let file = rig.h.paths.newAudioFileName(for: id)
        try rig.h.store.createRecording(id: id, createdAt: Seeds.Dates.d, audioFileName: file, source: .microphone)
        let audio = rig.h.paths.audioURL(fileName: file)
        let peaks = try SyntheticAudio.write(to: audio, duration: script.duration, segments: script.audioSegments)
        let stems = rig.h.paths.stems(recordingID: id)
        try SyntheticAudio.writeStems(for: script, to: stems)
        try rig.h.store.finishCapture(id: id, audio: CapturedAudio(url: audio, duration: script.duration, marks: [], peaks: peaks,
                                                                  detail: Self.detail(.both), stems: stems), language: .automatic)
        let before = try Data(contentsOf: audio)
        let r = try await rig.run(id)
        #expect(r.stage == .ready)
        #expect(try Data(contentsOf: audio) == before)
    }

    // MARK: Stems

    @Test func stemsGoWithTheAudioAndOrphansAreSwept() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.empty)
        let fm = FileManager.default
        func writeStems(_ id: UUID) throws -> CaptureStems {
            let stems = h.paths.stems(recordingID: id)
            try fm.createDirectory(at: h.paths.stemsDirectory, withIntermediateDirectories: true)
            for stream in CaptureStream.allCases { try Data("RIFF".utf8).write(to: stems.url(stream)) }
            return stems
        }
        func exists(_ stems: CaptureStems) -> [Bool] { CaptureStream.allCases.map { fm.fileExists(atPath: stems.url($0).path) } }

        // Deleting a recording deletes its stems with its audio.
        let deleted = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        let deletedStems = try writeStems(deleted)
        try h.store.delete(id: deleted)
        #expect(exists(deletedStems) == [false, false])

        // A recording still processing keeps its stems; a ready one (stems left by a crash) and a missing one lose
        // theirs, once old enough.
        let processing = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        let processingStems = try writeStems(processing)
        let ready = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        _ = try h.store.applyMatches(id: ready, decisions: [:], policy: .default)
        let readyStems = try writeStems(ready)   // written after the ready save removed the first ones
        let orphanStems = try writeStems(UUID())
        #expect(try h.store.sweepOrphanStems(minimumAge: 3_600, now: Date()) == 0)   // too new
        let removed = try h.store.sweepOrphanAudio(minimumAge: 3_600, now: Date().addingTimeInterval(7_200))
        #expect(removed == 4)
        #expect(exists(processingStems) == [true, true])
        #expect(exists(readyStems) == [false, false] && exists(orphanStems) == [false, false])
    }

    /// `keepStems` (issue #35): the ready save and the sweep leave a ready recording's stems, so a real call can be
    /// studied afterwards. Stems with no recording are still swept, and deleting the recording still deletes them.
    @Test func keptStemsOutliveProcessingButNotTheirRecording() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.empty)
        h.store.keepsStems = true
        let fm = FileManager.default
        func writeStems(_ id: UUID) throws -> CaptureStems {
            let stems = h.paths.stems(recordingID: id)
            try fm.createDirectory(at: h.paths.stemsDirectory, withIntermediateDirectories: true)
            for stream in CaptureStream.allCases { try Data("RIFF".utf8).write(to: stems.url(stream)) }
            return stems
        }
        func exists(_ stems: CaptureStems) -> [Bool] { CaptureStream.allCases.map { fm.fileExists(atPath: stems.url($0).path) } }

        let ready = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        let readyStems = try writeStems(ready)
        _ = try h.store.applyMatches(id: ready, decisions: [:], policy: .default)
        #expect(exists(readyStems) == [true, true])   // the ready save kept them
        let orphanStems = try writeStems(UUID())
        #expect(try h.store.sweepOrphanAudio(minimumAge: 3_600, now: Date().addingTimeInterval(7_200)) == 2)
        #expect(exists(readyStems) == [true, true] && exists(orphanStems) == [false, false])

        try h.store.delete(id: ready)
        #expect(exists(readyStems) == [false, false])
    }

    /// The cleaned microphone and the scratch files of `EchoCleaning` are stems like the others: they go with the
    /// recording, and the sweep takes the ones left by a crash.
    @Test func theCleanedStemAndScratchFilesGoLikeTheOthers() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.empty)
        let fm = FileManager.default
        func writeAll(_ id: UUID) throws -> CaptureStems {
            let stems = h.paths.stems(recordingID: id)
            try fm.createDirectory(at: h.paths.stemsDirectory, withIntermediateDirectories: true)
            for url in stems.all { try Data("RIFF".utf8).write(to: url) }
            return stems
        }
        func left(_ stems: CaptureStems) -> Int { stems.all.filter { fm.fileExists(atPath: $0.path) }.count }

        let deleted = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        let deletedStems = try writeAll(deleted)
        try h.store.delete(id: deleted)
        #expect(left(deletedStems) == 0)

        let processing = try bothRecording(h, ["S1": Self.liamVoice, "S2": Self.karanVoice, "S3": Self.blend])
        let processingStems = try writeAll(processing)
        let orphanStems = try writeAll(UUID())
        #expect(try h.store.sweepOrphanAudio(minimumAge: 3_600, now: Date().addingTimeInterval(7_200)) == 5)
        #expect(left(processingStems) == 5 && left(orphanStems) == 0)
    }

    // MARK: Matching log

    @Test func matchingLogV3CarriesSourcesAndNoNames() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.voiceGroupsCalls)
        let text = try h.store.matchingLog()
        for word in ["Teams", "Tom", "Liam", "Teams call", "You're on mute"] { #expect(!text.contains(word), "log contains \(word)") }
        let log = try MatchLog.decoder().decode(MatchLog.self, from: Data(text.utf8))
        #expect(log.version == 3)
        #expect(log.policy.groupJoinCosine == SampleGroupPolicy.default.joinCosine && log.policy.groupScoring == true)
        #expect(log.policy.sampleCeilingPerChannel == 20 && log.policy.attribution == SourceAttributionPolicy.default)
        let call = try #require(log.recordings.first { $0.id == Seeds.ID.recordingT3 })
        #expect(call.sources == CaptureDetail.Sources.both && call.outputRoute == CaptureDetail.OutputRoute.headphones)
        #expect(call.input == CaptureDetail.Input.micAndSystem)
        #expect(call.speakers.map(\.source) == ["mic", "system"])
        let tom = try #require(log.profiles.first { $0.id == Seeds.ID.tom })
        // Close, Far, On speaker, the Teams call and the Zoom call on this device; the iPad's pair.
        #expect(tom.groupSizesByChannel?[Self.mac] == [3, 3, 2, 2, 1] && tom.groupSizesByChannel?[CaptureChannel.ipad] == [2])
        #expect(tom.trustedGroupsByChannel?[Self.mac] == 5)
        #expect(tom.macAudioByChannel == [Self.mac: 3])
        // Microphone-only recordings carry no sources.
        let a = try #require(log.recordings.first { $0.id == Seeds.ID.recordingA })
        #expect(a.sources == nil && a.outputRoute == nil && a.speakers.allSatisfy { $0.source == nil })
    }

    // MARK: Seed

    @Test func voiceGroupsCallsSeedHasTheCallGroupLabelledTeams() throws {
        let h = try WP3Harness(channel: Self.mac)
        defer { h.cleanup() }
        try h.seed(.voiceGroupsCalls)
        let tom = try #require(try h.profile(named: "Tom"))
        let call = try h.recording(Seeds.ID.recordingT3)
        #expect(call.captureChannel == Self.mac)
        #expect(call.speaker("S2")?.source == .system && call.speaker("S1")?.source == .mic)
        let callSamples = tom.samples.filter { Seeds.ID.tomCallSamples.contains($0.id) }
        #expect(callSamples.count == 2)
        #expect(callSamples.allSatisfy { $0.captureChannel == Self.mac && $0.captureInput == CaptureDetail.Input.systemAudio })
        // The "Teams" label sits on exactly the call group.
        let split = GroupingInput.split(tom, localChannel: Self.mac)
        let groups = SampleGrouping.group(split.items, dimension: SyntheticVoices.dimension)
        let vectors = Dictionary(uniqueKeysWithValues: split.items.map { ($0.id, $0.vector) })
        let resolved = GroupLabelResolver.resolve(groups: groups, memberVectors: vectors, labels: GroupingInput.anchors(tom))
        let teams = try #require(groups.first { resolved.placed[$0.key] == Seeds.ID.teamsLabel })
        #expect(Set(teams.memberIDs) == Set(Seeds.ID.tomCallSamples))
        #expect(groups.filter { $0.channel == Self.mac }.count == 5)
        // The Zoom sample is a group of its own, unlabelled, and also heard through Mac audio.
        let zoom = try #require(groups.first { $0.memberIDs == [Seeds.ID.tomZoomSample] })
        #expect(resolved.placed[zoom.key] == nil)
        #expect(tom.samples.first { $0.id == Seeds.ID.tomZoomSample }?.captureInput == CaptureDetail.Input.systemAudio)
    }
}
