import XCTest

/// The Settings window (⌘, and the home header's gear), with the sidebar of the redesign of 2026-12-16
/// (`settings-redesign.md` "Mac"; ported in tranche 3.3a) as the glass build of 2026-12-19 groups it
/// (`settings-glass.md`): eleven panes (Overview, Recording, Calls, Always-on, Dictation, Summaries & Models, iCloud,
/// Sharing, AI app access, General, About), one at a time, `settings.screen` on each. There is no Updates pane (Check
/// for Updates and the automatic checks are in About), no Shortcuts pane (General holds the shortcuts) and no Models
/// pane (a segment of Summaries & Models). Links in the app land on the right pane: the footer's status line opens
/// iCloud (`MacSyncTests`), Shortcuts… opens General (`MacShortcutsTests`). Updated for the glass build without a
/// compiler; not run.
final class MacSettingsTests: FlowTestCase {
    /// Every pane holds its sections, and nothing of another pane.
    @MainActor func testEveryTabHoldsItsSections() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)

        app.openSettings(tab: "general")
        app.waitFor(AX.Settings.appearanceRow)
        app.waitFor(AX.Settings.autoCopyRow)
        app.waitFor(AX.Settings.removeFillers)
        XCTAssertFalse(app.element(AX.Settings.identifySpeakers).exists, "Speakers are on the Recording pane")

        app.openSettings(tab: "recording")
        app.waitFor(AX.RecordingSource.picker)
        app.waitFor(AX.Settings.languageRow)
        app.waitFor(AX.Settings.identifySpeakers)
        app.waitFor(AX.Settings.recogniseVoices)
        app.scrollTo(AX.Settings.modelRow)
        XCTAssertFalse(app.element(AX.AlwaysOn.settingsToggle).exists, "Always-on has a pane of its own")
        XCTAssertFalse(app.element(AX.Settings.appearanceRow).exists, "Appearance is on the General pane")

        app.openSettings(tab: "alwaysOn")
        app.waitFor(AX.AlwaysOn.settingsToggle)
        XCTAssertFalse(app.element(AX.Settings.identifySpeakers).exists, "Speakers are on the Recording pane")

        app.openSettings(tab: "models")
        app.waitFor(AX.Models.providers)
        app.waitFor(AX.Summaries.models)
        XCTAssertFalse(app.element(AX.Summaries.auto).exists, "The summary switches are on Summaries")

        app.openSettings(tab: "summaries")
        app.waitFor(AX.Summaries.auto)
        XCTAssertFalse(app.element(AX.Summaries.models).exists, "The model list is on Models")
        XCTAssertFalse(app.element(AX.AlwaysOn.settingsToggle).exists, "Always-on is on its own pane")

        app.openSettings(tab: "icloud")
        app.waitFor(AX.Sync.master)

        // The shortcuts are part of General since the glass build (`openSettings` maps the old name).
        app.openSettings(tab: "shortcuts")
        app.scrollTo(AX.Shortcuts.section)
        XCTAssertFalse(app.element(AX.Settings.pane("shortcuts")).exists, "No Shortcuts pane")

        app.openSettings(tab: "calls")
        app.waitFor(AX.CallPrompt.setting)

        app.openSettings(tab: "claude")
        app.waitFor(AX.Claude.master)

        // Updates live in About now (no Updates pane): the app's row with Check for Updates, the automatic switch.
        app.openSettings(tab: "about")
        app.waitFor(AX.MacSettings.aboutApp)
        app.waitFor(AX.Updates.checkNow)
        app.waitFor(AX.Updates.automatic)
        app.waitFor(AX.Settings.acknowledgementsRow)
        app.scrollTo(AX.Settings.copyMatchLogRow)
        XCTAssertFalse(app.element(AX.Settings.privacyRow).exists, "About's Privacy row is left out (board S-Mac-About)")
        XCTAssertFalse(app.element(AX.Settings.pane("updates")).exists, "No Updates pane")
        XCTAssertFalse(app.element(AX.Sync.master).exists, "One pane at a time")
    }

    /// Settings → Recording: Identify speakers off turns Recognise saved voices off and disables it; on again brings
    /// the saved setting back. Hide filler words is on General.
    @MainActor func testSpeakerTogglesOnTheRecordingTab() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.openSettings(tab: "recording")

        let identify = app.waitFor(AX.Settings.identifySpeakers)
        let recognise = app.waitFor(AX.Settings.recogniseVoices)
        Wait.switchState(identify, on: true)
        Wait.switchState(recognise, on: true)
        XCTAssertTrue(recognise.toggleControl.isEnabled)

        identify.flipSwitch()
        Wait.switchState(identify, on: false)
        Wait.check(recognise, "Recognise disabled") { !$0.toggleControl.isEnabled }
        XCTAssertFalse(recognise.isOn, "Recognise reads off while Identify is off")
        identify.flipSwitch()
        Wait.switchState(identify, on: true)
        Wait.switchState(recognise, on: true)

        app.openSettings(tab: "general")
        let fillers = app.waitFor(AX.Settings.removeFillers)
        Wait.switchState(fillers, on: false)
        fillers.flipSwitch()
        Wait.switchState(fillers, on: true)
    }

    /// The header's gear (the sidebar's Settings row before the redesign of 2026-12-16) opens the same window as ⌘,.
    @MainActor func testSettingsRowAndCommandCommaOpenTheSameWindow() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.waitFor(AX.MacHome.settings).click()
        app.waitFor(AX.Settings.screen)
        app.closeSettingsWindow()
        app.shortcut(",")
        app.waitFor(AX.Settings.screen)
        XCTAssertEqual(app.windows.containing(.any, identifier: AX.Settings.screen).count, 1, "One Settings window")
    }

    /// About: Acknowledgements… lists the models' and FluidAudio's licences in a sheet.
    @MainActor func testAcknowledgementsSheet() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.openSettings(tab: "about")
        app.waitFor(AX.Settings.acknowledgementsRow).click()
        app.waitFor(AX.Attributions.screen)
        for entry in ["parakeet", "community-1", "nemotron-3-diarization", "fluidaudio"] {
            app.scrollTo(AX.Attributions.entry(entry))
        }
        app.button(nil, title: "Done").click()
        app.waitForGone(AX.Attributions.screen)
    }
    // MARK: Summaries (M14: written and compiled, not run; the model list since M5, compiled, not run)

    /// Settings → Models (2026-12-18): the providers card (Apple Intelligence, model servers on this Mac), the model list
    /// with this Mac's Apple model as its one row (no drag clause in its note), "When a model isn’t ready" (Use the next
    /// one, no minutes field). `settings:models` opens the pane.
    @MainActor func testModelsPane() {
        let app = UITestApp.launch(seed: "library", route: "settings:models")
        app.waitFor(AX.Settings.sidebarWindow, timeout: 20)
        Wait.value(app.waitFor(AX.MacSettings.paneTitle), equals: "Summaries & Models")
        app.waitFor(AX.Models.providers, timeout: 20)
        app.waitFor(AX.Models.provider("apple"))
        app.waitFor(AX.Models.provider("servers"))
        app.waitFor(AX.Summaries.models)
        // The row's label is its title and subtitle (its value is the status).
        MacModelListTests.title(app.waitFor(AX.Summaries.modelRow(0)), contains: "1. Apple’s model")
        Wait.value(app.waitFor(AX.Summaries.order), equals: "apple on this Mac")
        app.scrollTo(AX.Summaries.waitChoice)
        Wait.label(app.waitFor(AX.Summaries.waitFootnote), equals: MacModelListTests.waitNow)
        XCTAssertFalse(app.element(AX.Summaries.waitMinutes).exists, "No minutes field until Custom")
        // One row: nothing to drag, so the list note leaves out "Drag to change the order" (the grip, hidden from
        // VoiceOver, can't be seen by XCUITest).
        Wait.label(app.scrollTo(AX.Summaries.listNote), contains: "on this Mac. New models are added at the bottom.")
        XCTAssertFalse(app.element(AX.Summaries.modelRow(1)).exists, "One row: this Mac's Apple model")
        XCTAssertFalse(app.element(AX.Summaries.auto).exists, "The summary switches are on Summaries")
    }

    /// Settings → Summaries: the switch (on), "Uses" naming this Mac's Apple model with Models… opening that pane, the
    /// Summary instructions row ("Default"), and Apple's footnote while the list holds only Apple’s model.
    /// `settings:summaries` opens the pane.
    @MainActor func testSummariesTab() {
        let app = UITestApp.launch(seed: "library", route: "settings:summaries")
        app.waitFor(AX.Settings.sidebarWindow, timeout: 20)
        Wait.value(app.waitFor(AX.MacSettings.paneTitle), equals: "Summaries & Models")
        let auto = app.waitFor(AX.Summaries.auto, timeout: 20)
        Wait.switchState(auto, on: true)
        XCTAssertFalse(app.element(AX.Summaries.models).exists, "The model list is on Models")
        Wait.label(app.waitFor(AX.Summaries.footnote), contains: "made on this Mac by Apple’s on-device model")
        Wait.label(app.scrollTo(AX.Summaries.instructionsRow), contains: "Default")
        auto.flipSwitch()
        Wait.switchState(auto, on: false)
        auto.flipSwitch()
        Wait.switchState(auto, on: true)
        // Models… switches to the pane's other half (the title stays).
        app.scrollTo(AX.Summaries.usesOpen).click()
        app.waitFor(AX.Summaries.models)
        app.waitForGone(AX.Summaries.auto)
        Wait.value(app.waitFor(AX.MacSettings.paneTitle), equals: "Summaries & Models")
    }

    /// Add Model → Add a Server Address…: an address off this Mac is refused with the error under the field, and the
    /// sheet stays; one on this Mac is added and closes it. (This replaces milestone 1's hidden provider picker, whose
    /// stub fields are gone.)
    @MainActor func testAddAServerAddressTakesOnlyThisMac() {
        let app = UITestApp.launch(seed: "library", route: "settings:models")
        app.waitFor(AX.Summaries.addModel, timeout: 20).click()
        app.chooseMenuItem("Add a Server Address…", id: AX.Summaries.addServer)
        app.waitFor(AX.Summaries.addServerSheet)
        let field = app.dialogTextField(AX.Summaries.serverAddressField)
        field.click()
        field.typeText("http://example.com:11434")
        app.button(AX.Summaries.addServerConfirm, title: "Add").click()
        Wait.label(app.waitFor(AX.Summaries.serverAddressError),
                   contains: "Enter an address on this Mac, such as http://localhost:11434.")
        XCTAssertTrue(app.element(AX.Summaries.addServerSheet).exists, "A refused address keeps the sheet")

        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("http://localhost:8080")
        app.button(AX.Summaries.addServerConfirm, title: "Add").click()
        app.waitForGone(AX.Summaries.addServerSheet)
    }
}
