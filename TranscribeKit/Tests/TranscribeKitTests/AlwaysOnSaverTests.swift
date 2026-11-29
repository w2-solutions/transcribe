import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

@Suite("Always-on: saving")
@MainActor
struct AlwaysOnSaverTests {
    /// The setting on and the buffer prepared, with no capture running (a save reads the files only).
    func ready(_ rig: AlwaysOnRig) {
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
    }

    func recording(_ rig: AlwaysOnRig, _ id: UUID?) throws -> Recording {
        let id = try #require(id)
        return try #require(try rig.recordings().first { $0.id == id })
    }

    /// The PCM bytes of frames `[first, first + count)` of a segment file.
    func pcm(_ rig: AlwaysOnRig, _ piece: SpanPiece) throws -> Data {
        let data = try Data(contentsOf: rig.dir.appendingPathComponent(piece.name))
        let start = AlwaysOnBuffer.headerBytes + 2 * piece.firstFrame
        return data.subdata(in: start ..< start + 2 * piece.frameCount)
    }

    /// The panel's typed save: any number of minutes up to what the buffer holds, and the whole reach as All.
    @Test func aTypedNumberOfMinutesSavesExactlyThatMuch() async throws {
        let rig = try await AlwaysOnRig(modelsReady: true)
        defer { rig.cleanUp() }
        let now = rig.clock.date
        try AlwaysOnSeed.writeBuffer(minutes: 20, endingAt: now, directory: rig.dir)
        ready(rig)
        let choices = rig.controller.saveChoiceValues
        #expect(choices == [.last(5), .last(15), .all(20)])

        guard case .valid(let seven) = CustomSave.resolve("7", choices: choices) else {
            Issue.record("7 of 20 minutes can be saved"); return
        }
        let toast = await rig.controller.save(seven)
        #expect(toast.kind == .saved(.last(7)))
        #expect(abs(toast.audioSeconds - 420) < 0.01 && toast.missedSeconds < 0.01)
        #expect(toast.copy(platform: .iPhone).text == "Saved the last 7 min")
        let r = try recording(rig, toast.recordingID)
        #expect(abs(r.duration - 420) < 0.01)
        #expect(abs(r.createdAt.timeIntervalSince(now.addingTimeInterval(-420))) < 0.01)
        #expect(r.sourceRaw == RecordingSource.alwaysOn.rawValue)

        guard case .valid(let whole) = CustomSave.resolve("20", choices: choices) else {
            Issue.record("the whole 20 minutes can be saved"); return
        }
        let all = await rig.controller.save(whole)
        #expect(all.kind == .saved(.all(20)))
        #expect(abs(all.audioSeconds - 1200) < 0.01 && all.missedSeconds < 0.01)
        #expect(CustomSave.resolve("21", choices: choices) == .tooLong(max: 20))
    }

    @Test func savingTheLastFiveMinutesAcrossAGapMakesOneRecording() async throws {
        let rig = try await AlwaysOnRig(modelsReady: true)
        defer { rig.cleanUp() }
        let now = rig.clock.date
        // 7 min ending 3 min ago, a 2 min gap, then the last minute: a 10 min buffer.
        try AlwaysOnSeed.writeBuffer(minutes: 7, endingAt: now.addingTimeInterval(-180), directory: rig.dir)
        try AlwaysOnSeed.writeBuffer(minutes: 1, endingAt: now, directory: rig.dir)
        ready(rig)
        #expect(rig.controller.saveChoices == [.last(minutes: 5), .all(minutes: 10)])
        let plan = try #require(SpanPlanner.plan(rig.segments, from: now.addingTimeInterval(-300), to: now))
        let expected = try plan.pieces.reduce(into: Data()) { out, piece in
            if piece.joinBefore { out.append(Data(count: 2 * AlwaysOnBuffer.joinFrames)) }
            out.append(try pcm(rig, piece))
        }

        let toast = await rig.controller.save(.last(minutes: 5))
        #expect(toast.kind == .saved(.last(5)))
        #expect(rig.controller.lastToast == toast)
        #expect(abs(toast.audioSeconds - 180) < 0.01 && abs(toast.missedSeconds - 120) < 0.01)
        #expect(toast.copy(platform: .iPhone).text == "Saved 3 min. Always-on wasn't listening for 2 min of it.")
        #expect(toast.copy(platform: .iPhone).offersOpen)

        let r = try recording(rig, toast.recordingID)
        #expect(abs(r.createdAt.timeIntervalSince(now.addingTimeInterval(-300))) < 0.01, "the first kept sample")
        #expect(r.sourceRaw == RecordingSource.alwaysOn.rawValue)
        #expect(r.captureChannel == CaptureChannel.iphone)
        #expect(abs(r.duration - 180.5) < 0.01, "the audio and one 0.5 s join")
        #expect(r.peaks.count == SpanWriter.peakBins)
        let wav = try Data(contentsOf: rig.paths.audioURL(fileName: r.audioFileName))
        #expect(wav.count == plan.byteCount)
        #expect(wav.subdata(in: AlwaysOnBuffer.headerBytes ..< wav.count) == expected)
        // An ordinary recording from here: processed to the end by the fake pipeline.
        #expect(await rig.waitFor { (try? self.recording(rig, toast.recordingID).stage) == .ready })
        // The buffer itself is untouched by a save.
        #expect(rig.segments.count == 8)
    }

    /// Last 5 min a minute after a recording that paused always-on: the window holds 1 min of sound after a 4 min gap,
    /// and the toast says so rather than "Saved the last 5 min".
    @Test func aGapAtTheStartOfTheWindowIsReportedAsMissed() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        let now = rig.clock.date
        try AlwaysOnSeed.writeBuffer(minutes: 20, endingAt: now.addingTimeInterval(-300), directory: rig.dir)
        try AlwaysOnSeed.writeBuffer(minutes: 1, endingAt: now, directory: rig.dir)
        ready(rig)
        #expect(rig.controller.saveChoices.contains(.last(minutes: 5)))
        let toast = await rig.controller.save(.last(minutes: 5))
        #expect(abs(toast.audioSeconds - 60) < 0.01 && abs(toast.missedSeconds - 240) < 0.01)
        #expect(toast.copy(platform: .iPhone).text == "Saved 1 min. Always-on wasn't listening for 4 min of it.")
        #expect(MenuBarCopy.hud(for: toast).title == "Saved 1 min. Always-on wasn't listening for 4 min of it.")
    }

    /// "All N min" saves everything still in the hour, even when the reach has grown past the label's minutes.
    @Test func allSavesFromTheOldestSoundWhateverItsLabel() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        let now = rig.clock.date
        let seeded = try AlwaysOnSeed.writeBuffer(minutes: 21, endingAt: now, directory: rig.dir)
        ready(rig)
        let toast = await rig.controller.save(.all(minutes: 20))
        let r = try recording(rig, toast.recordingID)
        #expect(abs(r.createdAt.timeIntervalSince(seeded[0].start)) < 0.01, "from the oldest buffered sound")
        #expect(abs(toast.audioSeconds - 21 * 60) < 0.01)
        #expect(toast.missedSeconds < 0.01)
    }

    /// Every toast is announced to VoiceOver as it is shown (in front), once.
    @Test func aSaveIsAnnounced() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        try AlwaysOnSeed.writeBuffer(minutes: 6, endingAt: rig.clock.date, directory: rig.dir)
        ready(rig)
        let heard = OrderLog()
        rig.controller.announce = { heard.append($0) }
        await rig.controller.save(.last(minutes: 5))
        #expect(heard.all == ["Saved the last 5 min"])
        // In the background (iPhone) nothing is read out.
        rig.controller.appPhase(.background)
        await rig.controller.save(.last(minutes: 5))
        #expect(heard.all.count == 1)
    }

    /// A toast is shown only while its time has not passed: one set where no host was on screen never turns up later.
    @Test func aToastGoesStaleAfterItsDisplayTime() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        try AlwaysOnSeed.writeBuffer(minutes: 6, endingAt: rig.clock.date, directory: rig.dir)
        ready(rig)
        let toast = await rig.controller.save(.last(minutes: 5))
        #expect(toast.createdAt == rig.clock.date)
        #expect(rig.controller.isFresh(toast, voiceOver: false))
        rig.clock.advance(7)
        #expect(rig.controller.isFresh(toast, voiceOver: false))
        rig.clock.advance(3)
        #expect(!rig.controller.isFresh(toast, voiceOver: false), "past 8 s for a toast with Open")
        #expect(rig.controller.isFresh(toast, voiceOver: true), "VoiceOver keeps it 20 s")
        rig.clock.advance(3600)
        #expect(!rig.controller.isFresh(toast, voiceOver: true))
    }

    @Test func theSavedDetailIsTheCapturesWithItsSessionMode() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.push(10)
        let toast = await rig.controller.save(.all(minutes: 1))
        let r = try recording(rig, toast.recordingID)
        let detail = try #require(CaptureDetail.decode(r.captureDetailJSON))
        #expect(detail.input == CaptureDetail.Input.fake)
        #expect(abs(r.duration - 10) < 0.2, "the open segment was rolled into the save")
        #expect(rig.capture?.calls.contains("roll") == true)
        #expect(rig.controller.status == .listening, "listening carries on")
    }

    @Test func nothingToSaveMakesNothing() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        ready(rig)
        #expect(rig.controller.saveChoices.isEmpty)
        let toast = await rig.controller.save(.last(minutes: 5))
        #expect(toast.kind == .nothingToSave && toast.recordingID == nil)
        #expect(toast.copy(platform: .iPhone).text == "Nothing to save yet")
        #expect(try rig.recordings().isEmpty)
        #expect(rig.audioFiles().isEmpty)
    }

    @Test func notEnoughSpaceWritesNothing() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        try AlwaysOnSeed.writeBuffer(minutes: 5, endingAt: rig.clock.date, directory: rig.dir)
        ready(rig)
        rig.conditions.free = 100_000_000
        let toast = await rig.controller.save(.last(minutes: 5))
        #expect(toast.kind == .notEnoughSpace && toast.recordingID == nil)
        #expect(toast.copy(platform: .iPhone).text == "Not enough space to save. Free up space on this iPhone and try again.")
        #expect(try rig.recordings().isEmpty)
        #expect(rig.audioFiles().isEmpty)
        // With room for the span and the margin it saves.
        rig.conditions.free = Int64(AlwaysOnBuffer.headerBytes + 2 * 300 * 16_000) + AlwaysOnSaver.spaceMargin
        #expect(await rig.controller.save(.last(minutes: 5)).recordingID != nil)
    }

    @Test func savingWorksWhileAMeetingHoldsTheGate() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.push(30)
        #expect(rig.gate.claim(.meeting))
        await rig.gate.awaitMicrophone()
        #expect(rig.controller.status == .paused(.recording))
        let toast = await rig.controller.save(.all(minutes: 1))
        let r = try recording(rig, toast.recordingID)
        #expect(abs(r.duration - 30) < 0.2)
        rig.gate.release(.meeting)
    }

    @Test func aSegmentASaveIsReadingIsNotPrunedByAHeartbeat() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        try AlwaysOnSeed.writeBuffer(minutes: 10, endingAt: rig.clock.date, directory: rig.dir)
        ready(rig)
        await rig.controller.launched(inBackground: false)
        await rig.settle()
        let hold = AsyncGate()
        rig.controller.saveCheckpoint = { step in if step == .planned { await hold.wait() } }
        let save = Task { @MainActor in await rig.controller.save(.all(minutes: 10)) }
        #expect(await rig.waitFor { hold.arrivals == 1 })
        #expect(rig.controller.isSaving)
        // Two hours later, mid-save: every segment is past the hour, but the save is reading them.
        rig.clock.advance(7200)
        rig.controller.heartbeat()
        #expect(rig.segments.count == 10)
        hold.open()
        let toast = await save.value
        let r = try recording(rig, toast.recordingID)
        #expect(abs(r.duration - 600) < 0.01)
        #expect(!rig.controller.isSaving)
        // Once the save is done they go.
        rig.controller.heartbeat()
        #expect(rig.segments.filter { $0.end <= rig.clock.date.addingTimeInterval(-3600) }.isEmpty)
    }

    @Test(arguments: [AlwaysOnSaver.Step.written, .created])
    func aFailureAfterTheWriteLeavesNoOrphan(_ step: AlwaysOnSaver.Step) async throws {
        struct Boom: Error {}
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        try AlwaysOnSeed.writeBuffer(minutes: 2, endingAt: rig.clock.date, directory: rig.dir)
        ready(rig)
        rig.controller.saveCheckpoint = { s in if s == step { throw Boom() } }
        let toast = await rig.controller.save(.all(minutes: 2))
        #expect(toast.kind == .failed && toast.recordingID == nil)
        #expect(toast.copy(platform: .mac).text == "Couldn't save. Try again.")
        #expect(try rig.recordings().isEmpty)
        #expect(rig.audioFiles().isEmpty)
        #expect(rig.segments.count == 2, "the buffer is untouched")
    }
}
