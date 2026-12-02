import XCTest

/// Always-on listening on the iPhone with the fake engine (design §11, §16): the consent sheet from Settings, the
/// Library's pill and the panel it opens (the save buttons, a save that becomes a processed recording, Keep going, Turn
/// Off, with and without Keep going's save), the hand-off to a recording, and the paused and unavailable states the
/// fake capture and conditions play out.
///
/// Every launch here runs the real clock (`now: nil`): with a frozen clock the fake capture's segments soon read as
/// future-dated (design §16). So a 20-minute seed reads "All 20 min" or, a few seconds later, "All 21 min" (the reach
/// rounds up to whole minutes), and either is right.
final class AlwaysOnFlowTests: FlowTestCase {
    // MARK: Consent

    /// The first switch-on opens the consent sheet. Not Now leaves the switch off; Turn On turns it on, and the
    /// Library then shows the pill. The switch is on Settings → Always-on, whose row on the root reads its state.
    @MainActor func testConsentFromSettings() {
        let app = launch(alwaysOn: "consent")
        app.waitFor(AX.Library.emptyState, timeout: 20)
        XCTAssertFalse(app.element(AX.AlwaysOn.pill).exists, "No pill while always-on is off")
        app.openSettings()
        Wait.check(app.scrollTo(AX.Settings.alwaysOnRow), "the Always-on row reading Off") { $0.label.contains("Off") }
        app.openSettingsPage("alwaysOn")

        let toggle = app.scrollTo(AX.AlwaysOn.settingsToggle)
        XCTAssertFalse(toggle.isOn, "Always-on is off by default")
        Wait.label(app.element(AX.AlwaysOn.settingsFootnote), contains: "Keeps the last hour of sound")

        // Not Now: the sheet closes and the switch stays off.
        toggle.flipSwitch()
        app.waitFor(AX.AlwaysOn.consentSheet)
        app.waitFor(AX.AlwaysOn.consentNotNow).press()
        app.waitForGone(AX.AlwaysOn.consentSheet)
        Wait.switchState(app.element(AX.AlwaysOn.settingsToggle), on: false)
        XCTAssertFalse(app.element(AX.AlwaysOn.settingsStatus).exists, "No status row while off")

        // The consent was not given, so the switch asks again. Turn On.
        app.scrollTo(AX.AlwaysOn.settingsToggle).flipSwitch()
        app.waitFor(AX.AlwaysOn.consentSheet)
        app.waitFor(AX.AlwaysOn.consentTurnOn).press()
        app.waitForGone(AX.AlwaysOn.consentSheet)
        Wait.switchState(app.element(AX.AlwaysOn.settingsToggle), on: true)
        app.waitFor(AX.AlwaysOn.settingsStatus)
        Wait.label(app.element(AX.AlwaysOn.settingsFootnote), contains: "Listening with the built-in microphone")

        // Back on the root, the row reads listening; back in the Library, the pill does.
        app.goBack()
        Wait.check(app.scrollTo(AX.Settings.alwaysOnRow), "the Always-on row reading Listening", timeout: 15) {
            $0.label.contains("Listening")
        }
        app.goBack()
        app.waitFor(AX.Library.screen)
        Wait.label(app.waitFor(AX.AlwaysOn.pill), contains: "Listening", timeout: 15)
    }

    // MARK: Panel and saving

    /// A 20-minute buffer offers Last 5 min, Last 15 min and All 20 min (no Last hour). Last 5 min saves a recording,
    /// which the Library shows and which processes like any recording.
    @MainActor func testPanelSavesTheLastFiveMinutes() {
        let app = launch(alwaysOn: "on,buffer:20", script: "newVoices")
        openPanel(app)

        app.waitFor(AX.AlwaysOn.save5)
        app.waitFor(AX.AlwaysOn.save15)
        let all = app.waitFor(AX.AlwaysOn.saveAll)
        Wait.check(all, "All 20 min (or 21 min once the reach has grown)") {
            ["All 20 min", "All 21 min"].contains($0.label)
        }
        XCTAssertFalse(app.element(AX.AlwaysOn.save60).exists, "No Last hour for a 20-minute buffer")
        Wait.label(app.element(AX.AlwaysOn.panelStatus), contains: "Listening")

        app.element(AX.AlwaysOn.save5).press()
        // The seed ends at launch and the fake capture carries on from there, so the five minutes have no gap.
        Wait.label(app.waitFor(AX.AlwaysOn.toast, timeout: 15), equals: "Saved the last 5 min")
        app.waitFor(AX.AlwaysOn.toastOpen)
        XCTAssertFalse(app.element(AX.AlwaysOn.toastDelete).exists, "Only Keep going's save offers Delete")

        // The panel's toast sits at its bottom edge, so Close works while it shows.
        XCTAssertTrue(app.element(AX.AlwaysOn.toast).exists, "Close is pressed while the toast still shows")
        closePanel(app)

        // The saved span is a normal recording: it processes to a transcript with the script's two new voices.
        app.waitFor(AX.Library.card(0), timeout: 15)
        app.assertCount(1, of: AX.Library.card)
        app.waitForFinished(card: 0)
        // The Library's copy of the toast sits over the top of the first row for its 8 s; open the row once it went.
        app.waitForGone(AX.AlwaysOn.toast, timeout: 15)
        app.openCard(0)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.speakers, timeout: 15)
        Wait.label(app.waitFor(AX.Transcript.speaker(1)), equals: "Speaker 1")
        Wait.label(app.waitFor(AX.Transcript.speaker(2)), equals: "Speaker 2")
    }

    /// The panel's field saves a typed number of minutes, and refuses more than the buffer holds.
    @MainActor func testPanelSavesATypedNumberOfMinutes() {
        let app = launch(alwaysOn: "on,buffer:20", script: "newVoices")
        openPanel(app)

        let field = app.waitFor(AX.AlwaysOn.customMinutes)
        let save = app.waitFor(AX.AlwaysOn.saveCustom)
        XCTAssertFalse(save.isEnabled, "Nothing is typed yet")
        XCTAssertFalse(app.element(AX.AlwaysOn.customHint).exists)

        // More than the 20 minutes buffered: Save stays off, and a line says how much there is.
        field.press()
        field.typeText("45")
        Wait.label(app.waitFor(AX.AlwaysOn.customHint), contains: "or less")
        Wait.check(save, "Save is off for more than the buffer holds") { !$0.isEnabled }

        field.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "7")
        app.waitForGone(AX.AlwaysOn.customHint)
        Wait.check(save, "Save is on for 7 of 20 minutes") { $0.isEnabled }
        save.press()
        Wait.label(app.waitFor(AX.AlwaysOn.toast, timeout: 15), equals: "Saved the last 7 min")
        app.waitFor(AX.AlwaysOn.toastOpen)

        closePanel(app)
        app.waitFor(AX.Library.card(0), timeout: 15)
        app.assertCount(1, of: AX.Library.card)
    }

    /// Keep going on: the pill says how much it keeps. Off: what it kept is saved, and the toast offers Open and
    /// Delete; Delete removes that recording.
    @MainActor func testKeepGoingSavesWhenTurnedOffAndDeleteRemovesIt() {
        let app = launch(alwaysOn: "on,buffer:20")
        openPanel(app)

        let keepGoing = app.scrollTo(AX.AlwaysOn.keepGoing)
        XCTAssertFalse(keepGoing.isOn)
        keepGoing.flipSwitch()
        Wait.switchState(app.element(AX.AlwaysOn.keepGoing), on: true)
        Wait.label(app.element(AX.AlwaysOn.keepGoingFootnote), contains: "Turning it off saves everything since")
        closePanel(app)

        Wait.label(app.waitFor(AX.AlwaysOn.pill), contains: "Keep going ·", timeout: 15)
        XCTAssertFalse(app.element(AX.Library.card(0)).exists, "Keep going saves nothing while it is on")

        openPanel(app, reading: "Keep going ·")
        app.scrollTo(AX.AlwaysOn.keepGoing).flipSwitch()
        // Keep going held the 20 minutes already buffered as well as what came after (design §6).
        Wait.check(app.waitFor(AX.AlwaysOn.toast, timeout: 20), "“Saved 20 min” to “Saved 22 min”") {
            ["Saved 20 min", "Saved 21 min", "Saved 22 min"].contains($0.textValue)
        }
        app.waitFor(AX.AlwaysOn.toastOpen)
        app.waitFor(AX.AlwaysOn.toastDelete).press()
        app.waitForGone(AX.AlwaysOn.toast)
        Wait.switchState(app.element(AX.AlwaysOn.keepGoing), on: false)
        closePanel(app)

        app.waitForGone(AX.Library.card(0), timeout: 15)
        app.waitFor(AX.Library.emptyState)
        Wait.label(app.waitFor(AX.AlwaysOn.pill), contains: "Listening", timeout: 15)
    }

    /// Turning always-on off with Keep going on saves what it kept: the panel closes, and the Library's toast offers
    /// Open and Delete over the new recording (owner decision 1).
    @MainActor func testTurnOffWithKeepGoingSavesAndOffersDelete() {
        let app = launch(alwaysOn: "on,buffer:20")
        openPanel(app)
        app.scrollTo(AX.AlwaysOn.keepGoing).flipSwitch()
        Wait.switchState(app.element(AX.AlwaysOn.keepGoing), on: true)
        closePanel(app)

        openPanel(app, reading: "Keep going ·")
        app.scrollTo(AX.AlwaysOn.turnOff).press()
        app.waitForGone(AX.AlwaysOn.panel, timeout: 20)
        Wait.check(app.waitFor(AX.AlwaysOn.toast, timeout: 20), "“Saved 20 min” to “Saved 22 min” on the Library") {
            ["Saved 20 min", "Saved 21 min", "Saved 22 min"].contains($0.textValue)
        }
        app.waitFor(AX.AlwaysOn.toastOpen)
        app.waitFor(AX.AlwaysOn.toastDelete)
        app.waitForGone(AX.AlwaysOn.pill)
        app.waitFor(AX.Library.card(0), timeout: 15)
        app.assertCount(1, of: AX.Library.card)
    }

    // MARK: Hand-off to a recording

    /// A recording pauses always-on: its pill gives way to the live strip (the record key while a recording is
    /// minimised), Settings reads it as paused while recording, and it listens again once the recording stops.
    @MainActor func testARecordingTakesThePillsPlace() {
        let app = launch(alwaysOn: "on", script: "newVoices")
        Wait.label(app.waitFor(AX.AlwaysOn.pill, timeout: 20), contains: "Listening", timeout: 15)

        app.waitFor(AX.Library.recordButton).press()
        app.waitFor(AX.Recording.screen)
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.label, timeout: 5)
        app.element(AX.Recording.minimiseButton).press()

        Wait.label(app.waitFor(AX.Library.recordingPill), contains: "Show recording")
        XCTAssertFalse(app.element(AX.Library.recordButton).exists, "The record key is the live strip now")
        XCTAssertFalse(app.element(AX.AlwaysOn.pill).exists, "The always-on pill hides while recording")
        // Always-on yielded the microphone to the recording.
        app.openSettingsPage("alwaysOn")
        Wait.label(app.scrollTo(AX.AlwaysOn.settingsStatus), equals: "Paused while recording", timeout: 15)
        app.goBack()
        app.goBack()
        app.waitFor(AX.Library.screen)

        app.waitFor(AX.Library.recordingPill).press()
        app.waitFor(AX.Recording.screen)
        app.element(AX.Recording.stopButton).press()
        app.waitFor(AX.Transcript.screen)
        app.goBack()
        app.waitFor(AX.Library.screen)
        app.waitForGone(AX.Library.recordingPill)
        app.waitFor(AX.Library.recordButton)
        Wait.label(app.waitFor(AX.AlwaysOn.pill), contains: "Listening", timeout: 15)
        // The meeting is the only recording: always-on saved nothing of its own, and it processes as usual.
        app.assertCount(1, of: AX.Library.card)
        app.waitForFinished(card: 0)
    }

    // MARK: Paused and unavailable

    @MainActor func testLowPowerModePauses() {
        let app = launch(alwaysOn: "on", fact: "lowPower")
        Wait.label(app.waitFor(AX.AlwaysOn.pill, timeout: 20), equals: "Paused · Low Power Mode", timeout: 15)
    }

    /// An interruption reads as a call or another app (owner, 2026-11-28): iOS does not say which took the microphone.
    /// It resumes only on a heartbeat (a minute) or a return to the front, so the pause is read well before that.
    @MainActor func testAnInterruptionPauses() {
        let app = launch(alwaysOn: "on", fact: "call")
        Wait.label(app.waitFor(AX.AlwaysOn.pill, timeout: 20),
                   equals: "Paused · a call or another app has the microphone", timeout: 15)
    }

    /// Always-on cannot run beside other audio here: the panel says why, and nothing reads as listening. What it had
    /// buffered before is still this copy's (and still pruned), so it can still be saved.
    @MainActor func testCannotMixIsUnavailable() {
        let app = launch(alwaysOn: "on,buffer:20", fact: "cannotMix")
        let pill = app.waitFor(AX.AlwaysOn.pill, timeout: 20)
        Wait.label(pill, equals: "Not available", timeout: 15)
        XCTAssertFalse(pill.label.contains("Listening"))

        pill.press()
        app.waitFor(AX.AlwaysOn.panel)
        Wait.label(app.waitFor(AX.AlwaysOn.panelUnavailable),
                   equals: "Always-on can't run beside other audio on this iPhone, so it's off.")
        app.waitFor(AX.AlwaysOn.save5)
        app.waitFor(AX.AlwaysOn.saveAll)
        closePanel(app)

        app.openSettings()
        Wait.check(app.scrollTo(AX.Settings.alwaysOnRow), "the Always-on row reading Not available") {
            $0.label.contains("Not available")
        }
        app.openSettingsPage("alwaysOn")
        Wait.label(app.scrollTo(AX.AlwaysOn.settingsUnavailable),
                   equals: "Always-on can't run beside other audio on this iPhone, so it's off.")
    }

    // MARK: Turning it off

    @MainActor func testTurnOffInThePanelRemovesThePill() {
        let app = launch(alwaysOn: "on,buffer:5")
        openPanel(app)
        app.scrollTo(AX.AlwaysOn.turnOff).press()
        app.waitForGone(AX.AlwaysOn.panel)
        app.waitForGone(AX.AlwaysOn.pill)
        // Nothing was saved: turning it off deletes what wasn't saved.
        app.waitFor(AX.Library.emptyState)

        app.openSettingsPage("alwaysOn")
        Wait.switchState(app.scrollTo(AX.AlwaysOn.settingsToggle), on: false)
    }

    // MARK: Helpers

    /// The `empty` seed with always-on's hooks, on the real clock.
    @MainActor private func launch(alwaysOn: String, fact: String? = nil, script: String? = nil) -> XCUIApplication {
        var env = ["TRANSCRIBE_ALWAYS_ON": alwaysOn]
        if let fact { env["TRANSCRIBE_ALWAYS_ON_FACT"] = fact }
        return UITestApp.launch(seed: "empty", script: script, now: nil, extraEnvironment: env)
    }

    /// Waits for the pill to read listening (or `reading`), then opens the panel.
    @MainActor @discardableResult
    private func openPanel(_ app: XCUIApplication, reading: String = "Listening",
                           file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let pill = app.waitFor(AX.AlwaysOn.pill, timeout: 20, file: file, line: line)
        Wait.label(pill, contains: reading, timeout: 15, file: file, line: line)
        pill.press()
        return app.waitFor(AX.AlwaysOn.panel, file: file, line: line)
    }

    @MainActor private func closePanel(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.AlwaysOn.panelClose, file: file, line: line).press()
        app.waitForGone(AX.AlwaysOn.panel, file: file, line: line)
    }
}
