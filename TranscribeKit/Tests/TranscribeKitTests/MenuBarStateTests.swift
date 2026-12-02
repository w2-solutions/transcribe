import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Mac menu bar item: which icon it shows, and when its record item can start or stop a recording.
@Suite struct MenuBarStateTests {
    static func resolve(_ recorder: RecorderController.State, dictationBusy: Bool = false,
                        launched: Bool = true) -> MenuBarState {
        MenuBarState.resolve(recorder: recorder, dictationBusy: dictationBusy, launched: launched)
    }

    @Test func idleOffersANewRecording() {
        let state = Self.resolve(.idle)
        #expect(state == MenuBarState(icon: .idle, label: "Transcribe", recordTitle: "New Recording", recordEnabled: true))
    }

    @Test func aRunningRecordingShowsTheDotAndOffersStop() {
        for recorder: RecorderController.State in [.recording, .paused(.user), .paused(.interruption), .paused(.routeLost)] {
            let state = Self.resolve(recorder)
            #expect(state == MenuBarState(icon: .recording, label: "Transcribe, recording", recordTitle: "Stop Recording",
                                          recordEnabled: true), "\(recorder)")
        }
    }

    @Test func startingAndStoppingShowTheDotButCannotBeChosen() {
        for recorder: RecorderController.State in [.starting, .stopping] {
            let state = Self.resolve(recorder)
            #expect(state.icon == .recording, "\(recorder)")
            #expect(state.recordTitle == "Stop Recording", "\(recorder)")
            #expect(!state.recordEnabled, "\(recorder)")
        }
    }

    @Test func nothingStartsBeforeLaunchHasFinished() {
        let state = Self.resolve(.idle, launched: false)
        #expect(state.recordTitle == "New Recording")
        #expect(!state.recordEnabled)
        #expect(state.icon == .idle)
    }

    @Test func theHUDForARecordingStartedFromTheMenuNamesNoShortcut() {
        for source in [CaptureSources.both, .microphone, .macAudio] {
            let message = MenuBarCopy.recordingStarted(source: source)
            #expect(message.title == "Recording started")
            #expect(message.detail?.contains("fn") == false && message.detail?.contains("Press") == false)
            #expect(message.tone == .record)
            #expect(message.action == nil)
        }
    }

    /// Redesign §5.5: the menu bar's HUD names the source it records.
    @Test func recordingStartedNamesTheSource() {
        let both = MenuBarCopy.recordingStarted(source: .both)
        #expect(both.title == "Recording started")
        #expect(both.detail == "Microphone and Mac audio.")
        #expect(both.tone == .record && both.action == nil && both.symbol == "record.circle.fill")
        #expect(MenuBarCopy.recordingStarted(source: .microphone).detail == "Microphone.")
        #expect(MenuBarCopy.recordingStarted(source: .macAudio).detail == "Mac audio only.")
    }

    @Test func aDictationBlocksANewRecording() {
        let state = Self.resolve(.idle, dictationBusy: true)
        #expect(state.recordTitle == "New Recording")
        #expect(!state.recordEnabled)
    }

    // MARK: Always-on

    static func listening(keepGoing: Bool = false, choices: [SaveChoiceValue] = [.last(5), .last(15), .all(20)],
                          status: AlwaysOnStatus = .listening) -> AlwaysOnMenuInput {
        AlwaysOnMenuInput(status: status, keepGoingOn: keepGoing, choices: choices, enabled: true,
                          keptSeconds: 72 * 60, bufferedSeconds: 20 * 60)
    }

    @Test func theListeningIconShowsOnlyWhileIdleAndListening() {
        let state = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true, alwaysOn: Self.listening())
        #expect(state.icon == .listening)
        #expect(state.label == "Transcribe, listening")
        #expect(state.recordTitle == "New Recording" && state.recordEnabled)
        let notListening: [AlwaysOnStatus] = [.starting, .paused(.recording), .paused(.asleep), .paused(.micSilent),
                                              .needsYou(.stopped), .unavailable(.noBuiltInMic), .off]
        for status in notListening {
            let s = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true,
                                         alwaysOn: Self.listening(status: status))
            #expect(s.icon == .idle, "\(status)")
            #expect(s.label == "Transcribe", "\(status)")
        }
    }

    @Test func aRecordingWinsOverListening() {
        for recorder: RecorderController.State in [.starting, .recording, .paused(.user), .stopping] {
            let state = MenuBarState.resolve(recorder: recorder, dictationBusy: false, launched: true,
                                             alwaysOn: Self.listening())
            #expect(state.icon == .recording, "\(recorder)")
            #expect(state.label == "Transcribe, recording", "\(recorder)")
        }
    }

    @Test func everythingIsNilWhileAlwaysOnIsOff() {
        let inputs: [AlwaysOnMenuInput?] = [nil, AlwaysOnMenuInput(status: .off, choices: [.last(5)]),
                                            AlwaysOnMenuInput(status: .listening, choices: [.last(5)], enabled: false)]
        for input in inputs {
            let state = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true, alwaysOn: input)
            #expect(state == MenuBarState(icon: .idle, label: "Transcribe", recordTitle: "New Recording", recordEnabled: true),
                    "\(String(describing: input))")
            #expect(state.alwaysOnStatusLine == nil && state.saveItems.isEmpty && !state.saveEnabled)
            #expect(state.keepGoingItem == nil && state.turnOffTitle == nil)
        }
        // The resolve without always-on is the one it always was.
        #expect(MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true)
                == MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true, alwaysOn: nil))
    }

    @Test func saveItemsFollowTheChoices() {
        let cases: [([SaveChoiceValue], [String])] = [
            ([.all(3)], ["Save All 3 Minutes"]),
            ([.all(1)], ["Save All 1 Minute"]),
            ([.last(5), .all(7)], ["Save Last 5 Minutes", "Save All 7 Minutes"]),
            ([.last(5), .last(15), .all(48)], ["Save Last 5 Minutes", "Save Last 15 Minutes", "Save All 48 Minutes"]),
            ([.last(5), .last(15), .last(60)], ["Save Last 5 Minutes", "Save Last 15 Minutes", "Save Last Hour"]),
        ]
        for (choices, titles) in cases {
            let state = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true,
                                             alwaysOn: Self.listening(choices: choices))
            #expect(state.saveItems.map(\.title) == titles)
            #expect(state.saveItems.map(\.choice) == choices)
            #expect(state.saveEnabled)
        }
        let empty = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true,
                                         alwaysOn: Self.listening(choices: []))
        #expect(empty.saveItems.isEmpty && !empty.saveEnabled)
        #expect(empty.turnOffTitle == "Turn Off Always-On")
    }

    @Test func whenTheSaveItemsCanBeChosen() {
        // Saving during a recording or a dictation reads what was buffered before, so it is allowed.
        for (recorder, busy) in [(RecorderController.State.recording, false), (.idle, true), (.paused(.user), false)] {
            let state = MenuBarState.resolve(recorder: recorder, dictationBusy: busy, launched: true,
                                             alwaysOn: Self.listening(status: busy ? .paused(.dictating) : .paused(.recording)))
            #expect(state.saveEnabled, "\(recorder) \(busy)")
        }
        #expect(!MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: false,
                                      alwaysOn: Self.listening(status: .starting)).saveEnabled)
        // Unavailable: only another copy's buffer, or a build without always-on, cannot be saved from. A microphone
        // that is denied or missing, or a session that cannot mix, leaves this copy's buffer on disk (and still pruned),
        // so what it buffered before stays savable.
        for u in AlwaysOnStatus.Unavailable.allCases {
            let state = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true,
                                             alwaysOn: Self.listening(status: .unavailable(u)))
            #expect(state.saveEnabled == ![.otherCopy, .debugBuild].contains(u), "\(u)")
            #expect(state.saveItems.count == 3, "\(u)")
            #expect(state.alwaysOnStatusLine == "Not available", "\(u)")
        }
        #expect(MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true,
                                     alwaysOn: Self.listening(status: .unavailable(.cannotMix))).saveEnabled)
        #expect(!MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true,
                                      alwaysOn: Self.listening(status: .unavailable(.otherCopy))).saveEnabled)
    }

    @Test func theStatusLineAndKeepGoing() {
        let off = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true, alwaysOn: Self.listening())
        #expect(off.alwaysOnStatusLine == "Listening · last 20 min")
        #expect(off.keepGoingItem == MenuBarState.KeepGoingItem(title: "Keep Going", checked: false, enabled: true))
        #expect(off.turnOffTitle == "Turn Off Always-On")
        let on = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true,
                                      alwaysOn: Self.listening(keepGoing: true))
        #expect(on.alwaysOnStatusLine == "Keep going · 1 h 12 min kept")
        #expect(on.keepGoingItem == MenuBarState.KeepGoingItem(title: "Keep Going", checked: true, enabled: true))
        let paused = MenuBarState.resolve(recorder: .recording, dictationBusy: false, launched: true,
                                          alwaysOn: Self.listening(status: .paused(.recording)))
        #expect(paused.alwaysOnStatusLine == "Paused while recording")
        // Unavailable: Keep going can still be turned off (which saves what it kept), but not on.
        let unavailableOff = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true,
                                                  alwaysOn: Self.listening(status: .unavailable(.otherCopy)))
        #expect(unavailableOff.keepGoingItem?.enabled == false)
        let unavailableOn = MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: true,
                                                 alwaysOn: Self.listening(keepGoing: true, status: .unavailable(.otherCopy)))
        #expect(unavailableOn.keepGoingItem == MenuBarState.KeepGoingItem(checked: true, enabled: true))
        #expect(MenuBarState.resolve(recorder: .idle, dictationBusy: false, launched: false,
                                     alwaysOn: Self.listening(keepGoing: true)).keepGoingItem?.enabled == false)
    }

    @Test func theSavedHUDs() {
        #expect(MenuBarCopy.saved(minutes: 15) == HUDMessage(symbol: "ear", title: "Saved the last 15 minutes",
                                                             tone: .neutral, seconds: 2.5))
        #expect(MenuBarCopy.saved(minutes: 5).title == "Saved the last 5 minutes")
        #expect(MenuBarCopy.saved(minutes: 60).title == "Saved the last hour")
        #expect(MenuBarCopy.savedAll(minutes: 7) == HUDMessage(symbol: "ear", title: "Saved all 7 minutes",
                                                               tone: .neutral, seconds: 2.5))
        #expect(MenuBarCopy.savedAll(minutes: 1).title == "Saved all 1 minute")
        for message in [MenuBarCopy.saved(minutes: 15), MenuBarCopy.savedAll(minutes: 7)] {
            #expect(message.tone != .record && message.action == nil && message.detail == nil)
        }
    }

    @Test func theHUDForEachMenuOutcome() {
        let id = UUID()
        let last = AlwaysOnToast(kind: .saved(.last(15)), recordingID: id, audioSeconds: 880, missedSeconds: 20)
        #expect(MenuBarCopy.hud(for: last) == MenuBarCopy.saved(minutes: 15))
        // A save always-on missed part of says so, as its toast does, never "Saved the last 15 minutes".
        let gappy = AlwaysOnToast(kind: .saved(.last(15)), recordingID: id, audioSeconds: 660, missedSeconds: 240)
        let gappyHUD = MenuBarCopy.hud(for: gappy)
        #expect(gappyHUD.title == "Saved 11 min. Always-on wasn't listening for 4 min of it.")
        #expect(gappyHUD.title == gappy.copy(platform: .mac).text)
        #expect(gappyHUD.tone == .neutral)
        let hour = AlwaysOnToast(kind: .saved(.last(60)), recordingID: id, audioSeconds: 3600)
        #expect(MenuBarCopy.hud(for: hour).title == "Saved the last hour")
        let all = AlwaysOnToast(kind: .saved(.all(7)), recordingID: id, audioSeconds: 420)
        #expect(MenuBarCopy.hud(for: all) == MenuBarCopy.savedAll(minutes: 7))

        let ended = AlwaysOnToast(kind: .keepGoingEnded, recordingID: id, audioSeconds: 74 * 60)
        let endedHUD = MenuBarCopy.hud(for: ended)
        #expect(endedHUD.title == ended.copy(platform: .mac).text)
        #expect(endedHUD.title == "Saved 1 h 14 min")
        #expect(endedHUD.tone == .neutral && endedHUD.symbol == "ear")

        let nothing = MenuBarCopy.hud(for: AlwaysOnToast(kind: .nothingToSave))
        #expect(nothing.title == "Nothing to save yet")
        #expect(nothing.tone == .neutral)

        for kind: AlwaysOnToast.Kind in [.notEnoughSpace, .failed] {
            let toast = AlwaysOnToast(kind: kind)
            let hud = MenuBarCopy.hud(for: toast)
            #expect(hud.title == toast.copy(platform: .mac).text, "\(kind)")
            #expect(hud.tone == .problem, "\(kind)")
        }
        #expect(MenuBarCopy.hud(for: AlwaysOnToast(kind: .notEnoughSpace)).title.contains("this Mac"))
        for toast in [last, all, ended, AlwaysOnToast(kind: .failed)] {
            let hud = MenuBarCopy.hud(for: toast)
            #expect(hud.tone != .record && hud.action == nil)
        }
    }
}
