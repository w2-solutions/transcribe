import XCTest

/// Settings with the `library` seed: the Settings tab's root (the where card, then a row per area) and the pages it
/// opens (`settings-redesign.md`). `SettingsRedesignTests` covers the root and the pages on the canvas seed with sync
/// and sharing on; these keep the older flows on the `library` seed with sync off.
final class SettingsFlowTests: FlowTestCase {
    @MainActor private func launchSettings(seed: String = "library",
                                           extraEnvironment: [String: String] = [:]) -> XCUIApplication {
        let app = UITestApp.launch(seed: seed, extraEnvironment: extraEnvironment)
        app.portBWaitForHome(timeout: 20)
        app.portBOpenSettings()
        return app
    }

    /// The Recording page, where the speaker settings are.
    @MainActor private func launchRecordingPage() -> XCUIApplication {
        let app = launchSettings()
        app.portBOpenSettingsRow("recording")
        XCTAssertTrue(app.navigationBars["Recording"].waitForExistence(timeout: 5), "The Recording page")
        return app
    }

    /// What a recording captures is a Mac setting: the iPhone's Recording page has no source.
    @MainActor func testNoRecordingSourceOnTheIPhone() {
        let app = launchRecordingPage()
        app.waitFor(AX.Settings.identifySpeakers)
        app.scrollTo(AX.Settings.modelRow)
        XCTAssertFalse(app.element(AX.RecordingSource.section).exists)
        XCTAssertFalse(app.element(AX.RecordingSource.picker).exists)
    }

    @MainActor func testIdentifySpeakersOffDisablesRecognise() {
        let app = launchRecordingPage()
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

    /// The root: the where card (This iPhone, iCloud "Off"), then Always-on listening "Off", Recording, Summaries,
    /// General and About, in that order, each a row with its state. The switches and the logs are on the pages: none of
    /// them is on the root, nor a Voices or Run row (People is a tab).
    @MainActor func testRootRows() {
        let app = launchSettings()
        app.waitFor(AX.Settings.whereCard)
        let device = app.waitFor(AX.Settings.whereStep("device"))
        Wait.label(device, equals: "This iPhone")
        let icloud = app.waitFor(AX.Settings.whereStep("icloud"))
        Wait.label(icloud, equals: "iCloud")
        Wait.value(icloud, equals: "Off")
        XCTAssertLessThan(device.frame.midY, icloud.frame.midY, "This iPhone comes first")
        // Glass build (2026-12-19): the rows are grouped by job, Recording first; Models is inside Summaries & Models.
        let recording = app.waitFor(AX.Settings.row("recording"))
        Wait.label(recording, contains: "Recording")
        XCTAssertLessThan(icloud.frame.midY, recording.frame.midY, "The card comes before the rows")
        let alwaysOn = app.scrollTo(AX.Settings.row("alwaysOn"))
        Wait.label(alwaysOn, contains: "Always-on")
        Wait.value(alwaysOn, equals: "Off")
        XCTAssertLessThan(recording.frame.midY, alwaysOn.frame.midY, "Always-on comes after Recording")
        XCTAssertFalse(app.element(AX.Settings.row("models")).exists, "Models is inside Summaries & Models")
        var above = alwaysOn
        for (name, title) in [("summaries", "Summaries & Models"), ("general", "General"), ("about", "About")] {
            let row = app.scrollTo(AX.Settings.row(name))
            Wait.label(row, contains: title)
            XCTAssertLessThan(above.frame.midY, row.frame.midY, "\(title) comes after \(above.identifier)")
            above = row
        }
        Wait.value(app.element(AX.Settings.row("recording")), equals: "Language and speakers")
        Wait.value(app.element(AX.Settings.row("general")), equals: "Appearance and copying")
        let root = app.element(AX.Settings.root)
        for gone in [AX.Sync.master, AX.AlwaysOn.settingsToggle, AX.Settings.identifySpeakers, AX.Settings.removeFillers,
                     AX.Settings.copyMatchLogRow, AX.Summaries.auto] {
            XCTAssertFalse(app.element(gone).exists, "\(gone) is on its page, not the root")
        }
        for gone in ["Voices", "Run", "Remove filler words"] {
            XCTAssertFalse(root.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", gone)).firstMatch.exists,
                           "No “\(gone)” row on the Settings root")
        }

        // The pages hold what the old root listed.
        app.portBOpenSettingsRow("recording")
        Wait.value(app.waitFor(AX.Settings.languageRow), equals: "Automatic")
        app.waitFor(AX.Settings.identifySpeakers)
        app.waitFor(AX.Settings.recogniseVoices)
        Wait.label(app.scrollTo(AX.Settings.modelRow), contains: "Ready")
        app.portBBackToSettingsRoot()
        app.portBOpenSettingsRow("general")
        let autoCopy = app.waitFor(AX.Settings.autoCopyRow)
        Wait.label(autoCopy, contains: "Copy when a recording finishes")
        Wait.value(autoCopy, equals: "With speakers and times")
        Wait.label(app.waitFor(AX.Settings.removeFillers), contains: "Hide filler words")
        app.waitFor(AX.Settings.appearanceRow)
        app.portBBackToSettingsRoot()
        app.portBOpenSettingsRow("about")
        app.waitFor(AX.Settings.versionRow)
        app.waitFor(AX.Settings.acknowledgementsRow)
        app.scrollTo(AX.Settings.privacyDetail)
        app.scrollTo(AX.Settings.copyMatchLogRow)
        app.scrollTo(AX.Settings.footer)
    }

    /// The Always-on row opens its page, which has the switch.
    @MainActor func testAlwaysOnRowOpensItsPage() {
        let app = launchSettings()
        app.portBOpenSettingsRow("alwaysOn")
        XCTAssertTrue(app.navigationBars["Always-on"].waitForExistence(timeout: 5), "The Always-on page")
        app.waitFor(AX.AlwaysOn.settingsToggle)
        app.portBBackToSettingsRoot()
        app.waitFor(AX.Settings.row("alwaysOn"))
    }

    /// Copy voice matching log is under Troubleshooting on the About page. Only the toast is checked: reading the
    /// pasteboard would show the paste prompt. A failure shows "Couldn't copy the log" on the same toast, so its text is
    /// checked.
    @MainActor func testCopyMatchLog() {
        let app = launchSettings()
        app.portBOpenSettingsRow("about")
        app.scrollTo("sync.copyLog")
        app.scrollTo(AX.Settings.copyMatchLogRow).press()
        let toast = app.waitFor(AX.Settings.copiedToast)
        XCTAssertTrue(toast.label.contains("Log copied"), "Expected the success toast, got \"\(toast.label)\"")
    }

    /// The route `settings:troubleshooting` opens the Troubleshooting page directly, over the Settings root.
    @MainActor func testTroubleshootingRoute() {
        let app = UITestApp.launch(seed: "library", route: "settings:troubleshooting")
        app.waitFor(AX.Settings.copyMatchLogRow, timeout: 20)
        XCTAssertTrue(app.navigationBars["Troubleshooting"].exists, "The Troubleshooting page")
        app.goBack()
        app.waitFor(AX.Settings.root)
        app.waitFor(AX.Settings.row("about"))
    }

    /// "Hide filler words" (the old "Remove filler words", same setting) is off by default and switches.
    @MainActor func testHideFillerWords() {
        let app = launchSettings()
        app.portBOpenSettingsRow("general")
        let fillers = app.scrollTo(AX.Settings.removeFillers)
        Wait.switchState(fillers, on: false)
        fillers.flipSwitch()
        Wait.switchState(fillers, on: true)
    }

    /// "Copy when a recording finishes" defaults to speakers and times and offers Off and Text only.
    @MainActor func testAutoCopyChoices() {
        let app = launchSettings()
        app.portBOpenSettingsRow("general")
        app.scrollTo(AX.Settings.autoCopyRow).press()
        let textOnly = app.buttons["Text only"].firstMatch
        XCTAssertTrue(textOnly.waitForExistence(timeout: 5), "The menu lists Text only")
        XCTAssertTrue(app.buttons["Off"].firstMatch.exists, "The menu lists Off")
        textOnly.press()
        Wait.value(app.element(AX.Settings.autoCopyRow), equals: "Text only")
    }

    // MARK: Summaries

    /// The root's Models row names the first ready model (this iPhone's Apple model) and the Summaries row reads On.
    /// Summaries has the switch, on by default, which switches (and the row then reads Off), "Uses" naming that model
    /// and opening Models (with the providers card and that model as the list's one row), Summary instructions reading
    /// Default, and, while the list holds only Apple’s model, the footnote saying nothing is sent anywhere.
    @MainActor func testSummariesSwitchAndFootnote() {
        let app = launchSettings()
        let row = app.scrollTo(AX.Settings.row("summaries"))
        Wait.label(row, contains: "Summaries")
        Wait.value(row, equals: "On")
        app.portBOpenSettingsRow("summaries")
        // Glass build: the first ready model is named on the Models row of this page, no longer on the root.
        let models = app.scrollTo(AX.Summaries.uses)
        Wait.until(models, "value CONTAINS %@ AND value CONTAINS %@", "model", "on this iPhone")
        let auto = app.waitFor(AX.Summaries.auto)
        Wait.label(auto, contains: "Summarise recordings automatically")
        Wait.switchState(auto, on: true)
        XCTAssertTrue(auto.toggleControl.isEnabled)
        XCTAssertFalse(app.element(AX.Summaries.modelRow(0)).exists, "The list is on Models")
        Wait.label(app.scrollTo(AX.Summaries.instructionsRow), contains: "Default")
        Wait.label(app.scrollTo(AX.Summaries.footnote), contains: "nothing is sent anywhere to make them")
        let again = app.scrollTo(AX.Summaries.auto, up: false)
        again.flipSwitch()
        Wait.switchState(again, on: false)
        app.portBBackToSettingsRoot()
        Wait.value(app.scrollTo(AX.Settings.row("summaries")), equals: "Off")
        app.portBOpenSettingsRow("summaries")
        let on = app.waitFor(AX.Summaries.auto)
        on.flipSwitch()
        Wait.switchState(on, on: true)
        // "Uses" opens Models: the providers, then the list with this iPhone's Apple model as its one row.
        app.scrollTo(AX.Summaries.uses).press()
        app.waitFor(AX.Models.providers)
        Wait.label(app.scrollTo(AX.Summaries.modelRow(0)), contains: "1. Apple’s model")
        Wait.label(app.element(AX.Summaries.modelRow(0)), contains: "on this iPhone")
    }

    /// The switch is what drives automatic summaries (M14 review): turned off here, a recording without a summary says
    /// so (`off`, with Summarise), and a ready summary stays (turning it off deletes nothing). The `summaries` seed
    /// (home order E, D, A, B, C) with `TRANSCRIBE_LLM=hold`, so the automatic job that starts at launch never ends on
    /// its own; turning the switch off drops it.
    @MainActor func testTurningSummariesOffKeepsTheSummaries() {
        let app = launchSettings(seed: "summaries", extraEnvironment: ["TRANSCRIBE_LLM": "hold"])
        app.portBOpenSettingsRow("summaries")
        let auto = app.waitFor(AX.Summaries.auto)
        Wait.switchState(auto, on: true)
        auto.flipSwitch()
        Wait.switchState(auto, on: false)
        app.portBOpenRecordings()
        app.portBShowRow(AX.Home.row(4))
        app.portBOpenRow(3)   // B: no summary
        Wait.value(app.waitFor(AX.Transcript.Summary.section, timeout: 15), equals: "off")
        Wait.label(app.waitFor(AX.Transcript.Summary.status), equals: "Automatic summaries are off.")
        Wait.label(app.waitFor(AX.Transcript.Summary.action), equals: "Summarise")
        app.goBack()
        app.waitFor(AX.Home.screen)
        app.portBOpenRow(2)   // A: its ready summary is still there
        Wait.value(app.waitFor(AX.Transcript.Summary.section, timeout: 15), equals: "ready")
        Wait.label(app.waitFor(AX.Transcript.Summary.overview),
                   equals: "Liam and Karan checked whether the app remembers who is speaking.")
    }

    /// An iPhone that can't run Apple’s model: the root's Models row says no model is ready; on Summaries the switch
    /// is disabled and the footnote says summaries come by sync; on Models the list has no row of this iPhone.
    @MainActor func testSwitchDisabledOnAnIneligiblePhone() {
        let app = launchSettings(extraEnvironment: ["TRANSCRIBE_LLM": "ineligible"])
        app.portBOpenSettingsRow("summaries")
        Wait.value(app.scrollTo(AX.Summaries.uses), equals: "No model ready")
        let auto = app.waitFor(AX.Summaries.auto)
        Wait.check(auto, "the switch is disabled") { !$0.toggleControl.isEnabled }
        Wait.label(app.scrollTo(AX.Summaries.footnote), contains: "This iPhone can’t run Apple’s on-device model.")
        app.scrollTo(AX.Summaries.uses).press()
        app.scrollTo(AX.Summaries.emptyList)
        XCTAssertFalse(app.element(AX.Summaries.modelRow(0)).exists, "No row of this iPhone")
    }

    /// The privacy text (About, cut after its first sentence; a tap shows the rest) says how summaries, automatic
    /// titles and chat answers are made.
    @MainActor func testPrivacyMentionsSummaries() {
        let app = launchSettings()
        app.portBOpenSettingsRow("about")
        let privacy = app.scrollTo(AX.Settings.privacyDetail)
        Wait.label(privacy, equals: "Audio, transcripts, summaries and voice profiles are stored only on this iPhone.")
        Wait.value(privacy, equals: "collapsed")
        privacy.press()
        Wait.value(privacy, equals: "expanded")
        Wait.label(privacy,
                   contains: "Summaries, automatic titles and chat answers are made on-device; chats are never saved.")
        XCTAssertTrue(app.element(AX.Settings.privacyDetail).label.contains("Audio, transcripts, summaries and voice profiles are stored only on this iPhone."))
    }

    @MainActor func testAppearanceDark() {
        let app = launchSettings()
        app.portBOpenSettingsRow("general")
        let row = app.scrollTo(AX.Settings.appearanceRow)
        row.press()
        let dark = app.buttons["Dark"].firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout: 5), "The Appearance menu lists Dark")
        dark.press()
        Wait.value(app.element(AX.Settings.appearanceRow), equals: "Dark")
        XCTAssertTrue(app.element(AX.Settings.screen).exists)
    }

    @MainActor func testAcknowledgements() {
        let app = launchSettings()
        app.portBOpenSettingsRow("about")
        app.scrollTo(AX.Settings.acknowledgementsRow).press()
        app.waitFor(AX.Attributions.screen)
        app.waitFor(AX.Attributions.entry("parakeet"))
        app.waitFor(AX.Attributions.entry("community-1"))
        app.scrollTo(AX.Attributions.entry("nemotron-3-diarization"))
        app.scrollTo(AX.Attributions.entry("fluidaudio"))
    }

    @MainActor func testModelRowOpensModelSettings() {
        let app = launchRecordingPage()
        app.scrollTo(AX.Settings.modelRow).press()
        app.waitFor(AX.ModelSettings.screen)
        Wait.label(app.waitFor(AX.ModelSettings.speechRow), contains: "Included")
        app.waitFor(AX.ModelSettings.speakersRow)
        // The models ship in the app: nothing to download or remove.
        XCTAssertFalse(app.element(AX.ModelSettings.downloadButton).exists, "No download button")
        XCTAssertFalse(app.element(AX.ModelSettings.removeButton).exists, "No remove button")
    }

    /// First launch: the Recording page's speech models say they are getting ready, and the Speech models screen shows
    /// setup at once (no reveal delay), then the ready text. The screen is opened by its route in a second launch
    /// (setup starts again with the `firstRun` seed), so the demo-speed setup cannot finish while the test walks there.
    @MainActor func testSpeechModelsShowSetupOnFirstLaunch() {
        let root = UITestApp.launch(seed: "firstRun", speed: "demo")
        root.portBWaitForHome(timeout: 20)
        root.portBOpenSettings()
        root.portBOpenSettingsRow("recording")
        Wait.label(root.scrollTo(AX.Settings.modelRow), contains: "Getting ready")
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
        let app = launchRecordingPage()
        app.waitFor(AX.Settings.languageRow).press()
        app.waitFor(AX.Language.screen)
        app.waitFor(AX.Language.option("en")).press()
        if app.element(AX.Language.screen).exists { app.goBack() }
        app.waitFor(AX.Settings.screen)
        Wait.value(app.waitFor(AX.Settings.languageRow), equals: "English")
        XCTAssertNotEqual(app.element(AX.Settings.languageRow).value as? String, "Automatic")
    }
}
