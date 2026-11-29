import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

@Suite("Always-on: Keep going")
@MainActor
struct AlwaysOnKeepGoingTests {
    func recording(_ rig: AlwaysOnRig, _ id: UUID?) throws -> Recording {
        let id = try #require(id)
        return try #require(try rig.recordings().first { $0.id == id })
    }

    /// The setting on and launch done, with no capture yet: Keep going turned on at the clock's now.
    func keepingFromNow(_ rig: AlwaysOnRig) async {
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        rig.controller.prepareOnLaunch(otherCopyRunning: false)
        await rig.controller.setKeepGoing(true)
    }

    @Test func turningItOnHoldsFromTheOldestSoundAndSurvivesARelaunch() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        let seeded = try AlwaysOnSeed.writeBuffer(minutes: 10, endingAt: rig.clock.date, directory: rig.dir)
        #expect(await rig.controller.setKeepGoing(true) == nil)
        let from = try #require(rig.controller.keepGoingFrom)
        #expect(from == seeded[0].start)
        #expect(rig.settings.alwaysOnKeepFrom == from)
        #expect(abs(rig.controller.keptSeconds - 600) < 1)
        #expect(rig.controller.menuInput.keepGoingOn)
        #expect(AlwaysOnCopy.status(.listening, keepGoing: true, keptSeconds: rig.controller.keptSeconds,
                                    bufferedSeconds: rig.controller.bufferedSeconds, platform: .iPhone)
                == "Keep going · 10 min kept")
        // A relaunch two hours later, over the same defaults and folder: still held, nothing deleted.
        _ = rig.gate.claim(.meeting)
        await rig.gate.awaitMicrophone()
        rig.clock.advance(7200)
        let again = rig.makeController()
        #expect(again.keepGoingFrom == from)
        again.prepareOnLaunch(otherCopyRunning: false)
        again.heartbeat()
        #expect(rig.segments.count >= seeded.count)
        #expect(Set(seeded.map(\.name)).isSubset(of: Set(rig.segments.map(\.name))))
        rig.gate.release(.meeting)
    }

    @Test func threeHoursMakeARecordingAndKeepGoingCarriesOn() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        let t0 = SegmentName.canonical(rig.clock.date)
        rig.clock.set(t0)
        await keepingFromNow(rig)
        #expect(rig.controller.keepGoingFrom == t0)
        // 2 h 59 min already kept (seeded quickly), then 70 s of live listening right after it.
        // Written off the main actor: 179 segments take long enough in a debug build to starve every other
        // main-actor test running beside this one.
        let dir = rig.dir
        let seeded = try await Task.detached {
            try AlwaysOnSeed.writeBuffer(minutes: 179, endingAt: t0.addingTimeInterval(179 * 60), directory: dir)
        }.value
        #expect(seeded.first?.start == t0)
        rig.clock.set(t0.addingTimeInterval(179 * 60 + 0.1))
        await rig.controller.launched(inBackground: false)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        await rig.push(70)
        await rig.controller.savesSettled()

        let rows = try rig.recordings()
        #expect(rows.count == 1)
        let r = try #require(rows.first)
        #expect(abs(r.duration - AlwaysOnBuffer.keepPartAudio) < 0.01, "exactly 3 h")
        #expect(abs(r.createdAt.timeIntervalSince(t0)) < 0.01)
        #expect(r.sourceRaw == RecordingSource.alwaysOn.rawValue)
        let toast = try #require(rig.controller.lastToast)
        #expect(toast.kind == .keepGoingPart && toast.recordingID == r.id)
        #expect(toast.copy(platform: .iPhone).text == "Keep going saved 3 h. Still keeping.")
        let moved = try #require(rig.controller.keepGoingFrom)
        #expect(abs(moved.timeIntervalSince(t0) - AlwaysOnBuffer.keepPartAudio) < 0.01, "keepFrom moved to the part's end")
        #expect(rig.settings.alwaysOnKeepFrom == moved)
        #expect(rig.controller.status == .listening)
        // The saved part's segments are no longer held: the rolling hour applies to them again.
        rig.controller.heartbeat()
        let horizon = rig.clock.date.addingTimeInterval(-AlwaysOnBuffer.window)
        #expect(rig.segments.allSatisfy { $0.end > horizon })
        #expect(rig.segments.count < seeded.count)
    }

    @Test func aGapOfMoreThanAnHourEndsAPart() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        let t0 = SegmentName.canonical(rig.clock.date)
        rig.clock.set(t0)
        await keepingFromNow(rig)
        try AlwaysOnSeed.writeBuffer(minutes: 10, endingAt: t0.addingTimeInterval(600), directory: rig.dir)
        // 70 minutes with no audio (the app was not running), then listening again.
        rig.clock.set(t0.addingTimeInterval(80 * 60))
        await rig.controller.launched(inBackground: false)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        await rig.push(65)
        await rig.controller.savesSettled()
        let rows = try rig.recordings()
        #expect(rows.count == 1)
        #expect(abs((rows.first?.duration ?? 0) - 600) < 0.01, "the part ends at the last sound before the gap")
        let moved = try #require(rig.controller.keepGoingFrom)
        #expect(abs(moved.timeIntervalSince(t0) - 600) < 0.01)
        #expect(rig.controller.lastToast?.kind == .keepGoingPart)
    }

    /// A part under 3 s (a little sound, then a gap of an hour or more) plans to nothing: `keepFrom` moves past it, so it
    /// never blocks the parts after it.
    @Test func aShortPartBeforeAGapDoesNotBlockLaterParts() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        let t0 = SegmentName.canonical(rig.clock.date)
        rig.clock.set(t0)
        await keepingFromNow(rig)
        #expect(rig.controller.keepGoingFrom == t0)
        // 2 s of sound at t0.
        let writer = SegmentWriter(directory: rig.dir)
        _ = try writer.ingest([Float](repeating: 0.2, count: 2 * AlwaysOnBuffer.sampleRate), hostSeconds: nil,
                              wallNow: t0.addingTimeInterval(2))
        let short = try #require(try writer.close())
        #expect(short.start == t0 && short.frames == 2 * AlwaysOnBuffer.sampleRate)
        // 70 minutes later, 10 minutes of sound; then 70 minutes more with none, and listening again.
        let tenStart = t0.addingTimeInterval(2 + 70 * 60)
        try AlwaysOnSeed.writeBuffer(minutes: 10, endingAt: tenStart.addingTimeInterval(600), directory: rig.dir)
        rig.clock.set(tenStart.addingTimeInterval(600 + 70 * 60))
        await rig.controller.launched(inBackground: false)
        #expect(await rig.waitFor { rig.controller.status == .listening })
        await rig.push(65)
        await rig.controller.savesSettled()

        let rows = try rig.recordings()
        #expect(rows.count == 1, "the 2 s part is skipped and the 10 min part is saved")
        #expect(abs((rows.first?.duration ?? 0) - 600) < 0.01)
        #expect(abs((rows.first?.createdAt ?? t0).timeIntervalSince(tenStart)) < 0.01)
        let moved = try #require(rig.controller.keepGoingFrom)
        #expect(abs(moved.timeIntervalSince(tenStart) - 600) < 0.01, "keepFrom moved past both parts")
        let toast = try #require(rig.controller.lastToast)
        #expect(toast.kind == .keepGoingPart && toast.recordingID == rows.first?.id, "no failure toast")
    }

    @Test func turningItOffSavesTheRestAndPruningResumes() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.controller.setKeepGoing(true)
        await rig.pushMinutes(3)
        let toast = try #require(await rig.controller.setKeepGoing(false))
        #expect(toast.kind == .keepGoingEnded)
        let r = try recording(rig, toast.recordingID)
        #expect(abs(r.duration - 180) < 0.2)
        let copy = toast.copy(platform: .iPhone)
        #expect(copy.text == "Saved 3 min" && copy.offersOpen && copy.offersDelete)
        #expect(rig.controller.lastToast == toast)
        #expect(rig.controller.keepGoingFrom == nil && rig.settings.alwaysOnKeepFrom == nil)
        #expect(rig.controller.status == .listening, "always-on carries on")
        // Not held any more: two hours on, the old segments go.
        let old = Set(rig.segments.map(\.name))
        rig.clock.advance(7200)
        rig.controller.heartbeat()
        #expect(Set(rig.segments.map(\.name)).isDisjoint(with: old))
    }

    @Test func turningItOffWithUnderThreeSecondsSavesNothing() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.controller.setKeepGoing(true)
        await rig.push(1)
        #expect(await rig.controller.setKeepGoing(false) == nil)
        #expect(try rig.recordings().isEmpty)
        #expect(rig.controller.keepGoingFrom == nil)
    }

    @Test func turningAlwaysOnOffWhileHoldingSavesFirst() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.controller.setKeepGoing(true)
        await rig.pushMinutes(2)
        let toast = try #require(await rig.controller.disable())
        #expect(toast.kind == .keepGoingEnded)
        let r = try recording(rig, toast.recordingID)
        #expect(abs(r.duration - 120) < 0.2)
        #expect(FileManager.default.fileExists(atPath: rig.paths.audioURL(fileName: r.audioFileName).path))
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(!rig.settings.alwaysOn && rig.settings.alwaysOnKeepFrom == nil)
    }

    /// Off is always honoured: a Keep going save that fails (here for want of space) still stops the capture and turns
    /// the setting off. What Keep going kept stays, and only that, with `keepFrom`, and the next launch saves it.
    @Test func aKeepGoingSaveThatFailsStillTurnsOff() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(2)
        await rig.controller.setKeepGoing(true)
        await rig.pushMinutes(3)
        // As after a saved part: Keep going holds from the end of the first segment on; that one is not held.
        let before = rig.segments.sorted()
        let keepFrom = try #require(before.first?.end)
        rig.settings.alwaysOnKeepFrom = keepFrom
        let unheld = Set(before.filter { $0.end <= keepFrom }.map(\.name))
        let held = Set(before.filter { $0.end > keepFrom }.map(\.name))
        #expect(!unheld.isEmpty && !held.isEmpty)
        let live = try #require(rig.capture)

        rig.conditions.free = 50_000_000
        let toast = try #require(await rig.controller.disable())
        #expect(toast.kind == .keepGoingNotSaved(notEnoughSpace: true) && toast.recordingID == nil)
        #expect(toast.copy(platform: .iPhone).text
                == "Always-on is off. Not enough space to save what Keep going kept. Free up space on this iPhone, and Transcribe tries again the next time it opens.")
        #expect(rig.controller.lastToast == toast)
        await rig.settle()
        #expect(!rig.settings.alwaysOn)
        #expect(rig.controller.status == .off)
        #expect(live.isFinished && rig.captures.open.isEmpty, "the microphone is closed")
        #expect(!rig.controller.holdsSession)
        #expect(rig.settings.alwaysOnKeepFrom == keepFrom)
        let left = Set(rig.segments.map(\.name))
        #expect(held.isSubset(of: left))
        #expect(left.isDisjoint(with: unheld), "only what Keep going holds is kept")
        #expect(try rig.recordings().isEmpty)

        // The next launch, with space again: the held audio is saved, and the folder deleted.
        rig.conditions.free = nil
        rig.clock.advance(60)
        let again = rig.makeController()
        again.prepareOnLaunch(otherCopyRunning: false)
        await again.savesSettled()
        #expect(try rig.recordings().count == 1 && rig.settings.alwaysOnKeepFrom == nil)
        #expect(!rig.settings.alwaysOn)
        #expect(again.lastToast?.kind == .keepGoingEnded)
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(await rig.startCount() == 1, "nothing listens again")
    }

    /// A save that fails for another reason turns always-on off just the same, and a retry that fails again keeps the
    /// audio and says so; turning always-on on again carries Keep going on over what it kept.
    @Test func aKeepGoingSaveThatFailsAgainKeepsTheAudioUntilItSaves() async throws {
        struct Boom: Error {}
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.controller.setKeepGoing(true)
        await rig.pushMinutes(2)
        let keepFrom = try #require(rig.controller.keepGoingFrom)
        rig.controller.saveCheckpoint = { step in if step == .written { throw Boom() } }
        let toast = try #require(await rig.controller.disable())
        #expect(toast.kind == .keepGoingNotSaved(notEnoughSpace: false))
        #expect(toast.copy(platform: .mac).text
                == "Always-on is off. Couldn't save what Keep going kept, and Transcribe tries again the next time it opens.")
        await rig.settle()
        #expect(!rig.settings.alwaysOn && rig.captures.open.isEmpty)
        let held = Set(rig.segments.map(\.name))
        #expect(!held.isEmpty)

        // A return to the front tries again; it fails again the same way, and the audio stays. The toast shown at Off
        // already said so: the retry stays quiet (`theNotSavedToastAfterOffIsShownOnce`).
        rig.controller.appPhase(.active)
        await rig.controller.savesSettled()
        #expect(rig.controller.lastToast?.id == toast.id, "the retry that fails the same way stays quiet")
        #expect(rig.controller.lastToast?.kind == .keepGoingNotSaved(notEnoughSpace: false))
        #expect(rig.settings.alwaysOnKeepFrom == keepFrom)
        #expect(held.isSubset(of: Set(rig.segments.map(\.name))))
        #expect(try rig.recordings().isEmpty)

        // On again: Keep going carries on over what it kept, and turning off now saves it all.
        rig.controller.saveCheckpoint = nil
        await rig.controller.enable()
        await rig.settle()
        #expect(await rig.waitFor { rig.controller.status == .listening })
        #expect(rig.controller.keepGoingFrom == keepFrom)
        await rig.pushMinutes(1)
        let saved = try #require(await rig.controller.disable())
        #expect(saved.kind == .keepGoingEnded && saved.recordingID != nil)
        #expect(try rig.recordings().count == 1)
        #expect(!rig.settings.alwaysOn && rig.settings.alwaysOnKeepFrom == nil)
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
    }

    /// After Off, a Keep going save that keeps failing is announced once, not at every return to the front: the
    /// toast shown at Off stands for the retries that fail the same way. A failure of the other kind is shown once
    /// again, and a save that succeeds shows its own toast.
    @Test func theNotSavedToastAfterOffIsShownOnce() async throws {
        struct Boom: Error {}
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.controller.setKeepGoing(true)
        await rig.pushMinutes(2)
        rig.conditions.free = 50_000_000
        let atOff = try #require(await rig.controller.disable())
        #expect(atOff.kind == .keepGoingNotSaved(notEnoughSpace: true))
        await rig.settle()

        // The phone stays full: every return to the front tries again, fails the same way, and stays quiet.
        for _ in 0..<3 {
            rig.controller.appPhase(.background)
            rig.controller.appPhase(.active)
            await rig.controller.savesSettled()
            #expect(rig.controller.lastToast?.id == atOff.id)
        }
        // A host clearing the toast after its time does not bring it back either.
        rig.controller.lastToast = nil
        rig.controller.appPhase(.background)
        rig.controller.appPhase(.active)
        await rig.controller.savesSettled()
        #expect(rig.controller.lastToast == nil)
        #expect(try rig.recordings().isEmpty)

        // Room again, but the save fails for another reason: that is new, so it is shown once.
        rig.conditions.free = nil
        rig.controller.saveCheckpoint = { step in if step == .written { throw Boom() } }
        rig.controller.appPhase(.background)
        rig.controller.appPhase(.active)
        await rig.controller.savesSettled()
        let other = try #require(rig.controller.lastToast)
        #expect(other.kind == .keepGoingNotSaved(notEnoughSpace: false))
        rig.controller.appPhase(.background)
        rig.controller.appPhase(.active)
        await rig.controller.savesSettled()
        #expect(rig.controller.lastToast?.id == other.id)

        // The save succeeds: its own toast, and the folder goes.
        rig.controller.saveCheckpoint = nil
        rig.controller.appPhase(.background)
        rig.controller.appPhase(.active)
        await rig.controller.savesSettled()
        #expect(rig.controller.lastToast?.kind == .keepGoingEnded)
        #expect(try rig.recordings().count == 1 && rig.settings.alwaysOnKeepFrom == nil)
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
    }

    @Test func lowStorageWhileHoldingKeepsTheSpan() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.controller.setKeepGoing(true)
        await rig.pushMinutes(2)
        let from = rig.controller.keepGoingFrom
        let held = Set(rig.segments.map(\.name))
        rig.conditions.free = 500_000_000
        rig.controller.conditionsChanged()
        #expect(rig.controller.status == .paused(.storage))
        await rig.settle()
        #expect(rig.captures.open.isEmpty)
        rig.clock.advance(7200)
        rig.controller.heartbeat()
        #expect(held.isSubset(of: Set(rig.segments.map(\.name))))
        #expect(rig.controller.keepGoingFrom == from)
        #expect(try rig.recordings().isEmpty)
    }

    @Test func aDuePartThatCannotBeSavedIsAnnouncedOnce() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        let t0 = SegmentName.canonical(rig.clock.date)
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnConsentShown = true
        rig.settings.alwaysOnKeepFrom = t0
        try AlwaysOnSeed.writeBuffer(minutes: 10, endingAt: t0.addingTimeInterval(600), directory: rig.dir)
        try AlwaysOnSeed.writeBuffer(minutes: 1, endingAt: t0.addingTimeInterval(600 + 7200), directory: rig.dir)
        rig.clock.set(t0.addingTimeInterval(600 + 7200 + 1))
        rig.conditions.free = 100_000_000
        let c = rig.makeController()
        c.prepareOnLaunch(otherCopyRunning: false)
        await c.savesSettled()
        let first = try #require(c.lastToast)
        #expect(first.kind == .notEnoughSpace)
        // The automatic retries of the same part stay quiet.
        await c.launched(inBackground: false)
        for _ in 0..<3 {
            c.heartbeat()
            await c.savesSettled()
        }
        #expect(c.lastToast?.id == first.id)
        #expect(try rig.recordings().isEmpty)
        // Turning Keep going off is the user asking: its failure is always shown.
        #expect(await c.setKeepGoing(false)?.kind == .notEnoughSpace)
        #expect(c.lastToast?.id != first.id)
        // With room again, the part is saved by itself.
        rig.conditions.free = 50_000_000_000
        c.heartbeat()
        await c.savesSettled()
        #expect(try rig.recordings().count == 1)
        #expect(c.lastToast?.kind == .keepGoingPart)
        #expect(abs((c.keepGoingFrom ?? t0).timeIntervalSince(t0) - 600) < 0.01)
        _ = await c.disable()
    }

    @Test func aDuePartIsSavedAtLaunch() async throws {
        let rig = try await AlwaysOnRig()
        defer { rig.cleanUp() }
        let t0 = SegmentName.canonical(rig.clock.date)
        rig.settings.alwaysOn = true
        rig.settings.alwaysOnKeepFrom = t0
        // A crash left 10 min held, then a 2 h gap before this launch and a minute recorded after it.
        try AlwaysOnSeed.writeBuffer(minutes: 10, endingAt: t0.addingTimeInterval(600), directory: rig.dir)
        try AlwaysOnSeed.writeBuffer(minutes: 1, endingAt: t0.addingTimeInterval(600 + 7200), directory: rig.dir)
        rig.clock.set(t0.addingTimeInterval(600 + 7200 + 1))
        let c = rig.makeController()
        c.prepareOnLaunch(otherCopyRunning: false)
        await c.savesSettled()
        #expect(try rig.recordings().count == 1)
        #expect(abs((c.keepGoingFrom ?? t0).timeIntervalSince(t0) - 600) < 0.01)
    }
}
