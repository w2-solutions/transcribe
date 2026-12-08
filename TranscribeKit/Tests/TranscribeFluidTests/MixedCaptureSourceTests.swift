#if os(macOS)
import CoreAudio
#endif
import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFluid

/// The Both source over two scripted streams: alignment, the clamped mix, stem bytes, the microphone carrying on after
/// Mac audio is lost, pauses, levels, the detail and which events go through.
@Suite("MixedCaptureSource (scripted streams)")
struct MixedCaptureSourceTests {
    struct Rig {
        let mic: StampedScriptedSource
        let system: StampedScriptedSource
        let mixed: MixedCaptureSource
        let stems: CaptureStems
        let log = DeliveryLog()
    }

    func makeRig(mic: StampedScriptedSource = StampedScriptedSource(),
                 system: StampedScriptedSource = StampedScriptedSource(),
                 micRetry: Duration = .milliseconds(10)) throws -> Rig {
        let dir = try TestAudio.temporaryDirectory()
        let stems = CaptureStems.beside(audioURL: dir.appendingPathComponent("rec.wav"))
        let mixed = MixedCaptureSource(mic: mic, system: system, stems: stems, micRetryDelay: { _ in micRetry })
        return Rig(mic: mic, system: system, mixed: mixed, stems: stems)
    }

    /// Sends both streams' 100 ms chunks alternately, as their callbacks would come: `mic` from `micFrom`, `system`
    /// from `systemFrom`, each `seconds` long.
    func interleave(_ rig: Rig, mic: Float, micFrom: Double, system: Float, systemFrom: Double, seconds: Double) async {
        let n = Int((seconds * 10).rounded())
        let chunk = 1_600
        for k in 0..<n {
            await rig.mic.send([Float](repeating: mic, count: chunk), host: micFrom + 0.1 * Double(k))
            await rig.system.send([Float](repeating: system, count: chunk), host: systemFrom + 0.1 * Double(k))
        }
    }

    func near(_ a: [Float], _ v: Float, _ tolerance: Float = 0.001) -> Bool { a.allSatisfy { abs($0 - v) < tolerance } }

    @Test func alignsMixesAndWritesStemsOfTheSameLength() async throws {
        let rig = try makeRig()
        try await rig.mixed.start(rig.log.sink())
        // Mac audio starts 100 ms after the microphone.
        await interleave(rig, mic: 0.25, micFrom: 100.0, system: 0.5, systemFrom: 100.1, seconds: 1.0)
        await rig.mixed.stop()

        let audio = rig.log.audio
        #expect(audio.count == 17_600)   // 1.1 s: the microphone's second, then Mac audio's last 100 ms
        #expect(near(Array(audio[0..<1_600]), 0.25))
        #expect(near(Array(audio[1_600..<16_000]), 0.75))
        #expect(near(Array(audio[16_000...]), 0.5))

        let micStem = try TestAudio.readSamples(rig.stems.mic)
        let systemStem = try TestAudio.readSamples(rig.stems.system)
        #expect(micStem.count == 17_600 && systemStem.count == 17_600)
        #expect(near(Array(micStem[0..<16_000]), 0.25) && near(Array(micStem[16_000...]), 0))
        #expect(near(Array(systemStem[0..<1_600]), 0) && near(Array(systemStem[1_600...]), 0.5))
        #expect(try TestAudio.headerDataBytes(rig.stems.mic) == 2 * 17_600)
        #expect(await rig.mic.calls == ["start", "stop"])
        #expect(await rig.system.calls == ["start", "stop"])
    }

    @Test func theMixIsClamped() async throws {
        let rig = try makeRig()
        try await rig.mixed.start(rig.log.sink())
        await interleave(rig, mic: 0.8, micFrom: 5.0, system: 0.7, systemFrom: 5.0, seconds: 0.5)
        await interleave(rig, mic: -0.8, micFrom: 5.5, system: -0.7, systemFrom: 5.5, seconds: 0.5)
        await rig.mixed.stop()
        let audio = rig.log.audio
        #expect(audio.count == 16_000)
        #expect(audio[0..<8_000].allSatisfy { $0 == 1 } && audio[8_000...].allSatisfy { $0 == -1 })
    }

    @Test func theMicrophoneCarriesOnAfterMacAudioIsLost() async throws {
        let rig = try makeRig()
        try await rig.mixed.start(rig.log.sink())
        await interleave(rig, mic: 0.25, micFrom: 10.0, system: 0.5, systemFrom: 10.0, seconds: 0.5)
        await rig.system.send(event: .systemAudioLost)
        await rig.system.send(event: .routeLost)              // a second loss is not reported again
        await rig.system.send([Float](repeating: 0.9, count: 1_600), host: 10.5)   // ignored once lost
        for k in 0..<5 { await rig.mic.send([Float](repeating: 0.25, count: 1_600), host: 10.5 + 0.1 * Double(k)) }
        await rig.mixed.stop()

        #expect(rig.log.events == [.systemAudioLost])
        #expect(await rig.mixed.isSystemLost)
        let audio = rig.log.audio
        #expect(audio.count == 16_000)
        #expect(near(Array(audio[0..<8_000]), 0.75) && near(Array(audio[8_000...]), 0.25))
        let systemStem = try TestAudio.readSamples(rig.stems.system)
        #expect(systemStem.count == 16_000 && near(Array(systemStem[8_000...]), 0))
    }

    /// Review 2026-11-26: Mac audio that comes back after it was lost (a later device change rebuilt it) is mixed in
    /// again, placed by its host time; the event is passed on.
    @Test func macAudioThatComesBackIsMixedInAgain() async throws {
        let rig = try makeRig()
        try await rig.mixed.start(rig.log.sink())
        await interleave(rig, mic: 0.25, micFrom: 10.0, system: 0.5, systemFrom: 10.0, seconds: 0.5)
        await rig.system.send(event: .systemAudioLost)
        for k in 0..<5 { await rig.mic.send([Float](repeating: 0.25, count: 1_600), host: 10.5 + 0.1 * Double(k)) }
        await rig.system.send(event: .systemAudioRestored)
        #expect(await eventually { await !rig.mixed.isSystemLost })
        await interleave(rig, mic: 0.25, micFrom: 11.0, system: 0.5, systemFrom: 11.0, seconds: 0.5)
        await rig.mixed.stop()

        #expect(rig.log.events == [.systemAudioLost, .systemAudioRestored])
        let audio = rig.log.audio
        #expect(audio.count == 24_000)
        #expect(near(Array(audio[0..<8_000]), 0.75) && near(Array(audio[8_000..<16_000]), 0.25)
                && near(Array(audio[16_000...]), 0.75))
        let systemStem = try TestAudio.readSamples(rig.stems.system)
        #expect(systemStem.count == 24_000 && near(Array(systemStem[8_000..<16_000]), 0) && near(Array(systemStem[16_000...]), 0.5))
    }

    /// A lost Mac audio is still paused with the recording (so it stops trying to come back) and tried again on resume.
    @Test func aLostMacAudioIsPausedAndResumedWithTheRecording() async throws {
        let rig = try makeRig()
        try await rig.mixed.start(rig.log.sink())
        await rig.system.send(event: .systemAudioLost)
        #expect(await eventually { await rig.mixed.isSystemLost })
        await rig.mixed.pause()
        try await rig.mixed.resume()
        await rig.mixed.stop()
        #expect(await rig.system.calls == ["start", "pause", "resume", "stop"])
        #expect(rig.log.events == [.systemAudioLost])
    }

    @Test func macAudioThatCannotStartLeavesAMicrophoneRecording() async throws {
        let rig = try makeRig(system: StampedScriptedSource(failStart: true))
        try await rig.mixed.start(rig.log.sink())
        for k in 0..<5 { await rig.mic.send([Float](repeating: 0.25, count: 1_600), host: 1.0 + 0.1 * Double(k)) }
        await rig.mixed.stop()
        #expect(rig.log.events == [.systemAudioLost])
        #expect(rig.log.audio.count == 8_000 && near(rig.log.audio, 0.25))
        #expect(near(try TestAudio.readSamples(rig.stems.system), 0))
    }

    @Test func aMicrophoneThatCannotStartFailsAndLeavesNoStems() async throws {
        let rig = try makeRig(mic: StampedScriptedSource(failStart: true))
        await #expect(throws: EngineError.failed("Could not start")) { try await rig.mixed.start(rig.log.sink()) }
        #expect(await rig.system.calls.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: rig.stems.mic.path))
        #expect(!FileManager.default.fileExists(atPath: rig.stems.system.path))
    }

    @Test func aPauseLeavesNoZerosAndAMacAudioThatCannotResumeIsLost() async throws {
        let rig = try makeRig(system: StampedScriptedSource(failResume: true))
        try await rig.mixed.start(rig.log.sink())
        await interleave(rig, mic: 0.25, micFrom: 50.0, system: 0.5, systemFrom: 50.0, seconds: 0.5)
        await rig.mixed.pause()
        #expect(await rig.mic.send([Float](repeating: 0.9, count: 1_600), host: 50.5) == false)
        try await rig.mixed.resume()
        // A minute later on the host clock: the timeline goes on where it stopped.
        for k in 0..<5 { await rig.mic.send([Float](repeating: 0.25, count: 1_600), host: 110.0 + 0.1 * Double(k)) }
        await rig.mixed.stop()
        #expect(rig.log.events == [.systemAudioLost])
        let audio = rig.log.audio
        #expect(audio.count == 16_000)
        #expect(near(Array(audio[0..<8_000]), 0.75) && near(Array(audio[8_000...]), 0.25))
        #expect(await rig.mic.calls == ["start", "pause", "resume", "stop"])
        #expect(await rig.system.calls == ["start", "pause", "resume", "stop"])
    }

    @Test func eachStreamHasItsOwnLevel() async throws {
        let rig = try makeRig()
        try await rig.mixed.start(rig.log.sink())
        await interleave(rig, mic: 0.5, micFrom: 1.0, system: 0, systemFrom: 1.0, seconds: 0.5)
        // The consumer runs on its own: wait until it has metered what was sent.
        #expect(await eventually { (await rig.mixed.streamLevels())?.mic ?? 0 > 0.8 })
        #expect(await rig.mixed.streamLevels()?.system == 0)
        await rig.mixed.stop()
    }

    @Test func theDetailNamesBothAndMacAudiosRoute() async throws {
        let micDetail = CaptureDetail(hardwareModel: "Mac15,3", input: CaptureDetail.Input.builtInMic, inputName: "MacBook Pro Microphone")
        var systemDetail = CaptureDetail(hardwareModel: "Mac15,3", input: CaptureDetail.Input.systemAudio,
                                         sources: CaptureDetail.Sources.system, outputRoute: CaptureDetail.OutputRoute.headphones)
        systemDetail.routeChanged = true
        let rig = try makeRig(mic: StampedScriptedSource(detail: micDetail), system: StampedScriptedSource(detail: systemDetail))
        let detail = try #require(await rig.mixed.captureDetail())
        #expect(detail.input == CaptureDetail.Input.micAndSystem)
        #expect(detail.sources == CaptureDetail.Sources.both)
        #expect(detail.outputRoute == CaptureDetail.OutputRoute.headphones)
        #expect(detail.inputName == "MacBook Pro Microphone" && detail.routeChanged)
    }

    @Test func eventsThatGoThrough() async throws {
        let rig = try makeRig()
        try await rig.mixed.start(rig.log.sink())
        await rig.mic.send(event: .routeLost)                   // 2026-12-08: Mac audio carries on
        await rig.system.send(event: .interrupted)              // only the microphone's session is interrupted
        await rig.system.send(event: .systemAudioSilent)
        await rig.system.send(event: .systemAudioMuted)
        await rig.system.send(event: .systemAudioUnmuted)
        await rig.mic.send(event: .interrupted)
        await rig.mixed.stop()
        #expect(rig.log.events.first == .microphoneLost)
        #expect(rig.log.events.filter { $0 != .microphoneLost && $0 != .microphoneRestored }
                == [.systemAudioSilent, .systemAudioMuted, .systemAudioUnmuted, .interrupted])
    }

    /// 2026-12-08: a microphone lost in a Both recording (a Bluetooth headset a call app switched to call mode) leaves
    /// Mac audio recording, filled with zeros for the microphone; it is tried again and, once back, placed by its host
    /// time again.
    @Test func macAudioCarriesOnWhileTheMicrophoneIsLostAndItComesBack() async throws {
        let rig = try makeRig(mic: StampedScriptedSource(failResume: true))
        try await rig.mixed.start(rig.log.sink())
        await interleave(rig, mic: 0.25, micFrom: 10.0, system: 0.5, systemFrom: 10.0, seconds: 0.5)
        await rig.mic.send(event: .routeLost)
        #expect(await eventually { await rig.mixed.isMicrophoneLost })
        await rig.system.sendConstant(0.5, seconds: 0.5, from: 10.5)
        #expect(await eventually { await rig.mic.calls.filter { $0 == "resume" }.count >= 2 })   // tried, still gone
        #expect(await rig.mixed.isMicrophoneLost)
        await rig.mic.setFailResume(false)
        #expect(await eventually { await !rig.mixed.isMicrophoneLost })
        await interleave(rig, mic: 0.25, micFrom: 11.0, system: 0.5, systemFrom: 11.0, seconds: 0.5)
        await rig.mixed.stop()

        #expect(rig.log.events == [.microphoneLost, .microphoneRestored])
        let audio = rig.log.audio
        #expect(audio.count == 24_000)
        #expect(near(Array(audio[0..<8_000]), 0.75) && near(Array(audio[8_000..<16_000]), 0.5)
                && near(Array(audio[16_000...]), 0.75))
        let micStem = try TestAudio.readSamples(rig.stems.mic)
        #expect(micStem.count == 24_000 && near(Array(micStem[8_000..<16_000]), 0) && near(Array(micStem[16_000...]), 0.25))
    }

    /// With Mac audio lost too, nothing is left to record: the lost route pauses the recording, as before, whichever
    /// of the two went first.
    @Test func losingBothStreamsIsALostRoute() async throws {
        let micFirst = try makeRig(mic: StampedScriptedSource(failResume: true))
        try await micFirst.mixed.start(micFirst.log.sink())
        await micFirst.mic.send(event: .routeLost)
        await micFirst.system.send(event: .systemAudioLost)
        #expect(await eventually { await micFirst.mixed.isSystemLost })
        await micFirst.mixed.stop()
        #expect(micFirst.log.events == [.microphoneLost, .routeLost])

        let systemFirst = try makeRig()
        try await systemFirst.mixed.start(systemFirst.log.sink())
        await systemFirst.system.send(event: .systemAudioLost)
        await systemFirst.mic.send(event: .routeLost)
        #expect(await eventually { await systemFirst.mixed.isMicrophoneLost })
        await systemFirst.mixed.stop()
        #expect(systemFirst.log.events == [.systemAudioLost, .routeLost])
        #expect(await systemFirst.mic.calls == ["start", "stop"])   // nothing to carry on with: no tries
    }

    /// A pause stops the tries; a resume tries the microphone itself and, still gone, leaves Mac audio recording and
    /// goes on trying.
    @Test func aPauseStopsTheMicrophoneTriesAndAResumeCarriesOnWithMacAudio() async throws {
        let rig = try makeRig(mic: StampedScriptedSource(failResume: true))
        try await rig.mixed.start(rig.log.sink())
        await rig.mic.send(event: .routeLost)
        #expect(await eventually { await rig.mic.calls.contains("resume") })
        await rig.mixed.pause()
        try await Task.sleep(for: .milliseconds(50))                 // a try already under way ends
        let triesAtPause = await rig.mic.calls.count
        try await Task.sleep(for: .milliseconds(150))
        #expect(await rig.mic.calls.count == triesAtPause)          // no try while paused
        try await rig.mixed.resume()                                // the microphone fails: no throw
        #expect(await rig.mixed.isMicrophoneLost)
        await rig.mic.setFailResume(false)
        #expect(await eventually { await !rig.mixed.isMicrophoneLost })
        await rig.mixed.stop()
        #expect(rig.log.events == [.microphoneLost, .microphoneRestored])
    }

    /// A microphone that cannot resume after a user's pause: Mac audio records, the microphone is lost and tried again.
    /// With Mac audio lost as well, the resume throws, so the recording stays paused.
    @Test func aMicrophoneThatCannotResumeLeavesMacAudioUnlessThatIsLostToo() async throws {
        let rig = try makeRig(mic: StampedScriptedSource(failResume: true), micRetry: .seconds(60))
        try await rig.mixed.start(rig.log.sink())
        await rig.mixed.pause()
        try await rig.mixed.resume()
        #expect(await eventually { await rig.mixed.isMicrophoneLost })
        await rig.system.sendConstant(0.5, seconds: 0.5, from: 20.0)
        #expect(await eventually { rig.log.audio.count == 8_000 })
        #expect(near(rig.log.audio, 0.5))
        await rig.mixed.stop()
        #expect(rig.log.events == [.microphoneLost])

        let both = try makeRig(mic: StampedScriptedSource(failResume: true))
        try await both.mixed.start(both.log.sink())
        await both.system.send(event: .systemAudioLost)
        #expect(await eventually { await both.mixed.isSystemLost })
        await both.mixed.pause()
        await #expect(throws: EngineError.failed("Could not resume")) { try await both.mixed.resume() }
        await both.mixed.stop()
        #expect(both.log.events == [.systemAudioLost])
    }

    /// 2026-12-01: unmuted is a note only, never `systemAudioRestored`: a lost Mac audio stays lost (filled with zeros,
    /// not mixed in again).
    @Test func unmutedNeverRestoresALostMacAudio() async throws {
        let rig = try makeRig()
        try await rig.mixed.start(rig.log.sink())
        await rig.system.send(event: .systemAudioLost)
        await rig.system.send(event: .systemAudioUnmuted)
        await rig.mixed.stop()
        #expect(await rig.mixed.isSystemLost)
        #expect(rig.log.events == [.systemAudioLost, .systemAudioUnmuted])
    }
}

@Suite("FluidLiveRecording with Mac audio")
struct FluidLiveRecordingMacAudioTests {
    @Test func aBothRecordingTicksWithBothLevelsAndReturnsItsStems() async throws {
        let dir = try TestAudio.temporaryDirectory()
        let url = dir.appendingPathComponent("rec.wav")
        let stems = CaptureStems(mic: dir.appendingPathComponent("s/rec.mic.wav"), system: dir.appendingPathComponent("s/rec.system.wav"))
        let mic = StampedScriptedSource(detail: CaptureDetail(hardwareModel: "Mac15,3", input: CaptureDetail.Input.builtInMic))
        let system = StampedScriptedSource()
        let source = MixedCaptureSource(mic: mic, system: system, stems: stems)
        let request = RecordingRequest(audioURL: url, liveText: false, language: .automatic, sources: .both, stems: stems)
        let recording = FluidLiveRecording(request: request, source: source, liveModels: { nil }, freeBytes: { _ in 10_000_000_000 })
        let events = collectEvents(recording.events)
        try await recording.start()
        for k in 0..<10 {
            await mic.send([Float](repeating: 0.5, count: 1_600), host: 1.0 + 0.1 * Double(k))
            await system.send([Float](repeating: 0.01, count: 1_600), host: 1.0 + 0.1 * Double(k))
        }
        let audio = try await recording.stop()

        #expect(audio.stems == stems)
        #expect(audio.detail?.sources == CaptureDetail.Sources.both && audio.detail?.input == CaptureDetail.Input.micAndSystem)
        #expect(abs(audio.duration - 1.0) < 1e-9)
        #expect(try TestAudio.readSamples(stems.mic).count == 16_000)
        #expect(try TestAudio.readSamples(stems.system).count == 16_000)
        let ticks = await events.value.compactMap { e -> (Float, Float?)? in
            if case .tick(_, let level, let systemLevel) = e { return (level, systemLevel) } else { return nil }
        }
        #expect(ticks.count == 20)
        #expect(ticks.allSatisfy { $0.1 != nil })
        #expect(ticks.last.map { $0.0 > 0.8 && ($0.1 ?? 1) < 0.5 } == true)   // the microphone is louder than Mac audio
    }

    @Test func macAudioLostPausesAMacAudioOnlyRecordingAndIsANoticeInBoth() async throws {
        for (sources, expected) in [(CaptureSources.macAudio, RecordingEvent.paused(.routeLost)),
                                    (.both, .notice(.systemAudioLost))] {
            let url = try TestAudio.temporaryDirectory().appendingPathComponent("rec.wav")
            let source = ScriptedCaptureSource()
            let request = RecordingRequest(audioURL: url, liveText: false, language: .automatic, sources: sources)
            let recording = FluidLiveRecording(request: request, source: source, liveModels: { nil })
            let events = collectEvents(recording.events)
            try await recording.start()
            await source.send(event: .systemAudioSilent)
            await source.send(event: .systemAudioLost)
            // Audio sent after the events: once it is written, the consumer has handled them (in order).
            await source.send([Float](repeating: 0.1, count: 1_600))
            if sources == .macAudio {
                #expect(await eventually { await source.calls.contains("pause") })
            } else {
                #expect(await eventually { await recording.capturedDuration >= 0.1 })
            }
            let audio = try await recording.stop()
            let states = await events.value.filter { if case .tick = $0 { false } else { true } }
            #expect(states == [.liveTextUnavailable(.modelsNotReady), .notice(.systemAudioSilent), expected], "\(sources)")
            #expect(await source.calls.contains("pause") == (sources == .macAudio))
            // The scripted source reports no detail: the recording still names what it captured.
            #expect(audio.detail?.sources == sources.detailValue && audio.detail?.input == sources.detailInput)
        }
    }

    /// 2026-12-08: the microphone lost and back in a Both recording are notes only; the recording never pauses.
    @Test func microphoneLostAndBackAreNotesInBoth() async throws {
        let url = try TestAudio.temporaryDirectory().appendingPathComponent("rec.wav")
        let source = ScriptedCaptureSource()
        let request = RecordingRequest(audioURL: url, liveText: false, language: .automatic, sources: .both)
        let recording = FluidLiveRecording(request: request, source: source, liveModels: { nil })
        let events = collectEvents(recording.events)
        try await recording.start()
        await source.send(event: .microphoneLost)
        await source.send(event: .microphoneRestored)
        await source.send([Float](repeating: 0.1, count: 1_600))
        #expect(await eventually { await recording.capturedDuration >= 0.1 })
        _ = try await recording.stop()
        let states = await events.value.filter { if case .tick = $0 { false } else { true } }
        #expect(states == [.liveTextUnavailable(.modelsNotReady), .notice(.microphoneLost), .notice(.microphoneRestored)])
        #expect(await !source.calls.contains("pause"))
    }

    /// Review 2026-11-26: Mac audio back in a Both recording clears the lost note; in Mac audio only it comes back
    /// through `resume()`, so nothing more is said.
    @Test func macAudioBackClearsTheLostNoteInBoth() async throws {
        for sources in [CaptureSources.both, .macAudio] {
            let url = try TestAudio.temporaryDirectory().appendingPathComponent("rec.wav")
            let source = ScriptedCaptureSource()
            let request = RecordingRequest(audioURL: url, liveText: false, language: .automatic, sources: sources)
            let recording = FluidLiveRecording(request: request, source: source, liveModels: { nil })
            let events = collectEvents(recording.events)
            try await recording.start()
            if sources == .both { await source.send(event: .systemAudioLost) }
            await source.send(event: .systemAudioRestored)
            await source.send([Float](repeating: 0.1, count: 1_600))
            #expect(await eventually { await recording.capturedDuration >= 0.1 })
            _ = try await recording.stop()
            let notices = await events.value.filter { if case .notice = $0 { true } else { false } }
            let expected: [RecordingEvent] = sources == .both ? [.notice(.systemAudioLost), .notice(.systemAudioRestored)] : []
            #expect(notices == expected, "\(sources)")
        }
    }

    /// 2026-12-01: a muted output is a note in either mode, never a pause, and unmuted takes it away.
    @Test func mutedAndUnmutedAreNotesInEitherMode() async throws {
        for sources in [CaptureSources.both, .macAudio] {
            let url = try TestAudio.temporaryDirectory().appendingPathComponent("rec.wav")
            let source = ScriptedCaptureSource()
            let request = RecordingRequest(audioURL: url, liveText: false, language: .automatic, sources: sources)
            let recording = FluidLiveRecording(request: request, source: source, liveModels: { nil })
            let events = collectEvents(recording.events)
            try await recording.start()
            await source.send(event: .systemAudioMuted)
            await source.send(event: .systemAudioUnmuted)
            await source.send([Float](repeating: 0.1, count: 1_600))
            #expect(await eventually { await recording.capturedDuration >= 0.1 })
            _ = try await recording.stop()
            let states = await events.value.filter { if case .tick = $0 { false } else { true } }
            #expect(states == [.liveTextUnavailable(.modelsNotReady), .notice(.systemAudioMuted), .notice(.systemAudioUnmuted)],
                    "\(sources)")
            #expect(await !source.calls.contains("pause"))
        }
    }

    /// Review 2026-11-26: a Mac-audio-only recording whose resume fails (the output is not back) stays paused with
    /// "Mac audio stopped" and can be resumed again; any other recording still ends.
    /// 2026-12-08: a Both resume that throws (the microphone gone and Mac audio lost too) stays paused the same way.
    @Test func aMacAudioOnlyResumeThatFailsStaysPaused() async throws {
        for sources in [CaptureSources.macAudio, .both, .microphone] {
            let url = try TestAudio.temporaryDirectory().appendingPathComponent("rec.wav")
            let source = ScriptedCaptureSource()
            let request = RecordingRequest(audioURL: url, liveText: false, language: .automatic, sources: sources)
            let recording = FluidLiveRecording(request: request, source: source, liveModels: { nil })
            let events = collectEvents(recording.events)
            try await recording.start()
            await recording.pause()
            await source.setFailResume(true)
            await recording.resume()
            if sources != .microphone {
                // Paused again, so a lost Mac audio stops retrying until the user resumes.
                #expect(await source.calls == ["start", "pause", "resume", "pause"])
                await source.setFailResume(false)
                await recording.resume()
                await source.send([Float](repeating: 0.1, count: 1_600))
                #expect(await eventually { await recording.capturedDuration >= 0.1 })
            }
            _ = try? await recording.stop()
            let states = await events.value.filter { if case .tick = $0 { false } else { true } }
            let expected: [RecordingEvent] = sources != .microphone
                ? [.liveTextUnavailable(.modelsNotReady), .paused(.user), .paused(.routeLost), .resumed]
                : [.liveTextUnavailable(.modelsNotReady), .paused(.user), .endedBySystem(.failed("Could not resume Mac audio"))]
            #expect(states == expected, "\(sources)")
        }
    }

    @Test func aMicrophoneRecordingsDetailIsLeftAsTheMicrophoneReportsIt() {
        let mic = CaptureDetail(hardwareModel: "Mac15,3", input: CaptureDetail.Input.builtInMic)
        #expect(FluidLiveRecording.detail(mic, sources: .microphone) == mic)
        #expect(FluidLiveRecording.detail(nil, sources: .microphone) == nil)
        #expect(FluidLiveRecording.detail(mic, sources: .both)?.input == CaptureDetail.Input.builtInMic)
        #expect(FluidLiveRecording.detail(nil, sources: .macAudio)?.input == CaptureDetail.Input.systemAudio)
    }

    @Test func discardingABothRecordingDeletesItsStems() async throws {
        let dir = try TestAudio.temporaryDirectory()
        let url = dir.appendingPathComponent("rec.wav")
        let stems = CaptureStems.beside(audioURL: url)
        let mic = StampedScriptedSource(), system = StampedScriptedSource()
        let request = RecordingRequest(audioURL: url, liveText: false, language: .automatic, sources: .both)
        let recording = FluidLiveRecording(request: request, source: MixedCaptureSource(mic: mic, system: system, stems: stems),
                                           liveModels: { nil }, freeBytes: { _ in 10_000_000_000 })
        try await recording.start()
        await mic.send([Float](repeating: 0.2, count: 1_600), host: 1)
        await system.send([Float](repeating: 0.2, count: 1_600), host: 1)
        #expect(FileManager.default.fileExists(atPath: stems.mic.path))
        await recording.discard()
        for url in [url, stems.mic, stems.system] { #expect(!FileManager.default.fileExists(atPath: url.path)) }
    }

    #if os(macOS)
    @Test func outputRoutes() {
        let fourCC = SystemOutputRoute.fourCC
        #expect(SystemOutputRoute.route(transportType: kAudioDeviceTransportTypeBuiltIn, dataSource: fourCC("ispk")) == "builtInSpeaker")
        #expect(SystemOutputRoute.route(transportType: kAudioDeviceTransportTypeBuiltIn, dataSource: fourCC("hdpn")) == "headphones")
        #expect(SystemOutputRoute.route(transportType: kAudioDeviceTransportTypeBuiltIn, dataSource: nil) == "builtInSpeaker")
        #expect(SystemOutputRoute.route(transportType: kAudioDeviceTransportTypeBluetooth, dataSource: nil) == "bluetooth")
        #expect(SystemOutputRoute.route(transportType: kAudioDeviceTransportTypeBluetoothLE, dataSource: nil) == "bluetooth")
        #expect(SystemOutputRoute.route(transportType: kAudioDeviceTransportTypeHDMI, dataSource: nil) == "other")
        #expect(SystemOutputRoute.route(transportType: nil, dataSource: nil) == "other")
        #expect(fourCC("hdpn") == 0x6864_706E)
    }

    /// The route follows where the playing apps send their sound: on 2026-12-01 a call app played to a USB headset
    /// while macOS's default output stayed on the speakers (where a browser tab held its output open), and the old
    /// check (the default output alone) said speakers.
    @Test func outputRouteFollowsThePlayingApps() {
        typealias Device = SystemOutputRoute.Device
        typealias Player = SystemOutputRoute.Player
        let speakers = Device(transportType: kAudioDeviceTransportTypeBuiltIn, dataSource: SystemOutputRoute.fourCC("ispk"))
        let jack = Device(transportType: kAudioDeviceTransportTypeBuiltIn, dataSource: SystemOutputRoute.fourCC("hdpn"))
        let usbHeadset = Device(transportType: kAudioDeviceTransportTypeUSB, dataSource: nil)
        let bluetooth = Device(transportType: kAudioDeviceTransportTypeBluetooth, dataSource: nil)
        func call(_ devices: Device...) -> Player { Player(records: true, devices: devices) }
        func player(_ devices: Device...) -> Player { Player(records: false, devices: devices) }
        func route(_ players: [Player], _ defaultOutput: Device?) -> String {
            SystemOutputRoute.route(players: players, defaultOutput: defaultOutput)
        }

        #expect(route([call(usbHeadset), player(speakers)], speakers) == "other", "the call's headset decides")
        #expect(route([player(usbHeadset)], speakers) == "other", "an app's headset, not the idle default output")
        #expect(route([player(bluetooth)], speakers) == "bluetooth")
        #expect(route([player(jack)], speakers) == "headphones")
        #expect(route([player(usbHeadset), player(speakers)], usbHeadset) == "builtInSpeaker", "no call: any app on the speakers")
        #expect(route([call(speakers), call(usbHeadset)], usbHeadset) == "builtInSpeaker", "a call on the speakers")
        #expect(route([], speakers) == "builtInSpeaker", "nothing playing: the default output decides")
        #expect(route([], usbHeadset) == "other")
        #expect(route([], nil) == "other")
        #expect(route([call(.unreadable)], speakers) == "builtInSpeaker", "an unreadable device counts as the default output")
        #expect(route([player(.unreadable, bluetooth)], jack) == "headphones")
    }
    #endif

    @Test func theEngineRecordsMacAudioWithoutTheMicrophoneAndPassesTheStems() async throws {
        let made = Mutex<[(CaptureSources, CaptureStems)]>([])
        let engine = FluidSpeechEngine(modelsRoot: try TestAudio.temporaryDirectory(), captureFactory: { ScriptedCaptureSource() },
                                       sourceFactory: { sources, stems in
                                           made.withLock { $0.append((sources, stems)) }
                                           return ScriptedCaptureSource()
                                       })
        #expect(engine.systemAudioAvailable)
        let url = try TestAudio.temporaryDirectory().appendingPathComponent("r.wav")
        // Mac audio alone never asks for the microphone, whatever this test process's permission is.
        let recording = try await engine.startRecording(RecordingRequest(audioURL: url, liveText: false, language: .automatic,
                                                                         sources: .macAudio))
        _ = try await recording.stop()
        let calls = made.withLock { $0 }
        #expect(calls.count == 1 && calls.first?.0 == .macAudio && calls.first?.1 == CaptureStems.beside(audioURL: url))
    }
}

#if os(macOS)
/// The real Core Audio process tap, for a person at the Mac: `TRANSCRIBE_MAC_AUDIO_LIVE=1 swift test --filter
/// RealMacAudioTests`. It records 2 s of whatever the Mac plays. The first run makes macOS ask the terminal for "System
/// Audio Recording"; if access is refused the tap delivers only silence, which this test reports but does not fail on.
/// Never run by agents or CI.
@Suite("Real Mac audio (gated)", .enabled(if: ProcessInfo.processInfo.environment["TRANSCRIBE_MAC_AUDIO_LIVE"] == "1"))
struct RealMacAudioTests {
    @Test func theTapDeliversAboutTwoSecondsOfAudio() async throws {
        let capture = SystemAudioCapture()
        let log = DeliveryLog()
        try await capture.start(log.sink())
        try await Task.sleep(for: .seconds(2))
        await capture.stop()
        let audio = log.audio
        let detail = await capture.captureDetail()
        print("Mac audio: \(audio.count) samples, peak \(audio.map(abs).max() ?? 0), events \(log.events), " +
              "route \(detail?.outputRoute ?? "?")")
        #expect(audio.count > 24_000 && audio.count < 40_000)
        #expect(detail?.input == CaptureDetail.Input.systemAudio && detail?.sources == CaptureDetail.Sources.system)
    }
}
#endif
