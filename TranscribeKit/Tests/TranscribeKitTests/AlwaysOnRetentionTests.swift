import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Issue #109 (approved by Liam 2026-12-19): the turn-off question, sound kept after Off (Keep Until It Expires) and
/// pruned by the window while off, saving and Delete All from what was kept, and the Mac's "Keep sound for" window with
/// its size cap. Over `AlwaysOnRig` (scripted captures, `TestClock`, manual timers; no codec, so segments stay WAV).
@Suite("Always-on: retention")
@MainActor
struct AlwaysOnRetentionTests {
    // MARK: The question

    @Test func theQuestionIsAskedOnlyForUnsavedSoundWithKeepGoingOff() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        #expect(rig.controller.turnOffQuestionSeconds() == nil, "nothing held yet: off at once")
        await rig.pushMinutes(3)
        let held = try #require(rig.controller.turnOffQuestionSeconds())
        #expect(held >= 3 * 60 - 1)
        // Keep going saves everything at Off, so there is nothing to ask.
        _ = await rig.controller.setKeepGoing(true)
        await rig.settle()
        #expect(rig.controller.turnOffQuestionSeconds() == nil)
    }

    @Test func deleteNowDeletesTheBufferAsBefore() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(3)
        _ = await rig.controller.disable(keepBuffer: false)
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(!rig.settings.alwaysOnKeptWhileOff)
        #expect(!rig.controller.keepsSoundWhileOff)
        #expect(!rig.controller.allowsSaving)
    }

    // MARK: Kept after Off

    @Test func keepUntilItExpiresKeepsTheSoundAndItCanStillBeSaved() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(6)
        _ = await rig.controller.disable(keepBuffer: true)
        await rig.settle()
        #expect(!rig.settings.alwaysOn)
        #expect(rig.settings.alwaysOnKeptWhileOff)
        #expect(rig.captures.open.isEmpty, "the microphone closes at once")
        #expect(rig.controller.status == .off)
        #expect(rig.controller.keepsSoundWhileOff)
        #expect(rig.controller.allowsSaving)
        #expect(rig.controller.summary.audioSeconds >= 6 * 60 - 1)
        #expect(rig.controller.spanBounds != nil)
        #expect(try rig.recordings().isEmpty)

        let toast = await rig.controller.save(.last(minutes: 5))
        let id = try #require(toast.recordingID, "saving works while off")
        #expect(try rig.recordings().contains { $0.id == id })
        #expect(rig.controller.keepsSoundWhileOff, "a save is a copy: the kept sound stays")
    }

    @Test func keptSoundIsPrunedByTheWindowWhileOffThenTheFolderGoes() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(3)
        _ = await rig.controller.disable(keepBuffer: true)
        await rig.settle()
        #expect(rig.timers.isPending(AlwaysOnController.heartbeatInterval), "a heartbeat prunes while off")
        rig.clock.advance(30 * 60)
        rig.controller.heartbeat()
        #expect(rig.controller.keepsSoundWhileOff, "under an hour old: kept")
        rig.clock.advance(31 * 60)
        rig.controller.heartbeat()
        #expect(!rig.controller.keepsSoundWhileOff)
        #expect(!rig.settings.alwaysOnKeptWhileOff, "nothing left to keep")
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(rig.captures.open.isEmpty, "pruning never opens the microphone")
    }

    @Test func aRelaunchKeepsWhatWasKeptAndTurningOnAgainCarriesOn() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(4)
        _ = await rig.controller.disable(keepBuffer: true)
        await rig.settle()
        let before = rig.segments.count

        let relaunched = rig.makeController()
        relaunched.prepareOnLaunch(otherCopyRunning: false)
        await relaunched.launched(inBackground: false)
        await rig.settle()
        #expect(rig.segments.count == before, "launch keeps the kept sound (Delete All or the window removes it)")
        #expect(relaunched.keepsSoundWhileOff)

        await relaunched.enable()
        await rig.settle()
        #expect(!rig.settings.alwaysOnKeptWhileOff, "on again: an ordinary buffer")
        #expect(rig.segments.count >= before)
    }

    // MARK: Delete All

    @Test func deleteAllWhileOffDeletesEverything() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(4)
        _ = await rig.controller.disable(keepBuffer: true)
        await rig.settle()
        await rig.controller.deleteAll()
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(!rig.settings.alwaysOnKeptWhileOff)
        #expect(!rig.controller.keepsSoundWhileOff)
        #expect(rig.controller.summary.audioSeconds == 0)
    }

    @Test func deleteAllWhileListeningKeepsListening() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(4)
        await rig.controller.deleteAll()
        await rig.settle()
        #expect(rig.controller.status == .listening)
        #expect(rig.segments.reduce(0) { $0 + $1.seconds } < 2, "only the live segment is left, just rolled")
        #expect(rig.settings.alwaysOn)
    }

    @Test func deleteAllDoesNothingWhileKeepGoingIsOn() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(4)
        _ = await rig.controller.setKeepGoing(true)
        await rig.settle()
        let before = rig.segments.count
        await rig.controller.deleteAll()
        #expect(rig.segments.count == before, "turning Keep going off saves what it kept")
    }

    // MARK: The window (Mac)

    @Test func theIPhoneKeepsAnHourWhateverIsStored() async throws {
        let rig = try await AlwaysOnRig(platform: .iPhone)
        defer { rig.cleanUp() }
        rig.settings.alwaysOnWindow = .week
        #expect(rig.controller.window == .hour)
        rig.controller.setWindow(.day)
        #expect(rig.settings.alwaysOnWindow == .week, "setWindow is the Mac's")
    }

    @Test func aDayKeepsSoundOverAnHourOldAndAnHourDeletesItAtOnce() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.controller.setWindow(.day)
        #expect(rig.settings.alwaysOnWindow == .day)
        await rig.listen()
        await rig.pushMinutes(2)
        let first = try #require(rig.segments.first?.name)
        // An hour and a half later (the clock moves on with nothing heard, as through a pause).
        rig.clock.advance(90 * 60)
        rig.controller.heartbeat()
        #expect(rig.segments.map(\.name).contains(first), "a day's window keeps sound over an hour old")
        rig.controller.refreshBuffer()
        #expect(rig.controller.spanBounds?.lowerBound ?? .distantFuture <= rig.segments.first!.start)

        rig.controller.setWindow(.hour)
        #expect(!rig.segments.map(\.name).contains(first), "a shorter window deletes what is older at once")
    }

    @Test func underFiveGBFreeTheCapDeletesTheOldestEarly() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.controller.setWindow(.week)
        await rig.listen()
        await rig.pushMinutes(3)
        let first = try #require(rig.segments.first?.name)
        rig.conditions.free = 6_000_000_000
        rig.controller.heartbeat()
        #expect(rig.segments.map(\.name).contains(first), "6 GB free: nothing early")
        rig.conditions.free = 1_000_000_000
        rig.controller.heartbeat()
        #expect(!rig.segments.map(\.name).contains(first), "under 5 GB free: the oldest goes first")
        #expect(rig.settings.alwaysOn, "the cap never turns always-on off")
    }

    @Test func theHourNeverAppliesTheCap() async throws {
        let rig = try await AlwaysOnRig(platform: .iPhone)
        defer { rig.cleanUp() }
        await rig.listen()
        await rig.pushMinutes(3)
        let first = try #require(rig.segments.first?.name)
        rig.conditions.free = 2_000_000_000
        rig.controller.heartbeat()
        #expect(rig.segments.map(\.name).contains(first), "the hour's buffer is under the 1 GB pause alone")
    }

    // MARK: Long saves

    @Test func aSpanSavesThroughTheSameSaver() async throws {
        let rig = try await AlwaysOnRig(platform: .mac)
        defer { rig.cleanUp() }
        rig.controller.setWindow(.day)
        await rig.listen()
        await rig.pushMinutes(6)
        rig.controller.refreshBuffer()
        let bounds = try #require(rig.controller.spanBounds)
        let to = bounds.upperBound
        let from = to.addingTimeInterval(-4 * 60)
        let seconds = rig.controller.spanAudioSeconds(from: from, to: to)
        #expect(abs(seconds - 4 * 60) < 2)
        let toast = await rig.controller.save(.span(from: from, to: to))
        let id = try #require(toast.recordingID)
        let saved = try #require(try rig.recordings().first { $0.id == id })
        #expect(abs(saved.duration - 4 * 60) < 2)
    }
}
