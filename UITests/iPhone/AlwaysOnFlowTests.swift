import XCTest

/// Always-on listening on the iPhone with the fake engine (design §11, §16): the consent sheet from Settings, the
/// home's Now card (the redesign of 2026-12-16 replaced the Library's pill: value listening | keepGoing | paused, its
/// sentence on `home.nowCard.open` or `home.nowCard.heading`) and the panel it opens (the save buttons, a save that
/// becomes a processed recording, Keep going, Turn Off, with and without Keep going's save), the hand-off to a
/// recording, and the paused and unavailable states the fake capture and conditions play out.
///
/// Every launch here runs the real clock (`now: nil`): with a frozen clock the fake capture's segments soon read as
/// future-dated (design §16). So a 20-minute seed reads "All 20 min" or, a few seconds later, "All 21 min" (the reach
/// rounds up to whole minutes), and either is right.
final class AlwaysOnFlowTests: FlowTestCase {
    // MARK: Consent

    /// The first switch-on opens the consent sheet. Not Now leaves the switch off; Turn On turns it on, and the
    /// home then shows the listening card. The switch is on Settings → Always-on, whose row on the root reads its state.
    @MainActor func testConsentFromSettings() {
        let app = launch(alwaysOn: "consent")
        app.waitFor(AX.Home.empty, timeout: 20)
        XCTAssertFalse(app.element(AX.NowCard.card).exists, "No Now card while always-on is off")
        app.portAOpenSettings()
        Wait.check(app.scrollTo(AX.Settings.row("alwaysOn")), "the Always-on row reading Off") { Self.state($0) == "Off" }
        app.portAOpenSettingsPage("alwaysOn")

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

        // Back on the root, the row reads listening; back on the home, the Now card does.
        app.goBack()
        Wait.check(app.scrollTo(AX.Settings.row("alwaysOn")), "the Always-on row reading Listening", timeout: 15) {
            Self.state($0).contains("Listening")
        }
        app.portAOpenHome()
        Wait.value(app.waitFor(AX.NowCard.card), equals: "listening", timeout: 15)
        Wait.label(app.waitFor(AX.NowCard.heading), contains: "Always-on is listening")
    }

    // MARK: Panel and saving

    /// A 20-minute buffer offers Last 5 min, Last 15 min and All 20 min (no Last hour). Last 5 min saves a recording,
    /// which the home shows and which processes like any recording.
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
        app.waitFor(AX.Home.row(0), timeout: 15)
        app.assertCount(1, of: AX.Home.row)
        app.portAWaitForFinished(row: 0)
        // The home's copy of the toast may sit over the first row for its 8 s; open the row once it went.
        app.waitForGone(AX.AlwaysOn.toast, timeout: 15)
        app.portAOpenRow(0)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.speakers, timeout: 15)
        app.portAWaitChip(0, unnamed: "Speaker 1")
        app.portAWaitChip(1, unnamed: "Speaker 2")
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
        app.waitFor(AX.Home.row(0), timeout: 15)
        app.assertCount(1, of: AX.Home.row)
    }

    /// Keep going on: the Now card says how much it keeps. Off: what it kept is saved, and the toast offers Open and
    /// Delete; Delete removes that recording.
    @MainActor func testKeepGoingSavesWhenTurnedOffAndDeleteRemovesIt() {
        let app = launch(alwaysOn: "on,buffer:20")
        openPanel(app)

        let keepGoing = app.scrollTo(AX.AlwaysOn.keepGoing)
        XCTAssertFalse(keepGoing.isOn)
        keepGoing.flipSwitch()
        Wait.switchState(app.element(AX.AlwaysOn.keepGoing), on: true)
        Wait.label(app.element(AX.AlwaysOn.keepGoingFootnote), contains: "Turning Keep going off saves what it has kept")
        closePanel(app)

        Wait.value(app.waitFor(AX.NowCard.card), equals: "keepGoing", timeout: 15)
        Wait.label(app.waitFor(AX.NowCard.open), contains: "Keep going is on.")
        XCTAssertFalse(app.element(AX.Home.row(0)).exists, "Keep going saves nothing while it is on")

        openPanel(app, state: "keepGoing")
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

        app.waitForGone(AX.Home.row(0), timeout: 15)
        app.waitFor(AX.Home.empty)
        Wait.value(app.waitFor(AX.NowCard.card), equals: "listening", timeout: 15)
    }

    /// Turning always-on off with Keep going on saves what it kept: the panel closes, and the home's toast offers
    /// Open and Delete over the new recording (owner decision 1).
    @MainActor func testTurnOffWithKeepGoingSavesAndOffersDelete() {
        let app = launch(alwaysOn: "on,buffer:20")
        openPanel(app)
        app.scrollTo(AX.AlwaysOn.keepGoing).flipSwitch()
        Wait.switchState(app.element(AX.AlwaysOn.keepGoing), on: true)
        closePanel(app)

        openPanel(app, state: "keepGoing")
        app.scrollTo(AX.AlwaysOn.turnOff).press()
        app.waitForGone(AX.AlwaysOn.panel, timeout: 20)
        Wait.check(app.waitFor(AX.AlwaysOn.toast, timeout: 20), "“Saved 20 min” to “Saved 22 min” on the home") {
            ["Saved 20 min", "Saved 21 min", "Saved 22 min"].contains($0.textValue)
        }
        app.waitFor(AX.AlwaysOn.toastOpen)
        app.waitFor(AX.AlwaysOn.toastDelete)
        app.waitForGone(AX.NowCard.card)
        app.waitFor(AX.Home.row(0), timeout: 15)
        app.assertCount(1, of: AX.Home.row)
    }

    // MARK: Hand-off to a recording

    /// A recording pauses always-on: the listening card gives way to the red recording card (which says always-on is
    /// paused; the record key shows the recording), Settings reads it as paused while recording, and it listens again
    /// once the recording stops.
    @MainActor func testARecordingTakesThePillsPlace() {
        let app = launch(alwaysOn: "on", script: "newVoices")
        Wait.value(app.waitFor(AX.NowCard.card, timeout: 20), equals: "listening", timeout: 15)

        app.portAStartRecording()
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.label, timeout: 5)
        app.element(AX.Recording.minimiseButton).press()

        Wait.value(app.waitFor(AX.NowCard.card), equals: "recording")
        Wait.label(app.waitFor(AX.NowCard.open), contains: "Always-on is paused")
        Wait.label(app.element(AX.Home.recordKey), equals: "Show recording")
        XCTAssertFalse(app.element(AX.NowCard.options).exists, "The listening card hides while recording")
        // Always-on yielded the microphone to the recording.
        app.portAOpenSettingsPage("alwaysOn")
        Wait.label(app.scrollTo(AX.AlwaysOn.settingsStatus), equals: "Paused while recording", timeout: 15)
        app.portAOpenHome()

        app.waitFor(AX.Home.recordKey).press()
        app.waitFor(AX.Recording.screen)
        app.element(AX.Recording.stopButton).press()
        app.waitFor(AX.Transcript.screen)
        app.goBack()
        app.waitFor(AX.Home.screen)
        Wait.label(app.waitFor(AX.Home.recordKey), equals: "Start recording")
        Wait.value(app.waitFor(AX.NowCard.card), equals: "listening", timeout: 15)
        // The meeting is the only recording: always-on saved nothing of its own, and it processes as usual.
        app.assertCount(1, of: AX.Home.row)
        app.portAWaitForFinished(row: 0)
    }

    // MARK: Paused and unavailable

    @MainActor func testLowPowerModePauses() {
        let app = launch(alwaysOn: "on", fact: "lowPower")
        Wait.value(app.waitFor(AX.NowCard.card, timeout: 20), equals: "paused", timeout: 15)
        Wait.label(app.waitFor(AX.NowCard.open), equals: "Always-on. Paused · Low Power Mode", timeout: 15)
    }

    /// An interruption reads as a call or another app (owner, 2026-11-28): iOS does not say which took the microphone.
    /// It resumes only on a heartbeat (a minute) or a return to the front, so the pause is read well before that.
    @MainActor func testAnInterruptionPauses() {
        let app = launch(alwaysOn: "on", fact: "call")
        Wait.value(app.waitFor(AX.NowCard.card, timeout: 20), equals: "paused", timeout: 15)
        Wait.label(app.waitFor(AX.NowCard.open),
                   equals: "Always-on. Paused · a call or another app has the microphone", timeout: 15)
    }

    /// Always-on cannot run beside other audio here: the panel says why, and nothing reads as listening. What it had
    /// buffered before is still this copy's (and still pruned), so it can still be saved.
    @MainActor func testCannotMixIsUnavailable() {
        let app = launch(alwaysOn: "on,buffer:20", fact: "cannotMix")
        Wait.value(app.waitFor(AX.NowCard.card, timeout: 20), equals: "paused", timeout: 15)
        let card = app.waitFor(AX.NowCard.open)
        Wait.label(card, equals: "Always-on can't run beside other audio on this iPhone, so it's off.", timeout: 15)
        XCTAssertFalse(card.label.lowercased().contains("listening"))
        XCTAssertFalse(app.element(AX.NowCard.save5).exists, "Nothing reads as listening")

        card.press()
        app.waitFor(AX.AlwaysOn.panel)
        Wait.label(app.waitFor(AX.AlwaysOn.panelUnavailable),
                   equals: "Always-on can't run beside other audio on this iPhone, so it's off.")
        app.waitFor(AX.AlwaysOn.save5)
        app.waitFor(AX.AlwaysOn.saveAll)
        closePanel(app)

        app.portAOpenSettings()
        Wait.check(app.scrollTo(AX.Settings.row("alwaysOn")), "the Always-on row reading Not available") {
            Self.state($0).contains("Not available")
        }
        app.portAOpenSettingsPage("alwaysOn")
        Wait.label(app.scrollTo(AX.AlwaysOn.settingsUnavailable),
                   equals: "Always-on can't run beside other audio on this iPhone, so it's off.")
    }

    // MARK: Turning it off

    @MainActor func testTurnOffInThePanelRemovesThePill() {
        let app = launch(alwaysOn: "on,buffer:5")
        openPanel(app)
        app.scrollTo(AX.AlwaysOn.turnOff).press()
        // The buffer holds unsaved sound, so it asks first (issue #109); Delete Now deletes it.
        app.waitFor(AX.AlwaysOn.offDelete).press()
        app.waitForGone(AX.AlwaysOn.panel)
        app.waitForGone(AX.NowCard.card)
        // Nothing was saved, and Delete Now deleted what wasn’t saved.
        app.waitFor(AX.Home.empty)

        app.portAOpenSettingsPage("alwaysOn")
        Wait.switchState(app.scrollTo(AX.AlwaysOn.settingsToggle), on: false)
    }

    // MARK: Helpers

    /// The `empty` seed with always-on's hooks, on the real clock.
    @MainActor private func launch(alwaysOn: String, fact: String? = nil, script: String? = nil) -> XCUIApplication {
        var env = ["TRANSCRIBE_ALWAYS_ON": alwaysOn]
        if let fact { env["TRANSCRIBE_ALWAYS_ON_FACT"] = fact }
        return UITestApp.launch(seed: "empty", script: script, now: nil, extraEnvironment: env)
    }

    /// Waits for the Now card to read listening (or `state`, its value), then opens the panel: the options button
    /// on the listening card, the card itself (`home.nowCard.open`) on Keep going's and the grey one.
    @MainActor @discardableResult
    private func openPanel(_ app: XCUIApplication, state: String = "listening",
                           file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let card = app.waitFor(AX.NowCard.card, timeout: 20, file: file, line: line)
        Wait.value(card, equals: state, timeout: 15, file: file, line: line)
        app.waitFor(state == "listening" ? AX.NowCard.options : AX.NowCard.open, file: file, line: line).press()
        return app.waitFor(AX.AlwaysOn.panel, file: file, line: line)
    }

    /// A Settings state row's state (its value; the label is the title).
    @MainActor private static func state(_ row: XCUIElement) -> String {
        (row.value as? String) ?? ""
    }

    @MainActor private func closePanel(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.AlwaysOn.panelClose, file: file, line: line).press()
        app.waitForGone(AX.AlwaysOn.panel, file: file, line: line)
    }
}
