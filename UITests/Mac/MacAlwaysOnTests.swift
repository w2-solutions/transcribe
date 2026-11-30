import XCTest

/// Always-on listening on the Mac with the fake engine (design §11, §16): its section on Settings' Recording tab and the
/// consent sheet, "Always-On Listening…" in the record control's menu,
/// the sidebar chip's panel popover (a save, Keep going), the footnotes where it cannot run, and the menu bar item's
/// label and Save items, read through Accessibility.
///
/// Every launch runs the real clock (`now: nil`): with a frozen clock the fake capture's segments soon read as
/// future-dated (design §16). A 20-minute seed therefore reads "All 20 min" or, a little later, "All 21 min".
final class MacAlwaysOnTests: FlowTestCase {
    // MARK: Settings and consent

    @MainActor func testSettingsSectionAndConsent() {
        let app = launch(alwaysOn: "consent")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Mac.sidebarFooter)
        XCTAssertFalse(app.element(AX.Mac.sidebarAlwaysOn).exists, "No chip while always-on is off")

        app.openSettings(tab: "recording")
        let toggle = app.scrollTo(AX.AlwaysOn.settingsToggle)
        Wait.switchState(toggle, on: false)
        Wait.label(app.element(AX.AlwaysOn.settingsFootnote), contains: "Keeps the last hour of sound from this Mac")
        XCTAssertFalse(app.element(AX.AlwaysOn.settingsUnavailable).exists, "UI tests have always-on")

        // Not Now: the sheet closes and the switch stays off.
        toggle.flipSwitch()
        app.waitFor(AX.AlwaysOn.consentSheet)
        app.button(AX.AlwaysOn.consentNotNow, title: "Not Now").click()
        app.waitForGone(AX.AlwaysOn.consentSheet)
        Wait.switchState(app.element(AX.AlwaysOn.settingsToggle), on: false)
        XCTAssertFalse(app.element(AX.AlwaysOn.settingsStatus).exists, "No status row while off")

        // The consent was not given, so the switch asks again. Turn On.
        app.scrollTo(AX.AlwaysOn.settingsToggle).flipSwitch()
        app.waitFor(AX.AlwaysOn.consentSheet)
        app.button(AX.AlwaysOn.consentTurnOn, title: "Turn On").click()
        app.waitForGone(AX.AlwaysOn.consentSheet)
        Wait.switchState(app.element(AX.AlwaysOn.settingsToggle), on: true)
        Wait.label(app.waitFor(AX.AlwaysOn.settingsStatus), contains: "Listening", timeout: 15)
        Wait.label(app.element(AX.AlwaysOn.settingsFootnote), contains: "Listening with the built-in microphone")

        // The main window's sidebar shows the chip.
        Wait.label(app.waitFor(AX.Mac.sidebarAlwaysOn), contains: "Listening", timeout: 15)
    }

    /// "Always-On Listening…" in the record control's menu (redesign §3.5.1) while always-on is off: the first time it
    /// asks for consent in the main window; Turn On starts listening, and the item is no longer offered.
    @MainActor func testRecordControlMenuTurnsAlwaysOnOn() {
        let app = launch(alwaysOn: "consent")
        app.waitFor(AX.Mac.main, timeout: 20)
        XCTAssertFalse(app.element(AX.Mac.sidebarAlwaysOn).exists, "No chip while always-on is off")
        app.chooseFromMenu(AX.Mac.toolbarRecordSourceMenu, item: "Always-On Listening…")
        app.waitFor(AX.AlwaysOn.consentSheet)
        XCTAssertFalse(app.element(AX.Mac.recordingWindow).exists, "The menu item records nothing")
        app.button(AX.AlwaysOn.consentTurnOn, title: "Turn On").click()
        app.waitForGone(AX.AlwaysOn.consentSheet)
        Wait.label(app.waitFor(AX.Mac.sidebarAlwaysOn, timeout: 15), contains: "Listening", timeout: 15)

        app.waitFor(AX.Mac.toolbarRecordSourceMenu).press(forDuration: 1.0)
        XCTAssertTrue(app.menuItems["Import Audio…"].firstMatch.waitForExistence(timeout: 5), "The menu is open")
        XCTAssertFalse(app.menuItems["Always-On Listening…"].exists, "Not offered while always-on is on")
        app.typeKey(.escape, modifierFlags: [])
    }

    // MARK: The sidebar chip's panel

    /// The chip opens the panel in a popover: Last 5 min, Last 15 min and All 20 min for a 20-minute buffer (no Last
    /// hour). Last 5 min saves a recording, which the list shows.
    @MainActor func testChipPopoverSavesTheLastFiveMinutes() {
        let app = launch(alwaysOn: "on,buffer:20", script: "newVoices")
        openPanel(app)

        app.waitFor(AX.AlwaysOn.save5)
        app.waitFor(AX.AlwaysOn.save15)
        Wait.check(app.waitFor(AX.AlwaysOn.saveAll), "All 20 min (or 21 min once the reach has grown)") {
            ["All 20 min", "All 21 min"].contains($0.label)
        }
        XCTAssertFalse(app.element(AX.AlwaysOn.save60).exists, "No Last hour for a 20-minute buffer")
        XCTAssertFalse(app.element(AX.AlwaysOn.panelClose).exists, "The Mac's popover has no Close")
        XCTAssertFalse(app.element(AX.AlwaysOn.backgroundFootnote).exists, "The background note is the iPhone's")

        app.element(AX.AlwaysOn.save5).click()
        // The seed ends at launch and the fake capture carries on from there, so the five minutes have no gap.
        Wait.label(app.waitFor(AX.AlwaysOn.toast, timeout: 15), equals: "Saved the last 5 min")
        app.waitFor(AX.AlwaysOn.toastOpen)
        XCTAssertFalse(app.element(AX.AlwaysOn.toastDelete).exists, "Only Keep going's save offers Delete")

        // A saved span is a normal recording.
        app.waitFor(AX.Library.card(0), timeout: 15)
        app.assertCount(1, of: AX.Library.card)
    }

    /// The popover's field saves a typed number of minutes (Return saves), and refuses more than the buffer holds.
    @MainActor func testChipPopoverSavesATypedNumberOfMinutes() {
        let app = launch(alwaysOn: "on,buffer:20", script: "newVoices")
        openPanel(app)

        let field = app.waitFor(AX.AlwaysOn.customMinutes)
        let save = app.waitFor(AX.AlwaysOn.saveCustom)
        XCTAssertFalse(save.isEnabled, "Nothing is typed yet")

        field.click()
        field.typeText("45")
        Wait.label(app.waitFor(AX.AlwaysOn.customHint), contains: "or less")
        Wait.check(save, "Save is off for more than the buffer holds") { !$0.isEnabled }

        field.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "7\r")
        Wait.label(app.waitFor(AX.AlwaysOn.toast, timeout: 15), equals: "Saved the last 7 min")
        app.waitFor(AX.Library.card(0), timeout: 15)
        app.assertCount(1, of: AX.Library.card)
    }

    /// Keep going on: the chip says how much it keeps. Off: what it kept is saved, with Open and Delete on the toast;
    /// Delete removes that recording.
    @MainActor func testKeepGoing() {
        let app = launch(alwaysOn: "on,buffer:20")
        openPanel(app)

        let keepGoing = app.waitFor(AX.AlwaysOn.keepGoing)
        Wait.switchState(keepGoing, on: false)
        keepGoing.flipSwitch()
        Wait.switchState(app.element(AX.AlwaysOn.keepGoing), on: true)
        Wait.label(app.element(AX.AlwaysOn.keepGoingFootnote), contains: "Turning it off saves everything since")
        Wait.label(app.element(AX.Mac.sidebarAlwaysOn), contains: "Keep going ·", timeout: 15)
        Wait.label(app.element(AX.AlwaysOn.panelStatus), contains: "Keep going ·")
        XCTAssertFalse(app.element(AX.Library.card(0)).exists, "Keep going saves nothing while it is on")

        app.element(AX.AlwaysOn.keepGoing).flipSwitch()
        // Keep going held the 20 minutes already buffered as well as what came after (design §6).
        Wait.check(app.waitFor(AX.AlwaysOn.toast, timeout: 20), "“Saved 20 min” to “Saved 22 min”") {
            ["Saved 20 min", "Saved 21 min", "Saved 22 min"].contains($0.textValue)
        }
        app.waitFor(AX.AlwaysOn.toastOpen)
        app.waitFor(AX.AlwaysOn.toastDelete).click()
        app.waitForGone(AX.AlwaysOn.toast)
        Wait.switchState(app.element(AX.AlwaysOn.keepGoing), on: false)

        app.waitForGone(AX.Library.card(0), timeout: 15)
        Wait.label(app.element(AX.Mac.sidebarAlwaysOn), contains: "Listening", timeout: 15)
    }

    /// Turn Off Always-On in the chip's popover while Keep going holds audio: the chip and its popover go, and the
    /// main window (no longer quiet for the panel) shows the "Saved" toast with Open and Delete. Turned on again, the
    /// chip comes back without its popover opening by itself (`MacSelection.alwaysOnPanelOpen` was cleared).
    @MainActor func testTurnOffFromThePopoverShowsTheSavedToastInTheMainWindow() {
        let app = launch(alwaysOn: "on,buffer:20")
        openPanel(app)
        let keepGoing = app.waitFor(AX.AlwaysOn.keepGoing)
        keepGoing.flipSwitch()
        Wait.switchState(app.element(AX.AlwaysOn.keepGoing), on: true)
        Wait.label(app.element(AX.Mac.sidebarAlwaysOn), contains: "Keep going ·", timeout: 15)

        app.waitFor(AX.AlwaysOn.turnOff).click()
        app.waitForGone(AX.AlwaysOn.panel, timeout: 20)
        app.waitForGone(AX.Mac.sidebarAlwaysOn, timeout: 15)
        Wait.check(app.waitFor(AX.AlwaysOn.toast, timeout: 20), "“Saved 20 min” to “Saved 22 min”") {
            ["Saved 20 min", "Saved 21 min", "Saved 22 min"].contains($0.textValue)
        }
        XCTAssertFalse(app.element(AX.AlwaysOn.panel).exists, "The toast is the main window's, not the panel's")
        app.waitFor(AX.AlwaysOn.toastOpen)
        app.waitFor(AX.Library.card(0), timeout: 15)
        app.waitFor(AX.AlwaysOn.toastDelete).click()
        app.waitForGone(AX.AlwaysOn.toast)
        app.waitForGone(AX.Library.card(0), timeout: 15)

        // On again from Settings: the chip is back, and its popover stays closed.
        app.openSettings(tab: "recording")
        app.scrollTo(AX.AlwaysOn.settingsToggle).flipSwitch()
        Wait.switchState(app.element(AX.AlwaysOn.settingsToggle), on: true)
        XCTAssertFalse(app.element(AX.AlwaysOn.consentSheet).exists, "Consent was already given")
        Wait.label(app.waitFor(AX.Mac.sidebarAlwaysOn, timeout: 15), contains: "Listening", timeout: 15)
        XCTAssertFalse(app.element(AX.AlwaysOn.panel).exists, "The popover does not open by itself")
    }

    // MARK: Where it cannot run

    @MainActor func testNoBuiltInMicrophoneFootnote() {
        let app = launch(alwaysOn: "on", fact: "noBuiltInMic")
        app.waitFor(AX.Mac.main, timeout: 20)
        Wait.label(app.waitFor(AX.Mac.sidebarAlwaysOn), equals: "Not available", timeout: 15)

        app.openSettings(tab: "recording")
        Wait.label(app.scrollTo(AX.AlwaysOn.settingsUnavailable),
                   equals: "This Mac has no built-in microphone, so always-on can't run here.")
        // This copy may still turn it off.
        Wait.check(app.element(AX.AlwaysOn.settingsToggle), "switch enabled") { $0.toggleControl.isEnabled }
    }

    /// Another copy owns the buffer: this one says so, and may not change the shared setting.
    @MainActor func testOtherCopyFootnote() {
        let app = launch(alwaysOn: "on", fact: "otherCopy")
        app.waitFor(AX.Mac.main, timeout: 20)
        Wait.label(app.waitFor(AX.Mac.sidebarAlwaysOn), equals: "Not available", timeout: 15)

        app.element(AX.Mac.sidebarAlwaysOn).click()
        app.waitFor(AX.AlwaysOn.panel)
        Wait.label(app.waitFor(AX.AlwaysOn.panelUnavailable),
                   equals: "Always-on runs in the other copy of Transcribe that's open.")
        Wait.enabled(app.element(AX.AlwaysOn.turnOff), false)
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.AlwaysOn.panel)

        app.openSettings(tab: "recording")
        Wait.label(app.scrollTo(AX.AlwaysOn.settingsUnavailable),
                   equals: "Always-on runs in the other copy of Transcribe that's open.")
        Wait.check(app.element(AX.AlwaysOn.settingsToggle), "switch disabled") { !$0.toggleControl.isEnabled }
    }

    // MARK: Menu bar item

    /// The item's label says it listens, and its menu saves the last five minutes (with Transcribe in front the main
    /// window's toast shows it, and no HUD).
    @MainActor func testMenuBarItemListensAndSaves() {
        let app = launch(alwaysOn: "on,buffer:20", script: "newVoices")
        app.waitFor(AX.Mac.main, timeout: 20)
        Wait.label(app.waitFor(AX.Mac.sidebarAlwaysOn), contains: "Listening", timeout: 15)

        let item = menuBarItem(app)
        Wait.check(item, "label “Transcribe, listening”", timeout: 15) { $0.label == "Transcribe, listening" }
        item.click()
        let save = app.menuItems["Save Last 5 Minutes"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "No Save Last 5 Minutes in the menu bar item's menu")
        XCTAssertTrue(app.menuItems["Save Last 15 Minutes"].exists)
        XCTAssertTrue(app.menuItems["Keep Going"].exists)
        XCTAssertTrue(app.menuItems["Turn Off Always-On"].exists)
        // Only this menu has the status line and Save All (the File menu has a New Recording of its own, so that
        // title proves nothing here).
        XCTAssertTrue(app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Listening · last"))
            .firstMatch.exists, "No status line in the menu bar item's menu")
        XCTAssertTrue(app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Save All "))
            .firstMatch.exists, "No Save All in the menu bar item's menu")
        XCTAssertFalse(app.menuItems["Save Last Hour"].exists, "No Save Last Hour for a 20-minute buffer")
        save.click()

        // Transcribe is in front, so the main window's toast says what was saved.
        Wait.label(app.waitFor(AX.AlwaysOn.toast, timeout: 15), equals: "Saved the last 5 min")
        app.waitFor(AX.Library.card(0), timeout: 15)
        app.assertCount(1, of: AX.Library.card)
        // Still listening after the save.
        Wait.check(item, "label “Transcribe, listening”", timeout: 15) { $0.label == "Transcribe, listening" }
    }

    // MARK: Helpers

    /// The `empty` seed with always-on's hooks, on the real clock.
    @MainActor private func launch(alwaysOn: String, fact: String? = nil, script: String? = nil) -> XCUIApplication {
        var env = ["TRANSCRIBE_ALWAYS_ON": alwaysOn]
        if let fact { env["TRANSCRIBE_ALWAYS_ON_FACT"] = fact }
        return UITestApp.launch(seed: "empty", script: script, now: nil, extraEnvironment: env)
    }

    /// Waits for the chip to read listening, then opens its popover.
    @MainActor private func openPanel(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.Mac.main, timeout: 20, file: file, line: line)
        let chip = app.waitFor(AX.Mac.sidebarAlwaysOn, timeout: 15, file: file, line: line)
        Wait.label(chip, contains: "Listening", timeout: 15, file: file, line: line)
        chip.click()
        app.waitFor(AX.AlwaysOn.panel, file: file, line: line)
    }

    /// The menu bar item (a status item carrying `AX.Mac.menuBarItem`), found through Accessibility.
    @MainActor private func menuBarItem(_ app: XCUIApplication, file: StaticString = #filePath,
                                        line: UInt = #line) -> XCUIElement {
        let byStatusItem = app.statusItems.matching(identifier: AX.Mac.menuBarItem).firstMatch
        if byStatusItem.waitForExistence(timeout: 5) { return byStatusItem }
        return app.waitFor(AX.Mac.menuBarItem, file: file, line: line)
    }
}
