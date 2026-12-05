import XCTest

/// The Settings window (⌘, and the sidebar's Settings row; redesign §3.7, round 2): eight tabs (General, Recording,
/// Summaries, iCloud, Shortcuts, Claude, Updates, About), each a pane with its own sections, `settings.screen` on each. Links in the app land on the
/// right tab: "Speaker settings" in Voices opens Recording (replacing the old Settings → Voices round trip), the
/// sidebar status line opens iCloud (`MacSyncTests`), Shortcuts… opens Shortcuts (`MacShortcutsTests`).
final class MacSettingsTests: FlowTestCase {
    /// Every tab holds its sections, and nothing of another tab.
    @MainActor func testEveryTabHoldsItsSections() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)

        app.openSettings(tab: "general")
        app.waitFor(AX.Settings.appearanceRow)
        app.waitFor(AX.Settings.autoCopyRow)
        app.waitFor(AX.Settings.removeFillers)
        XCTAssertFalse(app.element(AX.Settings.identifySpeakers).exists, "Speakers are on the Recording tab")

        app.openSettings(tab: "recording")
        app.waitFor(AX.RecordingSource.picker)
        app.waitFor(AX.Settings.languageRow)
        app.waitFor(AX.Settings.identifySpeakers)
        app.waitFor(AX.Settings.recogniseVoices)
        app.scrollTo(AX.Settings.modelRow)
        app.scrollTo(AX.AlwaysOn.settingsToggle)
        XCTAssertFalse(app.element(AX.Settings.appearanceRow).exists, "Appearance is on the General tab")

        app.openSettings(tab: "summaries")
        app.waitFor(AX.Summaries.auto)
        app.waitFor(AX.Summaries.model)
        XCTAssertFalse(app.element(AX.AlwaysOn.settingsToggle).exists, "Always-on is on the Recording tab")

        app.openSettings(tab: "icloud")
        app.waitFor(AX.Sync.master)

        app.openSettings(tab: "shortcuts")
        app.waitFor(AX.Shortcuts.section)

        app.openSettings(tab: "claude")
        app.waitFor(AX.Claude.master)

        app.openSettings(tab: "updates")
        app.waitFor(AX.Updates.automatic)
        app.scrollTo(AX.Settings.versionRow)

        app.openSettings(tab: "about")
        app.waitFor(AX.Settings.privacyRow)
        app.waitFor(AX.Settings.acknowledgementsRow)
        app.scrollTo(AX.Settings.copyMatchLogRow)
        XCTAssertFalse(app.element(AX.Sync.master).exists, "One tab at a time")
    }

    /// Settings → Recording: Identify speakers off turns Recognise saved voices off and disables it; on again brings
    /// the saved setting back. Hide filler words is on General.
    @MainActor func testSpeakerTogglesOnTheRecordingTab() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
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

    /// Voices names a waiting voice in the main window (its sheet), and "Speaker settings" opens Settings at the
    /// Recording tab, whichever tab was last open.
    @MainActor func testSpeakerSettingsInVoicesOpensTheRecordingTab() {
        let app = UITestApp.launch(seed: "askKaran", route: "voices")
        app.waitFor(AX.Mac.voiceList, timeout: 20)
        // Settings was last on General.
        app.openSettings(tab: "general")
        app.closeSettingsWindow()

        app.openUnnamedVoices()
        app.waitFor(AX.Voices.waitingName(0)).click()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        app.element(AX.NameSpeaker.closeButton).click()
        app.waitForGone(AX.NameSpeaker.sheet)

        app.scrollTo(AX.Voices.speakerSettingsLink).click()
        app.waitFor(AX.Settings.screen)
        app.waitFor(AX.Settings.identifySpeakers)
        app.waitFor(AX.RecordingSource.picker)
        XCTAssertFalse(app.element(AX.Settings.appearanceRow).exists, "Opened at Recording, not General")
    }

    /// The sidebar's Settings row (round 2; the toolbar gear before) opens the same window as ⌘,.
    @MainActor func testSettingsRowAndCommandCommaOpenTheSameWindow() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Mac.settingsButton).click()
        app.waitFor(AX.Settings.screen)
        app.closeSettingsWindow()
        app.shortcut(",")
        app.waitFor(AX.Settings.screen)
        XCTAssertEqual(app.windows.containing(.any, identifier: AX.Settings.screen).count, 1, "One Settings window")
    }

    /// About: Acknowledgements… lists the models' and FluidAudio's licences in a sheet.
    @MainActor func testAcknowledgementsSheet() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.openSettings(tab: "about")
        app.waitFor(AX.Settings.acknowledgementsRow).click()
        app.waitFor(AX.Attributions.screen)
        for entry in ["parakeet", "community-1", "nemotron-3-diarization", "fluidaudio"] {
            app.scrollTo(AX.Attributions.entry(entry))
        }
        app.button(nil, title: "Done").click()
        app.waitForGone(AX.Attributions.screen)
    }
    // MARK: Summaries (M14: written and compiled, not run)

    /// Settings → Summaries: the switch (on), the Model row, the footnote; no provider picker without
    /// `-showModelProviders`. `settings:summaries` opens the tab.
    @MainActor func testSummariesTab() {
        let app = UITestApp.launch(seed: "library", route: "settings:summaries")
        let auto = app.waitFor(AX.Summaries.auto, timeout: 20)
        Wait.switchState(auto, on: true)
        Wait.label(app.waitFor(AX.Summaries.model), contains: "Apple Intelligence")
        Wait.label(app.waitFor(AX.Summaries.footnote), contains: "made on this Mac by Apple's on-device model")
        XCTAssertFalse(app.element(AX.Summaries.provider).exists, "The provider picker is hidden")
        auto.flipSwitch()
        Wait.switchState(auto, on: false)
        auto.flipSwitch()
        Wait.switchState(auto, on: true)
    }

    /// With `-showModelProviders` the Model row is a picker; a stub shows its fields and its fixed status, the hosted
    /// one an API key field too, and Apple's hides them again.
    @MainActor func testProviderPickerShowsTheStubFields() {
        let app = UITestApp.launch(seed: "library", route: "settings:summaries", extraArguments: ["-showModelProviders"])
        app.waitFor(AX.Summaries.provider, timeout: 20).click()
        app.chooseMenuItem("Local model server", id: AX.Summaries.providerOption("localServer"))
        app.waitFor(AX.Summaries.serverAddress)
        app.waitFor(AX.Summaries.modelName)
        XCTAssertFalse(app.element(AX.Summaries.apiKey).exists, "No key for a local server")
        Wait.label(app.waitFor(AX.Summaries.stubStatus), contains: "Connecting to other models isn't available")

        app.waitFor(AX.Summaries.provider).click()
        app.chooseMenuItem("Hosted model (API key)", id: AX.Summaries.providerOption("remoteAPI"))
        app.waitFor(AX.Summaries.apiKey)

        app.waitFor(AX.Summaries.provider).click()
        app.chooseMenuItem("Apple (on this Mac)", id: AX.Summaries.providerOption("apple"))
        app.waitForGone(AX.Summaries.stubStatus)
    }
}
