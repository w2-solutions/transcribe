import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Now card (tranche 1.2, `home-timeline.md` "The Now card"; board A2-Now-states): every main state, their order,
/// the notices and their order, the wording, and the Save pills at the buffer's edges.
@Suite("NowCard")
struct NowCardTests {
    typealias Input = NowCard.Input

    /// Always-on listening on an iPhone with a library that has recordings.
    func listening(buffered: TimeInterval = 48 * 60, choices: [SaveChoiceValue] = [.last(5), .last(15), .all(48)],
                   platform: DevicePlatform = .iPhone) -> Input {
        Input(platform: platform, libraryIsEmpty: false, alwaysOnOn: true, alwaysOnStatus: .listening,
              bufferedSeconds: buffered, saveChoices: choices)
    }

    // MARK: Empty

    @Test func nothingLiveOrWaitingIsAnEmptyCard() {
        #expect(NowCard.resolve(NowCard.Input()).isEmpty)
        #expect(NowCardState.resolve(NowCard.Input()) == nil)
        #expect(NowCard.resolve(NowCard.Input()).accessibilityValue == nil)
        // Healthy sync, always-on off, a library with recordings: still nothing.
        #expect(NowCard.resolve(Input(platform: .iPhone, libraryIsEmpty: false)).isEmpty)
    }

    @Test func accessibilityValues() {
        #expect(NowCardState.alwaysOnPaused(reason: "Paused · Low Power Mode").accessibilityValue == "paused")
        #expect(NowCardNotice.iCloudDecision.accessibilityValue == "syncQuestion")
        #expect(NowCardNotice.updateAvailable(version: "0.8.1").accessibilityValue == "update")
        #expect(NowCardState.recording(elapsed: 1, alwaysOnPaused: false, paused: false, sources: .microphone)
            .accessibilityValue == "recording")
        #expect(NowCardState.keepGoing(keptSeconds: 60).accessibilityValue == "keepGoing")
        #expect(NowCardState.listening(minutes: 1, saves: []).accessibilityValue == "listening")
        #expect(NowCardState.settingUp(progress: nil).accessibilityValue == "settingUp")
        #expect(NowCardState.setupFailed(detail: "x").accessibilityValue == "setupFailed")
        #expect(NowCardState.importing.accessibilityValue == "importing")
        #expect(NowCardNotice.syncPaused.accessibilityValue == "syncPaused")
        #expect(NowCardNotice.audioSyncIntro.accessibilityValue == "audioSyncIntro")
        #expect(NowCardNotice.macAudioNeedsOK.accessibilityValue == "macAudioOK")
        #expect(NowCardNotice.shortcutsNeedPermission.accessibilityValue == "shortcuts")
    }

    @Test func aNoticeAloneIsANoticeCard() {
        let card = NowCard.resolve(Input(platform: .iPhone, syncPaused: true))
        #expect(card.main == nil)
        #expect(card.notice == .syncPaused)
        #expect(!card.isEmpty)
        #expect(card.accessibilityValue == "notice")
        #expect(card.title == nil)
    }

    // MARK: The board's states

    @Test func listeningWithADecisionIsTheBoardsFirstCard() {
        var input = listening()
        input.hasSyncQuestion = true
        let card = NowCard.resolve(input)
        #expect(card.main == .listening(minutes: 48, saves: [
            NowCardSave(choice: .last(5), slot: .five), NowCardSave(choice: .last(15), slot: .fifteen),
            NowCardSave(choice: .all(48), slot: .all),
        ]))
        #expect(card.notice == .iCloudDecision)
        #expect(card.title == "Listening")
        #expect(card.detail == "Last 48 min kept on this iPhone")
        #expect(card.main?.saves.map(\.title) == ["5 min", "15 min", "All 48"])
        #expect(card.main?.saves.map(\.slot.rawValue) == ["save5", "save15", "saveAll"])
        #expect(card.main?.action == .options)
        #expect(card.main?.actionTitle == "Always-on options")
        #expect(card.main?.target == nil)
        #expect(card.notice?.title == "iCloud needs a decision")
        #expect(card.notice?.target == .syncDecision)
        #expect(card.accessibilityLabel == "Always-on is listening. Last 48 minutes kept on this iPhone.")
        #expect(card.accessibilityValue == "listening")
    }

    @Test func keepGoing() {
        var input = listening()
        input.keepGoingSeconds = 72 * 60
        let card = NowCard.resolve(input)
        #expect(card.main == .keepGoing(keptSeconds: 72 * 60))
        #expect(card.title == "Keep going")
        #expect(card.detail == "1 h 12 min kept")
        #expect(card.main?.action == .stopAndSave)
        #expect(card.main?.actionTitle == "Stop and save")
        #expect(card.main?.target == .alwaysOnPanel)
        #expect(card.main?.saves == [])
        #expect(card.accessibilityLabel == "Keep going is on. 1 hour 12 minutes kept.")
        // Just turned on.
        #expect(NowCardState.keepGoing(keptSeconds: 20).detail(platform: .iPhone) == "Under 1 min kept")
    }

    @Test func aMinimisedRecordingPausesAlwaysOn() {
        var input = listening()
        input.recordingActive = true
        input.recordingMinimised = true
        input.recordingElapsed = 12 * 60 + 4.7
        input.alwaysOnStatus = .paused(.recording)
        let card = NowCard.resolve(input)
        #expect(card.main == .recording(elapsed: 12 * 60 + 4.7, alwaysOnPaused: true, paused: false, sources: .microphone))
        #expect(card.title == "Recording")
        #expect(card.detail == "Always-on is paused")
        #expect(card.main?.trailing == "12:04")
        #expect(card.main?.target == .recording)
        #expect(card.main?.accessibilityHint == "Shows the recording")
        #expect(card.accessibilityLabel == "Recording, 12 minutes 4 seconds. Always-on is paused.")
    }

    @Test func setupAfterAnInstallOrUpdate() {
        let card = NowCard.resolve(Input(platform: .iPhone, libraryIsEmpty: false, settingUp: true, setupProgress: 0.6))
        #expect(card.main == .settingUp(progress: 0.6))
        #expect(card.title == "Getting ready on this iPhone")
        #expect(card.main?.trailing == "60%")
        #expect(card.main?.progress == 0.6)
        #expect(card.detail == "You can record now. Recordings are processed when setup finishes.")
        #expect(card.main?.action == nil)
        #expect(card.main?.target == .setupStatus)
        #expect(card.main?.accessibilityHint == "Shows setup's progress")
        #expect(card.accessibilityLabel == "Getting ready on this iPhone, 60%")
    }

    @Test func alwaysOnPausedForLowPowerMode() {
        var input = listening()
        input.alwaysOnStatus = .paused(.lowPower)
        let card = NowCard.resolve(input)
        #expect(card.main == .alwaysOnPaused(reason: "Paused · Low Power Mode"))
        #expect(card.title == "Paused · Low Power Mode")
        #expect(card.detail == nil)
        #expect(card.main?.target == .alwaysOnPanel)
        #expect(card.main?.saves == [])
        #expect(card.accessibilityLabel == "Always-on. Paused · Low Power Mode")
        #expect(card.main?.accessibilityHint == "Shows always-on listening")
    }

    // MARK: Every main state's wording

    @Test func recordingWording() {
        let mac = NowCardState.recording(elapsed: 3723, alwaysOnPaused: false, paused: false, sources: .both)
        #expect(mac.detail(platform: .mac) == "Microphone and Mac audio")
        #expect(mac.trailing == "1:02:03")
        // The iPhone records the microphone only and names no source.
        let phone = NowCardState.recording(elapsed: 5, alwaysOnPaused: false, paused: false, sources: .microphone)
        #expect(phone.detail(platform: .iPhone) == nil)
        #expect(phone.accessibilityLabel(platform: .iPhone) == "Recording, 5 seconds.")
        let paused = NowCardState.recording(elapsed: 65, alwaysOnPaused: false, paused: true, sources: .microphone)
        #expect(paused.title(platform: .mac) == "Recording paused")
        #expect(paused.accessibilityLabel(platform: .mac) == "Recording paused, 1 minute 5 seconds. Microphone.")
    }

    @Test func aPausedRecordingIsStillTheRecordingCard() {
        let card = NowCard.resolve(Input(platform: .iPhone, recordingActive: true, recordingMinimised: true,
                                         recordingElapsed: 30, recordingPaused: true))
        #expect(card.main == .recording(elapsed: 30, alwaysOnPaused: false, paused: true, sources: .microphone))
    }

    @Test func alwaysOnUnavailableIsNotPausedByARecording() {
        let card = NowCard.resolve(Input(platform: .iPhone, recordingActive: true, recordingMinimised: true,
                                         alwaysOnOn: true, alwaysOnStatus: .unavailable(.debugBuild)))
        #expect(card.main == .recording(elapsed: 0, alwaysOnPaused: false, paused: false, sources: .microphone))
    }

    @Test func setupFailedWording() {
        let card = NowCard.resolve(Input(platform: .iPhone, libraryIsEmpty: false, setupFailureDetail: "Models are missing"))
        #expect(card.main == .setupFailed(detail: "Models are missing"))
        #expect(card.title == "Speech models couldn't load")
        #expect(card.detail == "Models are missing")
        #expect(card.main?.action == .tryAgain)
        #expect(card.main?.actionTitle == "Try Again")
        #expect(card.main?.symbol == "exclamationmark.triangle")
        #expect(card.accessibilityLabel == "Speech models couldn't load. Models are missing")
        // No detail: the standard sentence.
        let bare = NowCard.resolve(Input(platform: .iPhone, libraryIsEmpty: false, setupFailureDetail: ""))
        #expect(bare.main == .setupFailed(detail: ModelManager.Copy.loadFailed))
    }

    @Test func settingUpWithoutAFigureAndOnceReady() {
        let noFigure = NowCardState.settingUp(progress: nil)
        #expect(noFigure.trailing == nil)
        #expect(noFigure.progress == 0)
        #expect(noFigure.accessibilityLabel(platform: .mac) == "Getting ready on this Mac")
        let ready = NowCardState.settingUp(progress: 1)
        #expect(ready.title(platform: .iPhone) == "Ready on this iPhone")
        #expect(ready.detail(platform: .iPhone) == nil)
        #expect(ready.trailing == nil)
        // The percent rounds down, as the setup card's does.
        #expect(NowCardState.settingUp(progress: 0.999).trailing == "99%")
    }

    @Test func setupProgressIsClamped() {
        func progress(_ p: Double) -> NowCardState? {
            NowCardState.resolve(Input(platform: .iPhone, libraryIsEmpty: false, settingUp: true, setupProgress: p))
        }
        #expect(progress(1.4) == .settingUp(progress: 1))
        #expect(progress(-0.2) == .settingUp(progress: 0))
        #expect(progress(.nan) == .settingUp(progress: nil))
    }

    @Test func importingWording() {
        let card = NowCard.resolve(Input(platform: .iPhone, isImporting: true))
        #expect(card.main == .importing)
        #expect(card.title == "Importing audio…")
        #expect(card.detail == nil)
        #expect(card.main?.symbol == nil)
    }

    // MARK: Always-on's other statuses all have a home

    @Test func everyAlwaysOnStatusShowsWhileTheSettingIsOn() {
        func main(_ status: AlwaysOnStatus, platform: DevicePlatform = .iPhone) -> NowCardState? {
            NowCardState.resolve(Input(platform: platform, alwaysOnOn: true, alwaysOnStatus: status))
        }
        #expect(main(.paused(.dictating), platform: .mac) == .alwaysOnPaused(reason: "Paused while dictating"))
        #expect(main(.paused(.recording), platform: .mac) == .alwaysOnPaused(reason: "Paused while recording"))
        #expect(main(.needsYou(.relaunched)) == .alwaysOnPaused(reason: "Paused · open Transcribe to listen"))
        #expect(main(.starting) == .alwaysOnPaused(reason: "Always-on is starting…"))
        // The setting is on and the controller has not caught up yet.
        #expect(main(.off) == .alwaysOnPaused(reason: "Always-on is starting…"))
        #expect(main(.unavailable(.noBuiltInMic), platform: .mac)
            == .alwaysOnPaused(reason: "This Mac has no built-in microphone, so always-on can't run here."))
        for status in [AlwaysOnStatus.listening, .paused(.hot), .needsYou(.call), .starting, .unavailable(.micDenied)] {
            #expect(NowCardState.resolve(Input(platform: .iPhone, alwaysOnStatus: status)) == nil)
        }
    }

    @Test func theStartingLineReadsAsIs() {
        #expect(NowCardState.alwaysOnPaused(reason: "Always-on is starting…").accessibilityLabel(platform: .iPhone)
            == "Always-on is starting…")
    }

    @Test func keepGoingWhilePausedIsThePausedCard() {
        var input = listening()
        input.keepGoingSeconds = 600
        input.alwaysOnStatus = .paused(.hot)
        #expect(NowCardState.resolve(input) == .alwaysOnPaused(reason: "Paused · iPhone is hot"))
    }

    @Test func savingDisablesTheSavesAndSaysSo() {
        var input = listening()
        input.alwaysOnSaving = true
        let card = NowCard.resolve(input)
        #expect(card.isSaving)
        #expect(!card.savesEnabled)
        #expect(card.detail == "Saving…")
        input.keepGoingSeconds = 120
        #expect(NowCard.resolve(input).detail == "Saving…")
        // Not while paused, nor with always-on off.
        input.alwaysOnStatus = .paused(.lowPower)
        #expect(NowCard.resolve(input).detail == nil)
        let off = NowCard.resolve(Input(platform: .iPhone, alwaysOnSaving: true))
        #expect(!off.isSaving)
        #expect(off.savesEnabled)
    }

    // MARK: Priorities

    @Test func mainStatesInOrder() {
        var input = Input(platform: .iPhone, libraryIsEmpty: false, recordingActive: true, recordingMinimised: true,
                          recordingElapsed: 10, alwaysOnOn: true, alwaysOnStatus: .listening, keepGoingSeconds: 90,
                          bufferedSeconds: 600, saveChoices: [.last(5), .all(10)], settingUp: true, setupProgress: 0.5,
                          setupFailureDetail: "x", isImporting: true)
        #expect(NowCardState.resolve(input)?.accessibilityValue == "recording")
        input.recordingMinimised = false
        input.recordingActive = false
        #expect(NowCardState.resolve(input)?.accessibilityValue == "keepGoing")
        input.keepGoingSeconds = nil
        #expect(NowCardState.resolve(input)?.accessibilityValue == "listening")
        input.alwaysOnStatus = .paused(.storage)
        #expect(NowCardState.resolve(input)?.accessibilityValue == "paused")
        input.alwaysOnOn = false
        // A failure wins over setting up (they come from one model manager; the failure is what to act on).
        #expect(NowCardState.resolve(input)?.accessibilityValue == "setupFailed")
        input.setupFailureDetail = nil
        #expect(NowCardState.resolve(input)?.accessibilityValue == "settingUp")
        input.settingUp = false
        #expect(NowCardState.resolve(input)?.accessibilityValue == "importing")
        input.isImporting = false
        #expect(NowCardState.resolve(input) == nil)
    }

    @Test func alwaysOnWinsOverSetup() {
        var input = listening()
        input.settingUp = true
        input.setupProgress = 0.3
        input.setupFailureDetail = "x"
        let card = NowCard.resolve(input)
        #expect(card.main?.accessibilityValue == "listening")
        // Setup is not turned into a notice.
        #expect(card.notice == nil)
    }

    @Test func setupShowsOnlyWithRecordingsInTheLibrary() {
        // An empty library shows the full setup card instead.
        #expect(NowCardState.resolve(Input(platform: .iPhone, libraryIsEmpty: true, settingUp: true)) == nil)
        #expect(NowCardState.resolve(Input(platform: .iPhone, libraryIsEmpty: true, setupFailureDetail: "x")) == nil)
        // An import still shows.
        #expect(NowCardState.resolve(Input(platform: .iPhone, libraryIsEmpty: true, settingUp: true, isImporting: true))
            == .importing)
    }

    @Test func aRecordingWhoseScreenIsUpIsNotTheCard() {
        // The Mac's recording window, or the iPhone's recording sheet: always-on says it is paused.
        let input = Input(platform: .mac, recordingActive: true, alwaysOnOn: true, alwaysOnStatus: .paused(.recording))
        #expect(NowCardState.resolve(input) == .alwaysOnPaused(reason: "Paused while recording"))
        #expect(NowCardState.resolve(Input(platform: .mac, recordingActive: true)) == nil)
    }

    // MARK: Notices

    @Test func noticesInOrder() {
        var input = Input(platform: .mac, hasSyncQuestion: true, syncPaused: true, audioSyncIntroDue: true,
                          updateVersion: "0.8.1", macAudioNeedsOK: true, shortcutsNeedPermission: true)
        #expect(NowCard.resolve(input).notice == .iCloudDecision)
        input.hasSyncQuestion = false
        #expect(NowCard.resolve(input).notice == .syncPaused)
        input.syncPaused = false
        #expect(NowCard.resolve(input).notice == .audioSyncIntro)
        input.audioSyncIntroDue = false
        #expect(NowCard.resolve(input).notice == .updateAvailable(version: "0.8.1"))
        input.updateVersion = nil
        #expect(NowCard.resolve(input).notice == .macAudioNeedsOK)
        input.macAudioNeedsOK = false
        #expect(NowCard.resolve(input).notice == .shortcutsNeedPermission)
        input.shortcutsNeedPermission = false
        #expect(NowCard.resolve(input).notice == nil)
    }

    @Test func macNoticesNeverShowOnTheiPhone() {
        let input = Input(platform: .iPhone, updateVersion: "0.8.1", macAudioNeedsOK: true,
                          shortcutsNeedPermission: true)
        #expect(NowCard.resolve(input).isEmpty)
    }

    @Test func updateAndMacAudioHideWhileRecording() {
        var input = Input(platform: .mac, recordingActive: true, updateVersion: "0.8.1", macAudioNeedsOK: true,
                          shortcutsNeedPermission: true)
        #expect(NowCard.resolve(input).notice == .shortcutsNeedPermission)
        input.shortcutsNeedPermission = false
        #expect(NowCard.resolve(input).notice == nil)
        input.recordingActive = false
        #expect(NowCard.resolve(input).notice == .updateAvailable(version: "0.8.1"))
        // An empty version is no update.
        input.updateVersion = ""
        #expect(NowCard.resolve(input).notice == .macAudioNeedsOK)
    }

    @Test func syncNoticesShowUnderARecording() {
        let input = Input(platform: .iPhone, recordingActive: true, recordingMinimised: true, syncPaused: true)
        let card = NowCard.resolve(input)
        #expect(card.main?.accessibilityValue == "recording")
        #expect(card.notice == .syncPaused)
    }

    @Test func theMacBoardsListeningCardWithAnUpdate() {
        var input = listening(platform: .mac)
        input.updateVersion = "0.8.1"
        let card = NowCard.resolve(input)
        #expect(card.detail == "Last 48 min kept on this Mac")
        #expect(card.notice?.title == "Update available · 0.8.1")
        #expect(card.notice?.linkTitle == "See what's new")
        #expect(card.notice?.target == .updateWindow)
        #expect(card.notice?.accessibilityLabel == "Update available: Transcribe 0.8.1")
        #expect(card.notice?.accessibilityHint == "Shows what’s new and lets you install it")
    }

    @Test func noticeWording() {
        #expect(NowCardNotice.syncPaused.title == "iCloud sync paused")
        #expect(NowCardNotice.syncPaused.target == .iCloudSettings)
        #expect(NowCardNotice.audioSyncIntro.title == "Audio now syncs with iCloud")
        #expect(NowCardNotice.audioSyncIntro.offersTurnOffAndOK)
        #expect(NowCardNotice.audioSyncIntro.target == nil)
        #expect(NowCardNotice.turnOffTitle == "Turn Off")
        #expect(NowCardNotice.okTitle == "OK")
        #expect(NowCardNotice.macAudioNeedsOK.title == "Mac audio needs a one-time OK")
        #expect(NowCardNotice.macAudioNeedsOK.target == .macAudioExplainer)
        #expect(NowCardNotice.shortcutsNeedPermission.title == "Shortcuts need permission")
        #expect(NowCardNotice.shortcutsNeedPermission.target == .shortcutSettings)
        #expect(NowCardNotice.iCloudDecision.linkTitle == nil)
        for notice in [NowCardNotice.iCloudDecision, .syncPaused, .updateAvailable(version: "1"), .macAudioNeedsOK,
                       .shortcutsNeedPermission] {
            #expect(!notice.offersTurnOffAndOK)
            #expect(notice.target != nil)
        }
    }

    // MARK: Listening's minutes and Save pills

    @Test func listeningMinutesAgreeWithAll() {
        // All's N, not the rounded reach: 47 min 20 s reads 48, as "All 48" does.
        #expect(NowCard.keptMinutes(bufferedSeconds: 47 * 60 + 20, choices: [.last(5), .last(15), .all(48)]) == 48)
        // A full buffer.
        #expect(NowCard.keptMinutes(bufferedSeconds: 3600, choices: [.last(5), .last(15), .last(60)]) == 60)
        // Nothing to save yet.
        #expect(NowCard.keptMinutes(bufferedSeconds: 2, choices: []) == 0)
        #expect(NowCard.keptMinutes(bufferedSeconds: 89, choices: []) == 1)
        #expect(NowCard.keptMinutes(bufferedSeconds: 7200, choices: []) == 60)
    }

    @Test func listeningDetailEdges() {
        #expect(NowCardCopy.listeningDetail(minutes: 0, platform: .iPhone) == "Under 1 min kept on this iPhone")
        #expect(NowCardCopy.listeningDetail(minutes: 1, platform: .iPhone) == "Last 1 min kept on this iPhone")
        #expect(NowCardCopy.listeningDetail(minutes: 60, platform: .iPhone) == "Last 1 h kept on this iPhone")
        #expect(NowCardState.listening(minutes: 0, saves: []).accessibilityLabel(platform: .iPhone)
            == "Always-on is listening. Under 1 minute kept on this iPhone.")
        #expect(NowCardState.listening(minutes: 60, saves: []).accessibilityLabel(platform: .mac)
            == "Always-on is listening. Last 1 hour kept on this Mac.")
    }

    /// The pills for a buffer of one run of `seconds` ending now, through the real save choices.
    func pills(reaching seconds: TimeInterval) -> [String] {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let segment = BufferSegment(name: "segment", start: now.addingTimeInterval(-seconds), run: "0000000a", seq: 0,
                                    frames: Int((seconds * Double(AlwaysOnBuffer.sampleRate)).rounded()))
        let choices = SaveChoices.resolve([segment], now: now).map { (choice: SaveChoice) -> SaveChoiceValue in
            switch choice {
            case .last(let minutes): return .last(minutes)
            case .all(let minutes): return .all(minutes)
            }
        }
        return NowCard.saves(choices).map(\.title)
    }

    @Test func savePillsAtTheBuffersEdges() {
        #expect(pills(reaching: 2) == [])                          // under 3 s heard: nothing to save yet
        #expect(pills(reaching: 3) == ["All 1"])
        #expect(pills(reaching: 299) == ["All 5"])                 // 5 min only from 5 min kept
        #expect(pills(reaching: 300) == ["All 5"])                 // "5 min" would save the same as "All 5"
        #expect(pills(reaching: 301) == ["5 min", "All 6"])
        #expect(pills(reaching: 899) == ["5 min", "All 15"])       // 15 min only from 15 min kept
        #expect(pills(reaching: 900) == ["5 min", "All 15"])
        #expect(pills(reaching: 901) == ["5 min", "15 min", "All 16"])
        #expect(pills(reaching: 48 * 60) == ["5 min", "15 min", "All 48"])
        #expect(pills(reaching: 3599) == ["5 min", "15 min", "All 60"])
        #expect(pills(reaching: 3600) == ["5 min", "15 min", "All 60"])  // full: the last hour
        #expect(pills(reaching: 5400) == ["5 min", "15 min", "All 60"])
    }

    @Test func savePillsSaveWhatThePanelSaves() {
        let full = NowCard.saves([.last(5), .last(15), .last(60)])
        #expect(full.map(\.choice) == [.last(5), .last(15), .last(60)])
        #expect(full.map(\.slot) == [.five, .fifteen, .all])
        #expect(full.map(\.accessibilityLabel)
            == ["Save the last 5 minutes", "Save the last 15 minutes", "Save the last hour"])
        let partial = NowCard.saves([.last(5), .all(9)])
        #expect(partial.map(\.choice) == [.last(5), .all(9)])
        #expect(partial.map(\.accessibilityLabel) == ["Save the last 5 minutes", "Save all 9 minutes"])
        #expect(NowCard.saves([.all(1)]).map(\.accessibilityLabel) == ["Save all 1 minute"])
        #expect(NowCard.saves([]) == [])
    }
}
