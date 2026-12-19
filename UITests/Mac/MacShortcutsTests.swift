import XCTest

/// Settings → Shortcuts and the global shortcuts (Mac only). UI-test runs never register real shortcuts (XCUITest can
/// neither press fn nor grant Accessibility), so the recorder field and validation are tested here, and the shortcuts
/// themselves through the DEBUG Shortcut Simulation menu (`TRANSCRIBE_SHORTCUTS=sim`), which feeds the same events a
/// key press would. A simulated dictation delivers to a named test pasteboard and the hidden `AX.Dictation.lastDelivered`
/// element (`AX.Dictation.lastOutcome` holds its outcome): no test here reads or writes the general pasteboard.
/// Ported to the redesign of 2026-12-16 (tranche 3.3b): Settings is the sidebar window (the shortcuts on the Shortcuts
/// pane, the word list on the Dictation pane), the sidebar's chip and notes are the home's Now card, the recording
/// list the timeline, and the toolbar's record control the record key.
final class MacShortcutsTests: FlowTestCase {
    /// What the fake engine transcribes for any dictation (`FakeScript.dictationSentence`).
    private static let dictationSentence = "Let's move the stand-up to ten tomorrow."
    /// The Shortcuts pane's privacy note before "More" (`ShortcutsSettingsSection.privacyLead`), and what "More" adds
    /// (`dictationPrivacy`: the word list is no longer "above" it, so it says "the dictation word list").
    private static let privacyLead = "Shortcuts work while Transcribe is open, even behind other apps. Transcribe watches only for these key combinations; it never records, stores or sends anything else you type."
    private static let dictationPrivacy = "Dictation stays on this Mac: it is transcribed here, its audio is deleted straight away, and it is never added to your recordings or synced (only the dictation word list syncs, when Sync with iCloud is on). The text goes only to the app you are typing in, through the clipboard, which Transcribe puts back afterwards when macOS allows it."
    private static let offInTestRuns = "Shortcuts are off in test runs."
    /// The fake dictation with one word fixed: "move" misheard for the name "Maeve".
    private static let fixedSentence = "Let's Maeve the stand-up to ten tomorrow."
    private static let wordListFooter = "Transcribe uses this list to recognise these words when you dictate on this Mac. The list syncs with iCloud when Sync with iCloud is on. Dictated text itself is never saved."

    // MARK: Settings

    @MainActor func testShortcutsSettingsShowDefaults() {
        let app = UITestApp.launch(seed: "library")
        app.portBWaitForHome()

        // Settings was last on another pane (Dictation): the app menu's Shortcuts…, after Settings, still opens it at
        // General, which holds the keyboard shortcuts since the glass build of 2026-12-19 (`settings-glass.md`).
        app.portBOpenSettings(.dictation)
        app.portBCloseSettings()
        app.appMenu.click()
        let item = app.menuBars.menuItems["Shortcuts…"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No Shortcuts… in the app menu")
        item.click()
        app.portBAssertSettingsPane(.shortcuts)
        app.waitFor(AX.Settings.screen)
        app.scrollTo(AX.Settings.appearanceRow)
        app.waitFor(AX.Shortcuts.section)
        XCTAssertFalse(app.element(AX.DictationWords.footer).exists, "Opened at General, not Dictation")

        Wait.value(app.scrollTo(recorder(.toggleRecording)), equals: "Function Z")
        Wait.value(app.scrollTo(recorder(.dictateHold)), equals: "Function X")
        Wait.value(app.scrollTo(recorder(.dictateToggle)), equals: "Function Shift X")
        for action in Action.allCases {
            Wait.label(app.scrollTo(AX.Shortcuts.status(action.rawValue)), equals: Self.offInTestRuns)
        }
        // Defaults already: nothing to reset.
        Wait.enabled(app.scrollTo(AX.Shortcuts.reset), false)
        // The privacy note: its first two sentences, then all of it once "More" is clicked (the label, not the value,
        // which is collapsed | expanded).
        let privacy = app.scrollTo(AX.Shortcuts.privacy)
        Wait.check(privacy, "the privacy note's first two sentences") { $0.label == Self.privacyLead }
        Wait.value(privacy, equals: "collapsed")
        privacy.click()
        Wait.check(privacy, "the whole privacy note") { $0.label == Self.privacyLead + " " + Self.dictationPrivacy }
        Wait.value(privacy, equals: "expanded")
        // The fn-key help shows under "No fn key, or one macOS can’t see?".
        XCTAssertFalse(app.element(AX.Shortcuts.keyboardNote).exists, "The keyboard help is closed at first")
        app.scrollTo(AX.MacSettings.keyboardHelp).click()
        app.scrollTo(AX.Shortcuts.keyboardNote)

        // A dictation shortcut is set, so the permissions show, in Dictation since the glass build; nothing is allowed
        // in a test run.
        app.portBOpenSettings(.dictation)
        app.scrollTo(AX.MacSettings.dictationPermissions)
        app.scrollTo(AX.Shortcuts.accessibility)
        app.scrollTo(AX.Shortcuts.clipboard)
    }

    @MainActor func testRecordClearAndReset() {
        let app = openShortcutsSettings()

        let hold = app.scrollTo(recorder(.dictateHold))
        hold.click()
        Wait.value(hold, equals: "Type shortcut…")
        app.typeKey("d", modifierFlags: [.control, .option])
        Wait.value(hold, equals: "Control Option D")
        XCTAssertFalse(app.element(AX.Shortcuts.problem).exists, "A good shortcut shows no problem")

        // Esc while listening keeps the old value.
        hold.click()
        Wait.value(hold, equals: "Type shortcut…")
        app.typeKey(.escape, modifierFlags: [])
        Wait.value(hold, equals: "Control Option D")

        let toggle = app.scrollTo(recorder(.dictateToggle))
        app.element(AX.Shortcuts.clear(Action.dictateToggle.rawValue)).click()
        Wait.value(toggle, equals: "Off")
        XCTAssertFalse(app.element(AX.Shortcuts.clear(Action.dictateToggle.rawValue)).exists, "Off has no clear button")

        let reset = app.scrollTo(AX.Shortcuts.reset)
        Wait.enabled(reset, true)
        reset.click()
        Wait.value(app.scrollTo(recorder(.dictateToggle)), equals: "Function Shift X")
        Wait.value(app.scrollTo(recorder(.dictateHold)), equals: "Function X")
        Wait.enabled(app.scrollTo(AX.Shortcuts.reset), false)
    }

    @MainActor func testConflictsAreRejected() {
        let app = openShortcutsSettings()

        // ⌘N alone has too few modifiers (and is New Recording): refused, and it starts no recording.
        let meeting = app.scrollTo(recorder(.toggleRecording))
        meeting.click()
        app.typeKey("n", modifierFlags: .command)
        Wait.label(app.waitFor(AX.Shortcuts.problem), equals: "Use fn, or two of ⌃ ⌥ ⌘, with the key.")
        Wait.value(meeting, equals: "Function Z")
        XCTAssertFalse(app.element(AX.Recording.screen).exists, "⌘N went to the recorder field, not the menu")
        XCTAssertFalse(app.element(AX.Mac.recordingWindow).exists, "⌘N went to the recorder field, not the menu")

        // The same combo on both dictation shortcuts.
        let hold = app.scrollTo(recorder(.dictateHold))
        hold.click()
        app.typeKey("d", modifierFlags: [.control, .option])
        Wait.value(hold, equals: "Control Option D")
        let toggle = app.scrollTo(recorder(.dictateToggle))
        toggle.click()
        app.typeKey("d", modifierFlags: [.control, .option])
        Wait.label(app.waitFor(AX.Shortcuts.problem), equals: "Already used for “Dictate (hold to talk)”.")
        Wait.value(toggle, equals: "Function Shift X")

        // One of Transcribe's own menu shortcuts.
        toggle.click()
        app.typeKey("h", modifierFlags: [.option, .command])
        Wait.label(app.waitFor(AX.Shortcuts.problem), equals: "Transcribe uses this shortcut for Hide Others.")
        Wait.value(toggle, equals: "Function Shift X")
    }

    // MARK: Simulated shortcuts

    @MainActor func testSimulatedDictationCopiesText() {
        let app = UITestApp.launch(seed: "empty", extraEnvironment: Self.simulated)
        app.portBWaitForHome()
        app.portBWaitForEmptyTimeline()

        simulate(app, "Dictate: Press")
        Wait.label(app.waitFor(AX.Dictation.hudTitle), equals: "Listening…")
        simulate(app, "Dictate: Release")
        Wait.label(app.element(AX.Dictation.hudTitle), equals: "Copied — press ⌘V", timeout: 15)
        Wait.value(app.element(AX.Dictation.lastDelivered), equals: Self.dictationSentence)

        // Dictation never adds a recording.
        app.portBWaitForEmptyTimeline()
        app.assertCount(0, of: AX.Home.row)
    }

    @MainActor func testSimulatedMeetingShortcutStartsAndStops() {
        let app = UITestApp.launch(seed: "empty", script: "newVoices", extraEnvironment: Self.simulated)
        app.portBWaitForHome()
        app.portBWaitForEmptyTimeline()

        simulate(app, "Start or Stop Recording")
        app.waitFor(AX.Mac.recordingWindow)
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.textValue, timeout: 5)

        simulate(app, "Start or Stop Recording")
        app.waitForGone(AX.Mac.recordingWindow)
        app.waitFor(AX.Transcript.screen, timeout: 15)
        app.assertCount(1, of: AX.Home.row)
    }

    /// With Transcribe in front, the meeting shortcut is like ⌘N (redesign §0): on a Mac set to the default,
    /// microphone and Mac audio, it explains Mac audio first, then records both.
    @MainActor func testSimulatedMeetingShortcutInFrontExplainsMacAudioFirst() {
        let app = UITestApp.launch(seed: "empty", script: "newVoices", macAudio: "granted", appDefaultSource: true,
                                   extraEnvironment: Self.simulated)
        app.portBWaitForHome()
        app.portBWaitForEmptyTimeline()

        simulate(app, "Start or Stop Recording")
        app.waitFor(AX.MacAudioExplainer.sheet)
        XCTAssertFalse(app.element(AX.Mac.recordingWindow).exists, "Nothing records before the answer")
        app.button(AX.MacAudioExplainer.continueButton, title: "Continue").click()
        app.waitForGone(AX.MacAudioExplainer.sheet)
        app.waitFor(AX.Mac.recordingWindow)
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording the microphone and Mac audio")
        app.portBAssertNoNotice("macAudioOK", "Explained in front: no one-time OK notice")

        simulate(app, "Start or Stop Recording")
        app.waitForGone(AX.Mac.recordingWindow, timeout: 15)
        app.waitFor(AX.Transcript.screen, timeout: 15)
        app.assertCount(1, of: AX.Home.row)
        // The Now card hides that notice while recording, so look again now that it would show.
        app.portBAssertNoNotice("macAudioOK", "Explained in front: no one-time OK notice after the recording either")
    }

    /// While a dictation runs the record control (the record key and "New Recording" beside it) is disabled; it comes
    /// back once the dictation ends.
    @MainActor func testRecordControlIsDisabledWhileDictating() {
        let app = UITestApp.launch(seed: "empty", extraEnvironment: Self.simulated)
        app.portBWaitForHome()
        let control = app.waitFor(AX.MacHome.recordControl)
        let newRecording = app.waitFor(AX.MacHome.newRecording)
        Wait.enabled(control, true)
        Wait.enabled(newRecording, true)

        simulate(app, "Dictate Hands-free")
        Wait.label(app.waitFor(AX.Dictation.hudTitle), equals: "Listening…")
        Wait.enabled(control, false)
        Wait.enabled(newRecording, false)
        simulate(app, "Cancel Dictation (Esc)")
        // The 1 s "Cancelled" notice is gone before the menu click returns (G5): read the kept outcome.
        Wait.value(app.element(AX.Dictation.lastOutcome), equals: "Cancelled")
        Wait.enabled(control, true)
        Wait.enabled(newRecording, true)
    }

    /// Always-on is the microphone's standby, never its owner: the meeting shortcut still starts a recording while it
    /// listens, always-on pauses for it, and listens again once it stops.
    @MainActor func testSimulatedMeetingShortcutStartsWhileAlwaysOnListens() {
        let app = UITestApp.launch(seed: "empty", script: "newVoices", now: nil,
                                   extraEnvironment: Self.simulated.merging(Self.alwaysOnListening) { _, new in new })
        app.portBWaitForHome()
        app.portBWaitForEmptyTimeline()
        app.portBWaitForListening()

        simulate(app, "Start or Stop Recording")
        app.waitFor(AX.Mac.recordingWindow)
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.textValue, timeout: 5)
        app.portBWaitForAlwaysOnPaused("Paused while recording")

        simulate(app, "Start or Stop Recording")
        app.waitForGone(AX.Mac.recordingWindow)
        app.waitFor(AX.Transcript.screen, timeout: 15)
        app.assertCount(1, of: AX.Home.row)
        app.portBWaitForListening()
    }

    /// Simulated dictation still delivers its text while always-on listens, and adds no recording.
    @MainActor func testSimulatedDictationDeliversWhileAlwaysOnListens() {
        let app = UITestApp.launch(seed: "empty", now: nil,
                                   extraEnvironment: Self.simulated.merging(Self.alwaysOnListening) { _, new in new })
        app.portBWaitForHome()
        app.portBWaitForEmptyTimeline()
        app.portBWaitForListening()

        simulate(app, "Dictate: Press")
        Wait.label(app.waitFor(AX.Dictation.hudTitle), equals: "Listening…")
        // The dictation holds the microphone from the press, so always-on has handed it over.
        app.portBWaitForAlwaysOnPaused("Paused while dictating")
        simulate(app, "Dictate: Release")
        Wait.label(app.element(AX.Dictation.hudTitle), equals: "Copied — press ⌘V", timeout: 15)
        Wait.value(app.element(AX.Dictation.lastDelivered), equals: Self.dictationSentence)

        app.portBWaitForEmptyTimeline()
        app.assertCount(0, of: AX.Home.row)
        app.portBWaitForListening()
    }

    @MainActor func testDictationRefusedWhileRecording() {
        let app = UITestApp.launch(seed: "empty", script: "newVoices", extraEnvironment: Self.simulated)
        app.portBWaitForHome()
        app.portBWaitForEmptyTimeline()
        // ⌘N records in the main window's detail pane (glass build of 2026-12-19).
        app.shortcut("n")
        app.waitForRecordingPane()

        simulate(app, "Dictate: Press")
        Wait.label(app.waitFor(AX.Dictation.hudTitle), equals: "Dictation is off while recording")
        simulate(app, "Dictate: Release")
        Wait.check(app.element(AX.Dictation.lastDelivered), "nothing delivered") { ($0.value as? String ?? "").isEmpty }

        // The recording carries on and stops as usual.
        app.shortcut(".")
        app.waitForGone(AX.Recording.screen, timeout: 15)
        app.waitFor(AX.Transcript.screen, timeout: 15)
    }

    @MainActor func testEscCancelsDictation() {
        let app = UITestApp.launch(seed: "empty", extraEnvironment: Self.simulated)
        app.portBWaitForHome()

        simulate(app, "Dictate Hands-free")
        Wait.label(app.waitFor(AX.Dictation.hudTitle), equals: "Listening…")
        // Twice: the menu clicks can take past 10 s, after which one Esc only asks for another (DictationMachineTests
        // cover one Esc either side of that).
        simulate(app, "Cancel Dictation (Esc Twice)")
        // The outcome, not the HUD: "Cancelled" shows for 1 s, which the menu click above has used up.
        Wait.value(app.element(AX.Dictation.lastOutcome), equals: "Cancelled")
        Wait.check(app.element(AX.Dictation.lastDelivered), "nothing delivered") { ($0.value as? String ?? "").isEmpty }
    }

    // MARK: Fixing a dictation and the word list

    /// Record → Copy Last Dictation… opens the last dictation for fixing. The first fix asks before learning (Return
    /// never chooses Learn from Fixes); after Learn from Fixes the fixed text is copied, the HUD names what was learned,
    /// and the next dictation comes out with the fixed word (the fake engine applies the heard form).
    @MainActor func testFixingAWordInTheLastDictationTeachesTheNextOne() {
        let app = UITestApp.launch(seed: "empty", extraEnvironment: Self.simulated)
        app.portBWaitForHome()
        dictate(app)
        Wait.value(app.element(AX.Dictation.lastDelivered), equals: Self.dictationSentence)

        fixLastDictation(app)
        app.waitFor(AX.DictationWords.consent)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.element(AX.DictationWords.consent).exists, "Return answered the consent")
        Wait.value(app.element(AX.Dictation.lastDelivered), equals: Self.dictationSentence)
        app.element(AX.DictationWords.consentLearn).click()
        // First: the notice shows for 4 s from the click, which the two waits below can use up between them.
        Wait.label(app.waitFor(AX.Dictation.hudTitle), equals: "Learned Maeve (heard as move)")

        app.waitForGone(AX.DictationWords.panel)
        Wait.value(app.element(AX.Dictation.lastDelivered), equals: Self.fixedSentence)

        // The panel's copy already delivered the fixed text, so wait for the new dictation's own HUD before reading.
        dictate(app)
        Wait.value(app.element(AX.Dictation.lastDelivered), equals: Self.fixedSentence)

        app.portBOpenSettings(.dictation)
        Wait.label(app.scrollTo(AX.DictationWords.word(0)), equals: "Maeve, heard as move")
        Wait.switchState(app.scrollTo(AX.DictationWords.learnToggle), on: true)
    }

    /// Clicking the notice undoes the learning: the word leaves the list and the next dictation is as heard.
    @MainActor func testTheNoticesUndoForgetsTheLearnedWord() {
        let app = UITestApp.launch(seed: "empty", extraEnvironment: Self.simulated)
        app.portBWaitForHome()
        dictate(app)
        fixLastDictation(app)
        app.waitFor(AX.DictationWords.consentLearn).click()
        Wait.label(app.waitFor(AX.Dictation.hudTitle), equals: "Learned Maeve (heard as move)")
        app.element(AX.Dictation.hud).click()

        dictate(app)
        Wait.value(app.element(AX.Dictation.lastDelivered), equals: Self.dictationSentence)

        app.portBOpenSettings(.dictation)
        app.scrollTo(AX.DictationWords.footer)
        XCTAssertFalse(app.element(AX.DictationWords.word(0)).exists, "Undo left the word in the list")
    }

    @MainActor func testAddAndDeleteAWordInSettings() {
        let app = openDictationSettings()
        Wait.label(app.scrollTo(AX.DictationWords.footer), equals: Self.wordListFooter)
        Wait.switchState(app.scrollTo(AX.DictationWords.learnToggle), on: false)

        let field = app.scrollTo(AX.DictationWords.addField)
        field.click()
        field.typeText("Niamh")
        app.element(AX.DictationWords.addButton).click()
        Wait.label(app.scrollTo(AX.DictationWords.word(0)), equals: "Niamh")

        // A refusal is said in plain words and adds nothing.
        field.click()
        field.typeText("   \r")
        Wait.label(app.scrollTo(AX.DictationWords.problem), equals: "Type a word first.")
        app.assertCount(1, of: AX.DictationWords.word)

        app.scrollTo(AX.DictationWords.delete(0)).click()
        app.waitForGone(AX.DictationWords.word(0))
        app.waitForGone(AX.DictationWords.problem)
    }

    /// A test run never needs a permission (nothing is registered), so the Now card's "Shortcuts need permission"
    /// notice never shows.
    @MainActor func testShortcutsNoticeHiddenInTestRuns() {
        let app = UITestApp.launch(seed: "library")
        app.portBWaitForHome()
        // The column has drawn down to its footer, under the Now card, so the notice's absence means something.
        app.waitFor(AX.MacHome.footer)
        app.waitFor(AX.Home.row(0), timeout: 15)
        app.portBAssertNoNotice("shortcuts", "No shortcuts notice in a test run")
    }

    // MARK: Helpers

    /// `ShortcutAction`'s raw values (the UI-test target does not link TranscribeKit).
    private enum Action: String, CaseIterable { case toggleRecording, dictateHold, dictateToggle }

    private static let simulated = ["TRANSCRIBE_SHORTCUTS": "sim"]
    /// Always-on on, with its consent seen (UI tests only). These launches run the real clock (`now: nil`): with a
    /// frozen clock the fake always-on capture's segments soon read as future-dated (design §16).
    private static let alwaysOnListening = ["TRANSCRIBE_ALWAYS_ON": "on"]

    private func recorder(_ action: Action) -> String { AX.Shortcuts.recorder(action.rawValue) }

    /// Settings → General, which holds "Keyboard shortcuts" (the three recorders and Reset to Defaults) since the
    /// glass build of 2026-12-19: `PortBPane.shortcuts` opens it.
    @MainActor private func openShortcutsSettings() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library")
        app.portBWaitForHome()
        app.portBOpenSettings(.shortcuts)
        app.waitFor(AX.Shortcuts.section)
        return app
    }

    /// Settings' Dictation pane: the word list moved there from Shortcuts.
    @MainActor private func openDictationSettings() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library")
        app.portBWaitForHome()
        app.portBOpenSettings(.dictation)
        app.scrollTo(AX.DictationWords.footer)
        return app
    }

    /// A simulated hold-to-talk dictation, waited for until its outcome shows (it has delivered by then).
    @MainActor private func dictate(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        simulate(app, "Dictate: Press", file: file, line: line)
        Wait.label(app.waitFor(AX.Dictation.hudTitle, file: file, line: line), equals: "Listening…")
        simulate(app, "Dictate: Release", file: file, line: line)
        Wait.label(app.element(AX.Dictation.hudTitle), equals: "Copied — press ⌘V", timeout: 15)
    }

    /// Record → Copy Last Dictation… (Edit → until the glass build of 2026-12-19, `mac-menus.md`), "move" fixed to
    /// "Maeve", then Copy.
    @MainActor private func fixLastDictation(_ app: XCUIApplication) {
        app.menuBars.menuBarItems["Record"].click()
        let item = app.menuBars.menuItems["Copy Last Dictation…"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No Copy Last Dictation… in the Record menu")
        item.click()
        let field = app.waitFor(AX.DictationWords.panelText)
        Wait.value(field, equals: Self.dictationSentence)
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(Self.fixedSentence)
        app.element(AX.DictationWords.panelCopy).click()
    }

    /// Chooses an item of the DEBUG Shortcut Simulation menu.
    @MainActor private func simulate(_ app: XCUIApplication, _ title: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        app.menuBars.menuBarItems["Shortcut Simulation"].click()
        let item = app.menuBars.menuItems[title]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No Shortcut Simulation item “\(title)”", file: file, line: line)
        item.click()
    }
}
