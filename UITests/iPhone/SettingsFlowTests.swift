import XCTest

/// Screen 9 and the screens it opens: Settings with the `library` seed.
final class SettingsFlowTests: FlowTestCase {
    @MainActor private func launchSettings() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", route: "settings")
        app.waitFor(AX.Settings.screen, timeout: 20)
        return app
    }

    /// What a recording captures is a Mac setting: the iPhone has no Recording section.
    @MainActor func testNoRecordingSourceOnTheIPhone() {
        let app = launchSettings()
        app.waitFor(AX.Settings.identifySpeakers)
        app.scrollTo(AX.Settings.modelRow)
        XCTAssertFalse(app.element(AX.RecordingSource.section).exists)
        XCTAssertFalse(app.element(AX.RecordingSource.picker).exists)
    }

    @MainActor func testIdentifySpeakersOffDisablesRecognise() {
        let app = launchSettings()
        let identify = app.waitFor(AX.Settings.identifySpeakers)
        let recognise = app.waitFor(AX.Settings.recogniseVoices)
        XCTAssertTrue(identify.isOn)
        XCTAssertTrue(recognise.isOn)
        XCTAssertTrue(recognise.isEnabled)

        identify.flipSwitch()
        Wait.until(identify, "value == %@", "0", timeout: 5, "Identify speakers should switch off")
        Wait.enabled(recognise, false)
        XCTAssertFalse(recognise.isOn, "Recognise reads off while Identify is off")

        identify.flipSwitch()
        Wait.enabled(recognise, true)
        XCTAssertTrue(recognise.isOn, "The saved Recognise setting comes back")
    }

    /// The root (redesign §2.6): Always-on as a page row, then Recording, Transcripts, General and About. Voices and
    /// "Run" are gone from Settings (Voices is in the Library's dock).
    @MainActor func testRootRows() {
        let app = launchSettings()
        // iCloud, then Always-on listening, each a page row with its state.
        let icloud = app.waitFor(AX.Settings.syncRow)
        Wait.label(icloud, contains: "iCloud")
        Wait.label(icloud, contains: "Off")
        let alwaysOn = app.waitFor(AX.Settings.alwaysOnRow)
        Wait.label(alwaysOn, contains: "Always-on listening")
        Wait.label(alwaysOn, contains: "Off")
        XCTAssertLessThan(icloud.frame.midY, alwaysOn.frame.midY, "iCloud comes first")
        XCTAssertLessThan(alwaysOn.frame.midY, app.element(AX.Settings.languageRow).frame.midY, "Above Recording")
        XCTAssertFalse(app.element(AX.Sync.master).exists, "The iCloud switch is on its page, not the root")
        XCTAssertFalse(app.element(AX.AlwaysOn.settingsToggle).exists, "The Always-on switch is on its page")
        Wait.label(app.waitFor(AX.Settings.languageRow), contains: "Automatic")
        app.waitFor(AX.Settings.identifySpeakers)
        app.waitFor(AX.Settings.recogniseVoices)
        let autoCopy = app.scrollTo(AX.Settings.autoCopyRow)
        Wait.label(autoCopy, contains: "Copy when a recording finishes")
        Wait.label(autoCopy, contains: "With speakers and times")
        Wait.label(app.scrollTo(AX.Settings.removeFillers), contains: "Hide filler words")
        app.scrollTo(AX.Settings.appearanceRow)
        Wait.label(app.scrollTo(AX.Settings.modelRow), contains: "Ready")
        app.scrollTo(AX.Settings.privacyRow)
        app.scrollTo(AX.Settings.acknowledgementsRow)
        app.scrollTo(AX.Settings.troubleshootingRow)
        app.scrollTo(AX.Settings.versionRow)
        app.scrollTo(AX.Settings.footer)
        let screen = app.element(AX.Settings.screen)
        for gone in ["Voices", "Run", "Remove filler words"] {
            XCTAssertFalse(screen.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", gone)).firstMatch.exists,
                           "No “\(gone)” row on the Settings root")
        }
        XCTAssertFalse(app.element(AX.Settings.copyMatchLogRow).exists, "The match log is under Troubleshooting")
    }

    /// The Always-on row opens its page, which has the switch.
    @MainActor func testAlwaysOnRowOpensItsPage() {
        let app = launchSettings()
        app.openSettingsPage("alwaysOn")
        XCTAssertTrue(app.navigationBars["Always-on"].waitForExistence(timeout: 5), "The Always-on page")
        app.waitFor(AX.AlwaysOn.settingsToggle)
        app.goBack()
        app.waitFor(AX.Settings.alwaysOnRow)
    }

    /// Copy voice matching log is on the Troubleshooting page. Only the toast is checked: reading the pasteboard
    /// would show the paste prompt. A failure shows "Couldn't copy the log" on the same toast, so its text is checked.
    @MainActor func testCopyMatchLog() {
        let app = launchSettings()
        app.openSettingsPage("troubleshooting")
        XCTAssertTrue(app.navigationBars["Troubleshooting"].waitForExistence(timeout: 5), "The Troubleshooting page")
        app.waitFor("sync.copyLog")
        app.waitFor(AX.Settings.copyMatchLogRow).press()
        let toast = app.waitFor(AX.Settings.copiedToast)
        XCTAssertTrue(toast.label.contains("Log copied"), "Expected the success toast, got \"\(toast.label)\"")
    }

    /// The route `settings:troubleshooting` opens the page directly, over the root.
    @MainActor func testTroubleshootingRoute() {
        let app = UITestApp.launch(seed: "library", route: "settings:troubleshooting")
        app.waitFor(AX.Settings.copyMatchLogRow, timeout: 20)
        app.goBack()
        app.waitFor(AX.Settings.troubleshootingRow)
    }

    /// "Hide filler words" (the old "Remove filler words", same setting) is off by default and switches.
    @MainActor func testHideFillerWords() {
        let app = launchSettings()
        let fillers = app.scrollTo(AX.Settings.removeFillers)
        Wait.switchState(fillers, on: false)
        fillers.flipSwitch()
        Wait.switchState(fillers, on: true)
    }

    /// "Copy when a recording finishes" defaults to speakers and times and offers Off and Text only.
    @MainActor func testAutoCopyChoices() {
        let app = launchSettings()
        app.scrollTo(AX.Settings.autoCopyRow).press()
        let textOnly = app.buttons["Text only"].firstMatch
        XCTAssertTrue(textOnly.waitForExistence(timeout: 5), "The menu lists Text only")
        XCTAssertTrue(app.buttons["Off"].firstMatch.exists, "The menu lists Off")
        textOnly.press()
        Wait.label(app.element(AX.Settings.autoCopyRow), contains: "Text only")
    }

    // MARK: Summaries

    /// The Summaries section sits after Transcripts: its switch is on by default and switches, the Models row names the
    /// first ready model (this iPhone's Apple model), Summary instructions reads Default, and while the list holds only
    /// Apple's model the footnote says nothing is sent anywhere.
    @MainActor func testSummariesSwitchAndFootnote() {
        let app = launchSettings()
        let auto = app.scrollTo(AX.Summaries.auto)
        Wait.label(auto, contains: "Summarise recordings automatically")
        Wait.switchState(auto, on: true)
        XCTAssertTrue(auto.toggleControl.isEnabled)
        Wait.label(app.scrollTo(AX.Summaries.model), contains: "Apple's model on this iPhone")
        Wait.label(app.scrollTo(AX.Summaries.instructionsRow), contains: "Default")
        Wait.label(app.scrollTo(AX.Summaries.footnote), contains: "nothing is sent anywhere to make them")
        XCTAssertGreaterThan(app.element(AX.Summaries.auto).frame.minY, app.element(AX.Settings.removeFillers).frame.minY,
                             "After Transcripts")
        auto.flipSwitch()
        Wait.switchState(auto, on: false)
        auto.flipSwitch()
        Wait.switchState(auto, on: true)
    }

    /// The switch is what drives automatic summaries (M14 review): turned off here, a recording without a summary says
    /// so (`off`, with Summarise), and a ready summary stays (turning it off deletes nothing). The `summaries` seed
    /// (Library order E, D, A, B, C) with `TRANSCRIBE_LLM=hold`, so the automatic job that starts at launch never ends
    /// on its own; turning the switch off drops it.
    @MainActor func testTurningSummariesOffKeepsTheSummaries() {
        let app = UITestApp.launch(seed: "summaries", route: "settings", extraEnvironment: ["TRANSCRIBE_LLM": "hold"])
        app.waitFor(AX.Settings.screen, timeout: 20)
        let auto = app.scrollTo(AX.Summaries.auto)
        Wait.switchState(auto, on: true)
        auto.flipSwitch()
        Wait.switchState(auto, on: false)
        app.goBack()
        app.waitFor(AX.Library.card(4), timeout: 20)
        app.openCard(3)   // B: no summary
        app.waitFor(AX.Transcript.screen)
        Wait.value(app.waitFor(AX.Transcript.Summary.section, timeout: 15), equals: "off")
        Wait.label(app.waitFor(AX.Transcript.Summary.status), equals: "Automatic summaries are off.")
        Wait.label(app.waitFor(AX.Transcript.Summary.action), equals: "Summarise")
        app.goBack()
        app.waitFor(AX.Library.screen)
        app.openCard(2)   // A: its ready summary is still there
        app.waitFor(AX.Transcript.screen)
        Wait.value(app.waitFor(AX.Transcript.Summary.section, timeout: 15), equals: "ready")
        Wait.label(app.waitFor(AX.Transcript.Summary.overview),
                   equals: "Liam and Karan checked whether the app remembers who is speaking.")
    }

    /// An iPhone that can't run Apple's model: the switch is disabled, no model is ready (the list has no row of this
    /// iPhone) and the footnote says summaries come by sync.
    @MainActor func testSwitchDisabledOnAnIneligiblePhone() {
        let app = UITestApp.launch(seed: "library", route: "settings", extraEnvironment: ["TRANSCRIBE_LLM": "ineligible"])
        app.waitFor(AX.Settings.screen, timeout: 20)
        let auto = app.scrollTo(AX.Summaries.auto)
        Wait.check(auto, "the switch is disabled") { !$0.toggleControl.isEnabled }
        Wait.label(app.scrollTo(AX.Summaries.model), contains: "No model ready")
        Wait.label(app.scrollTo(AX.Summaries.footnote), contains: "This iPhone can't run Apple's on-device model.")
    }

    /// The privacy text says how summaries, automatic titles and chat answers are made.
    @MainActor func testPrivacyMentionsSummaries() {
        let app = launchSettings()
        app.scrollTo(AX.Settings.privacyRow).press()
        Wait.label(app.scrollTo(AX.Settings.privacyDetail),
                   contains: "Summaries, automatic titles and chat answers are made on-device; chats are never saved.")
        XCTAssertTrue(app.element(AX.Settings.privacyDetail).label.contains("Audio, transcripts, summaries and voice profiles are stored only on this iPhone."))
    }

    @MainActor func testAppearanceDark() {
        let app = launchSettings()
        let row = app.scrollTo(AX.Settings.appearanceRow)
        row.press()
        let dark = app.buttons["Dark"].firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout: 5), "The Appearance menu lists Dark")
        dark.press()
        Wait.label(app.element(AX.Settings.appearanceRow), contains: "Dark")
        XCTAssertTrue(app.element(AX.Settings.screen).exists)
    }

    @MainActor func testAcknowledgements() {
        let app = launchSettings()
        app.scrollTo(AX.Settings.acknowledgementsRow).press()
        app.waitFor(AX.Attributions.screen)
        app.waitFor(AX.Attributions.entry("parakeet"))
        app.waitFor(AX.Attributions.entry("community-1"))
        app.scrollTo(AX.Attributions.entry("nemotron-3-diarization"))
        app.scrollTo(AX.Attributions.entry("fluidaudio"))
    }

    @MainActor func testModelRowOpensModelSettings() {
        let app = launchSettings()
        app.scrollTo(AX.Settings.modelRow).press()
        app.waitFor(AX.ModelSettings.screen)
        Wait.label(app.waitFor(AX.ModelSettings.speechRow), contains: "Included")
        app.waitFor(AX.ModelSettings.speakersRow)
        // The models ship in the app: nothing to download or remove.
        XCTAssertFalse(app.element(AX.ModelSettings.downloadButton).exists, "No download button")
        XCTAssertFalse(app.element(AX.ModelSettings.removeButton).exists, "No remove button")
    }

    /// First launch: the Speech models screen shows setup at once (no reveal delay), then the ready text. The screen
    /// is opened by its route in a second launch (setup starts again with the `firstRun` seed): scrolling the root down
    /// to its row, past the Summaries section (M14), took long enough for the demo-speed setup to finish first.
    @MainActor func testSpeechModelsShowSetupOnFirstLaunch() {
        let root = UITestApp.launch(seed: "firstRun", speed: "demo", route: "settings")
        root.waitFor(AX.Settings.screen, timeout: 20)
        Wait.label(root.waitFor(AX.Settings.modelRow), contains: "Getting ready…")
        root.terminate()

        let app = UITestApp.launch(seed: "firstRun", speed: "demo", route: "models")
        app.waitFor(AX.ModelSettings.screen, timeout: 20)
        Wait.label(app.waitFor(AX.Setup.id(AX.Setup.modelSettings, .headline)), contains: "Getting ready on this iPhone")
        Wait.label(app.waitFor(AX.Setup.id(AX.Setup.modelSettings, .step)), contains: "Setting up")
        app.waitFor(AX.Setup.id(AX.Setup.modelSettings, .progress))
        app.waitFor(AX.Setup.id(AX.Setup.modelSettings, .onceNote))
        Wait.label(app.element(AX.Setup.id(AX.Setup.modelSettings, .keepOpenNote)), contains: "If you leave Transcribe")
        Wait.label(app.waitFor(AX.ModelSettings.speechRow), contains: "Included · Getting ready")
        Wait.label(app.waitFor(AX.ModelSettings.speakersRow), contains: "Included · Getting ready")

        Wait.label(app.element(AX.ModelSettings.speechRow), contains: "Included · Ready", timeout: 30)
        Wait.label(app.waitFor(AX.ModelSettings.status), contains: "Ready.")
        XCTAssertFalse(app.element(AX.Setup.id(AX.Setup.modelSettings, .progress)).exists, "No setup bar once ready")
    }

    @MainActor func testLanguagePicker() {
        let app = launchSettings()
        app.scrollTo(AX.Settings.languageRow).press()
        app.waitFor(AX.Language.screen)
        app.waitFor(AX.Language.option("en")).press()
        if app.element(AX.Language.screen).exists { app.goBack() }
        app.waitFor(AX.Settings.screen)
        Wait.label(app.waitFor(AX.Settings.languageRow), contains: "English")
        XCTAssertFalse(app.element(AX.Settings.languageRow).label.contains("Automatic"))
    }
}
