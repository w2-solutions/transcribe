import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Filling the Now card's input from the app (tranche 2.2, `NowCard+Environment.swift`): the recording, sync and Mac
/// parts, and that the resolved card follows them.
@Suite("NowCard input from the app")
struct NowCardEnvironmentTests {
    typealias Input = NowCard.Input

    // MARK: Recording

    @Test func anIdleRecorderIsNoRecording() {
        var input = Input(platform: .iPhone, libraryIsEmpty: false)
        input.readRecorder(state: .idle, elapsed: 12, sources: .microphone, screenShown: false)
        #expect(!input.recordingActive)
        #expect(!input.recordingMinimised)
        #expect(NowCard.resolve(input).isEmpty)
    }

    @Test func aRecordingIsTheCardOnlyWhileItsScreenIsDown() {
        var input = Input(platform: .iPhone, libraryIsEmpty: false)
        input.readRecorder(state: .recording, elapsed: 724, sources: .microphone, screenShown: true)
        #expect(input.recordingActive)
        #expect(!input.recordingMinimised)
        #expect(NowCard.resolve(input).main == nil)

        input.readRecorder(state: .recording, elapsed: 724, sources: .microphone, screenShown: false)
        #expect(input.recordingMinimised)
        let card = NowCard.resolve(input)
        #expect(card.main == .recording(elapsed: 724, alwaysOnPaused: false, paused: false, sources: .microphone))
        #expect(card.main?.trailing == "12:04")
    }

    @Test func startingAndStoppingCountAsRunning() {
        var input = Input(platform: .mac, libraryIsEmpty: false)
        input.readRecorder(state: .starting, elapsed: 0, sources: .both, screenShown: false)
        #expect(input.recordingMinimised)
        input.readRecorder(state: .stopping, elapsed: 30, sources: .both, screenShown: false)
        #expect(input.recordingMinimised)
        #expect(input.recordingSources == .both)
    }

    @Test func aPausedRecorderIsAPausedRecording() {
        var input = Input(platform: .iPhone, libraryIsEmpty: false)
        input.readRecorder(state: .paused(.user), elapsed: 60, sources: .microphone, screenShown: false)
        #expect(input.recordingPaused)
        #expect(NowCard.resolve(input).title == NowCardCopy.recordingPaused)
        input.readRecorder(state: .recording, elapsed: 61, sources: .microphone, screenShown: false)
        #expect(!input.recordingPaused)
    }

    @Test func aBadElapsedReadsAsZero() {
        var input = Input(platform: .iPhone)
        input.readRecorder(state: .recording, elapsed: -5, sources: .microphone, screenShown: false)
        #expect(input.recordingElapsed == 0)
        input.readRecorder(state: .recording, elapsed: .nan, sources: .microphone, screenShown: false)
        #expect(input.recordingElapsed == 0)
    }

    // MARK: Sync

    @Test func syncOffShowsNothingAboutICloud() {
        var input = Input(platform: .iPhone, libraryIsEmpty: false)
        input.readSync(enabled: false, status: .paused(.accountChanged), audioIntroPending: true)
        #expect(!input.hasSyncQuestion)
        #expect(!input.syncPaused)
        #expect(!input.audioSyncIntroDue)
        #expect(NowCard.resolve(input).isEmpty)
    }

    @Test func theTwoQuestionsAreADecision() {
        for reason in [SyncPauseReason.accountChanged, .massDelete] {
            var input = Input(platform: .iPhone, libraryIsEmpty: false)
            input.readSync(enabled: true, status: .paused(reason), audioIntroPending: false)
            #expect(input.hasSyncQuestion)
            #expect(input.syncPaused)
            #expect(NowCard.resolve(input).notice == .iCloudDecision)
        }
    }

    @Test func otherPausesArePaused() {
        for reason in [SyncPauseReason.noAccount, .quotaFull, .zoneRemoved, .needsUpdate, .restricted] {
            var input = Input(platform: .iPhone, libraryIsEmpty: false)
            input.readSync(enabled: true, status: .paused(reason), audioIntroPending: false)
            #expect(!input.hasSyncQuestion)
            #expect(input.syncPaused)
            #expect(NowCard.resolve(input).notice == .syncPaused)
        }
    }

    @Test func aHealthySyncShowsNothingButTheAudioIntro() {
        var input = Input(platform: .iPhone, libraryIsEmpty: false)
        input.readSync(enabled: true, status: .idle(lastSync: nil), audioIntroPending: false)
        #expect(NowCard.resolve(input).isEmpty)
        input.readSync(enabled: true, status: .syncing(pending: 3), audioIntroPending: true)
        #expect(NowCard.resolve(input).notice == .audioSyncIntro)
        #expect(NowCard.resolve(input).accessibilityValue == "notice")
    }

    @Test func noCoordinatorYetStillShowsTheIntroOnlyWithSyncOn() {
        var input = Input(platform: .iPhone)
        input.readSync(enabled: true, status: nil, audioIntroPending: true)
        #expect(!input.syncPaused)
        #expect(input.audioSyncIntroDue)
    }

    @Test func asksAQuestion() {
        #expect(Input.asksAQuestion(.paused(.accountChanged)))
        #expect(Input.asksAQuestion(.paused(.massDelete)))
        #expect(!Input.asksAQuestion(.paused(.quotaFull)))
        #expect(!Input.asksAQuestion(.off))
        #expect(!Input.asksAQuestion(.joining("Adding 3 items to iCloud…")))
    }

    // MARK: Mac

    @Test func theIPhoneNeverReadsTheMacNotices() {
        var input = Input(platform: .iPhone, libraryIsEmpty: false)
        let app = Input.AppState(libraryIsEmpty: false, recordingScreenShown: false, macAudioAvailable: true,
                                 updateVersion: "0.8.1", shortcutsNeedPermission: true)
        input.readMac(app, macAudioNeedsOK: true)
        #expect(input.updateVersion == nil)
        #expect(!input.macAudioNeedsOK)
        #expect(!input.shortcutsNeedPermission)
        #expect(NowCard.resolve(input).isEmpty)
    }

    @Test func theMacReadsItsNotices() {
        var input = Input(platform: .mac, libraryIsEmpty: false)
        var app = Input.AppState(libraryIsEmpty: false, recordingScreenShown: false, macAudioAvailable: true,
                                 updateVersion: " 0.8.1 ", shortcutsNeedPermission: true)
        input.readMac(app, macAudioNeedsOK: true)
        #expect(input.updateVersion == "0.8.1")
        #expect(input.macAudioNeedsOK)
        #expect(input.shortcutsNeedPermission)
        #expect(NowCard.resolve(input).notice == .updateAvailable(version: "0.8.1"))

        app.updateVersion = "  "
        input.readMac(app, macAudioNeedsOK: true)
        #expect(input.updateVersion == nil)
        #expect(NowCard.resolve(input).notice == .macAudioNeedsOK)
    }

    @Test func macAudioNeedsItsCapture() {
        var input = Input(platform: .mac, libraryIsEmpty: false)
        let app = Input.AppState(libraryIsEmpty: false, recordingScreenShown: false, macAudioAvailable: false)
        input.readMac(app, macAudioNeedsOK: true)
        #expect(!input.macAudioNeedsOK)
        input.readMac(Input.AppState(libraryIsEmpty: false, recordingScreenShown: false, macAudioAvailable: true),
                      macAudioNeedsOK: false)
        #expect(!input.macAudioNeedsOK)
    }

    @Test func aMinimisedRecordingHidesTheUpdateButKeepsSyncNotices() {
        var input = Input(platform: .mac, libraryIsEmpty: false)
        input.readRecorder(state: .recording, elapsed: 5, sources: .both, screenShown: false)
        input.readMac(Input.AppState(libraryIsEmpty: false, recordingScreenShown: false, updateVersion: "0.8.1"),
                      macAudioNeedsOK: false)
        #expect(NowCard.resolve(input).notice == nil)
        input.readSync(enabled: true, status: .paused(.quotaFull), audioIntroPending: false)
        let card = NowCard.resolve(input)
        #expect(card.main?.accessibilityValue == "recording")
        #expect(card.notice == .syncPaused)
    }
}
