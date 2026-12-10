import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The unsaved buffer never becomes a recording, never syncs and teaches no voices; listening never holds up
/// processing.
@Suite("Always-on: privacy")
@MainActor
struct AlwaysOnPrivacyTests {
    @Test func bufferNeverMakesARow() async throws {
        let rig = try await AlwaysOnRig(platform: .mac, modelsReady: true)
        defer { rig.cleanUp() }
        await rig.listen()
        // Past the rolling hour, so the heartbeat prunes too (90 minutes until 2026-12-10: each minute of synthetic
        // audio costs about 0.1 s in a debug build, and the extra half hour proved nothing more).
        await rig.pushMinutes(61)
        rig.controller.heartbeat()
        #expect(try rig.recordings().isEmpty)
        #expect(rig.audioFiles().isEmpty, "nothing in Audio/")
        #expect(!rig.segments.isEmpty)
        #expect(await rig.fake.callCount("transcribe") == 0, "no model work on the buffer")
        #expect(await rig.fake.callCount("startRecording") == 0)
    }

    @Test func bufferNeverSyncs() async throws {
        let cloud = FakeCloud()
        let clock = TestClock()
        await cloud.setNow { clock.date }
        let device = try FakeDevice("A", cloud: cloud, channel: CaptureChannel.iphone, clock: clock, audio: true,
                                    platform: .iPhone)
        defer { device.cleanup() }
        let rig = try await AlwaysOnRig(modelsReady: true, clock: clock, paths: device.paths, store: device.store,
                                        container: device.container, settings: device.settings)
        await device.sync.enable()
        await rig.listen()
        await rig.pushMinutes(3)
        await settleAudio([device])
        #expect(await cloud.records(account: "account-1").isEmpty, "no record while only the buffer exists")
        #expect(await cloud.audio(account: "account-1").isEmpty, "no blob either")

        let toast = await rig.controller.save(.all(minutes: 4))
        let id = try #require(toast.recordingID)
        #expect(await rig.waitFor { device.recording(id)?.stage == .ready })
        await settleAudio([device])
        let names = Set(await cloud.records(account: "account-1").keys)
        #expect(names.filter { $0.hasPrefix("rec.") } == ["rec.\(id.uuidString)"], "only the saved recording")
        #expect(Set(await cloud.audio(account: "account-1").keys) == [id])
        _ = await rig.controller.disable()
    }

    @Test func bufferTeachesNoVoices() async throws {
        let rig = try await AlwaysOnRig(modelsReady: true, script: .knownVoices)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(5)
        let context = rig.container.mainContext
        #expect(try context.fetchCount(FetchDescriptor<VoiceSample>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<VoiceNegative>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<VoiceProfile>()) == 0)
        #expect(try rig.store.matchCohort(modelKey: EmbeddingModelID.fake.key, excludingRecording: UUID()).isEmpty)
        #expect(await rig.fake.callCount("embedVoice") == 0)
    }

    @Test func processingRunsWhileListening() async throws {
        let rig = try await AlwaysOnRig(modelsReady: true)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.push(5)
        // A queued import, processed while always-on listens.
        let id = UUID()
        let file = rig.paths.newAudioFileName(for: id)
        let script = rig.fake.script
        try rig.store.createRecording(id: id, createdAt: rig.clock.date, audioFileName: file, source: .imported)
        let peaks = try SyntheticAudio.write(to: rig.paths.audioURL(fileName: file), duration: script.duration,
                                             segments: script.audioSegments)
        try rig.store.finishCapture(id: id, audio: CapturedAudio(url: rig.paths.audioURL(fileName: file),
                                                                 duration: script.duration, marks: [], peaks: peaks),
                                    language: .automatic)
        await rig.coordinator.enqueue(id)
        #expect(await rig.waitFor { (try? rig.store.recording(id).stage) == .ready })
        let paused = rig.published.all.contains { $0.recordingID == id && $0.phase == .queued(.pausedForRecording) }
        #expect(!paused, "listening never pauses processing")
        #expect(rig.controller.status == .listening)
        #expect(rig.captures.open.count == 1)
    }
}
