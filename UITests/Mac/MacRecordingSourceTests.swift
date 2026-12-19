import XCTest

/// What a recording captures on the Mac (redesign §3.5, §0: "Microphone and Mac audio" is the default). The fake
/// engine offers Mac audio when the launch names a fake Mac audio stream (`TRANSCRIBE_MAC_AUDIO`, given here on every
/// launch); the source starts from `TRANSCRIBE_SOURCE` in this run's fresh settings, or, with `appDefaultSource`, from
/// the app's own default. Since the glass build of 2026-12-19 the record control is the red "Record" capsule in the
/// top bar (`mac.home.recordControl`): its chevron (`mac.home.source`, "Record From") says the source as its value and
/// opens the menu of three verbs ("Record Mic and Mac Audio", "Record Microphone Only", "Record Mac Audio Only"), which
/// the Record menu of the menu bar holds too (File → Record From is gone); a click on the capsule records with the
/// current source. A recording started in the app shows in the detail pane (`recording.screen`), not in the Recording
/// window. Settings → Recording → Record From is three cards in a group (`AX.RecordingSource.picker`, value the chosen
/// title). Before the first Mac audio recording from inside the app the
/// explainer asks once: Continue, Microphone Only or Cancel. Updated for the glass build without a compiler; not run. Scripts: `newVoices` (two microphone voices) and
/// `callVoices` (a local speaker, a speaker heard through Mac audio and one heard on both).
///
/// Never run while `/Applications/Transcribe.app` shares the test copy's bundle id (`XCUIApplication.launch()` quits
/// it), and never two Mac UI runs at once.
final class MacRecordingSourceTests: FlowTestCase {
    private let microphone = "Microphone", both = "Microphone and Mac audio", macAudioOnly = "Mac audio only"

    /// `source: nil` with `appDefaultSource: false` keeps the microphone (`UITestApp`); `explained: nil` leaves the
    /// explainer unseen, as on a fresh Mac.
    @MainActor private func launch(source: String? = nil, appDefaultSource: Bool = false, script: String = "newVoices",
                                   macAudio: String = "granted", explained: Bool? = true, mic: String? = nil,
                                   outputRoute: String? = "headphones", seed: String = "empty",
                                   extraEnvironment: [String: String] = [:]) -> XCUIApplication {
        let app = UITestApp.launch(seed: seed, script: script, mic: mic, source: source, macAudio: macAudio,
                                   macAudioExplained: explained, outputRoute: outputRoute,
                                   appDefaultSource: appDefaultSource, extraEnvironment: extraEnvironment)
        app.portBWaitForHome()
        return app
    }

    /// The record control reads this source (the source under "New Recording"; the key's label is "Start recording").
    @MainActor private func assertRecordControl(_ app: XCUIApplication, reads source: String,
                                                file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.MacHome.recordControl, file: file, line: line)
        app.portBAssertRecordSource(source, file: file, line: line)
    }

    /// ⌘N, then the recording in the detail pane with its source line.
    @MainActor @discardableResult
    private func record(_ app: XCUIApplication, expecting line: String) -> XCUIElement {
        app.shortcut("n")
        app.waitForRecordingPane()
        let source = app.waitFor(AX.Recording.source)
        Wait.label(source, equals: line)
        return source
    }

    @MainActor private func stop(_ app: XCUIApplication) {
        app.element(AX.Recording.stopButton).click()
        app.waitForGone(AX.Recording.screen, timeout: 15)
    }

    /// Two captioned meters and no single one.
    @MainActor private func assertTwoMeters(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        Wait.label(app.waitFor(AX.Recording.levelMeterMic, file: file, line: line), equals: "Microphone level", file: file, line: line)
        Wait.label(app.waitFor(AX.Recording.levelMeterMacAudio, file: file, line: line), equals: "Mac audio level",
                   file: file, line: line)
        XCTAssertFalse(app.element(AX.Recording.levelMeter).exists, "Two captioned meters replace the single one",
                       file: file, line: line)
    }

    /// One meter: the key's bars (`recording.levelMeter`), no captioned pair.
    @MainActor private func assertOneMeter(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.Recording.levelMeter, file: file, line: line)
        XCTAssertFalse(app.element(AX.Recording.levelMeterMic).exists, "One meter", file: file, line: line)
        XCTAssertFalse(app.element(AX.Recording.levelMeterMacAudio).exists, file: file, line: line)
    }

    /// Settings → Recording: Record From reads `source`, and the footnote says what new recordings capture
    /// with it (headphones advice only with both; never Mac audio with the microphone alone).
    @MainActor private func assertSettingsSource(_ app: XCUIApplication, reads source: String,
                                                 file: StaticString = #filePath, line: UInt = #line) {
        app.portBOpenSettings(.recording, file: file, line: line)
        let picker = app.scrollTo(AX.RecordingSource.picker, file: file, line: line)
        Wait.check(picker, "Record From “\(source)”", file: file, line: line) { ($0.value as? String) == source }
        let expected = [
            both: "New recordings include your Mac’s audio (calls and other apps). Use headphones so the other side isn’t recorded twice. Let people know you’re recording.",
            microphone: "New recordings use the microphone only. Let people know you’re recording.",
            macAudioOnly: "New recordings include your Mac’s audio (calls and other apps), without the microphone. Let people know you’re recording.",
        ][source] ?? ""
        Wait.label(app.scrollTo(AX.RecordingSource.footnote, file: file, line: line), equals: expected,
                   file: file, line: line)
    }

    // MARK: The default and the setting

    /// A fresh Mac records the microphone and Mac audio: the record control says so, ⌘N explains Mac audio first
    /// (three buttons), Continue records both with two meters, and Settings shows the default.
    @MainActor func testBothIsTheDefault() {
        let app = launch(appDefaultSource: true, explained: nil)
        assertRecordControl(app, reads: both)
        app.shortcut("n")
        app.waitFor(AX.MacAudioExplainer.sheet)
        // Three buttons: Cancel, Microphone Only and Continue (the default).
        _ = app.button(AX.MacAudioExplainer.cancel, title: "Cancel")
        _ = app.button(AX.MacAudioExplainer.microphoneOnly, title: "Microphone Only")
        app.button(AX.MacAudioExplainer.continueButton, title: "Continue").click()
        app.waitForGone(AX.MacAudioExplainer.sheet)
        app.waitForRecordingPane()
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording the microphone and Mac audio")
        assertTwoMeters(app)
        stop(app)
        app.waitFor(AX.Transcript.screen, timeout: 15)

        assertRecordControl(app, reads: both)
        assertSettingsSource(app, reads: both)
    }

    /// Microphone Only records the microphone now and makes it this Mac's source; Mac audio stays unexplained, so
    /// choosing it later asks again.
    @MainActor func testMicrophoneOnlyButton() {
        let app = launch(appDefaultSource: true, explained: nil)
        app.shortcut("n")
        app.waitFor(AX.MacAudioExplainer.sheet)
        app.button(AX.MacAudioExplainer.microphoneOnly, title: "Microphone Only").click()
        app.waitForGone(AX.MacAudioExplainer.sheet)
        app.waitForRecordingPane()
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording the microphone")
        assertOneMeter(app)
        stop(app)
        assertRecordControl(app, reads: microphone)

        // The microphone records at once from now on.
        record(app, expecting: "Recording the microphone")
        XCTAssertFalse(app.element(AX.MacAudioExplainer.sheet).exists)
        stop(app)

        // Choosing Mac audio again (Record → Record Mic and Mac Audio) explains first.
        app.chooseMenuBar(RecordingSourceTitles.recordMenu, [RecordingSourceTitles.recordBoth])
        app.waitFor(AX.MacAudioExplainer.sheet)
        app.button(AX.MacAudioExplainer.cancel, title: "Cancel").click()
        app.waitForGone(AX.MacAudioExplainer.sheet)
        XCTAssertFalse(app.element(AX.Recording.screen).exists, "Cancel records nothing")
    }

    /// Cancel (and Esc) records nothing and remembers nothing: the source is still both, and the next ⌘N asks again.
    @MainActor func testCancelRecordsNothing() {
        let app = launch(appDefaultSource: true, explained: nil)
        app.shortcut("n")
        app.waitFor(AX.MacAudioExplainer.sheet)
        app.button(AX.MacAudioExplainer.cancel, title: "Cancel").click()
        app.waitForGone(AX.MacAudioExplainer.sheet)
        XCTAssertFalse(app.element(AX.Recording.screen).waitForExistence(timeout: 2), "Cancel records nothing")
        app.portBWaitForEmptyTimeline()
        app.assertCount(0, of: AX.Home.row)
        assertRecordControl(app, reads: both)

        app.shortcut("n")
        app.waitFor(AX.MacAudioExplainer.sheet)
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.MacAudioExplainer.sheet)
        XCTAssertFalse(app.element(AX.Recording.screen).waitForExistence(timeout: 2), "Esc records nothing")
        app.assertCount(0, of: AX.Home.row)
    }

    /// A Mac set to the microphone: one meter, and Settings shows it.
    @MainActor func testMicrophoneSourceRecordsOneMeter() {
        let app = launch(source: "microphone")
        assertRecordControl(app, reads: microphone)
        record(app, expecting: "Recording the microphone")
        assertOneMeter(app)
        stop(app)
        assertSettingsSource(app, reads: microphone)
    }

    @MainActor func testBothShowsTwoMetersAndTheSourceLine() {
        let app = launch(source: "both")
        assertRecordControl(app, reads: both)
        record(app, expecting: "Recording the microphone and Mac audio")
        assertTwoMeters(app)
        XCTAssertFalse(app.element(AX.Recording.headphonesHint).exists, "Headphones: no hint")
        stop(app)
        app.waitFor(AX.Transcript.screen, timeout: 15)
    }

    @MainActor func testHeadphonesHintWhenTheMacPlaysThroughItsSpeakers() {
        let app = launch(source: "both", outputRoute: "builtInSpeaker")
        record(app, expecting: "Recording the microphone and Mac audio")
        Wait.label(app.waitFor(AX.Recording.headphonesHint, timeout: 15),
                   equals: "Use headphones so the other side isn’t recorded twice.")
        stop(app)
    }

    @MainActor func testFileMenuRecordsMacAudioOnlyAndRemembersIt() {
        let app = launch()
        // The Record menu's verb (File → Record From ▸ until the glass build).
        app.chooseMenuBar(RecordingSourceTitles.recordMenu, [RecordingSourceTitles.recordMacAudioOnly])
        app.waitForRecordingPane()
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording Mac audio only")
        assertOneMeter(app)
        stop(app)

        // The choice is this Mac's setting now: the record control and Settings show it, and ⌘N uses it.
        assertRecordControl(app, reads: macAudioOnly)
        record(app, expecting: "Recording Mac audio only")
        stop(app)
        assertSettingsSource(app, reads: macAudioOnly)
    }

    /// The Record capsule's menu lists one verb per source (the default first), Import Audio… and Always-On
    /// Listening…; choosing a verb remembers its source and records with it.
    @MainActor func testRecordKeyMenuStartsMacAudioOnly() {
        let app = launch()
        app.waitFor(AX.MacHome.recordControl)
        // A click on "Record" records with the current source; the chevron opens the menu.
        app.portBOpenRecordMenu()
        for title in [RecordingSourceTitles.recordBoth, RecordingSourceTitles.recordMicrophoneOnly,
                      RecordingSourceTitles.recordMacAudioOnly, "Import Audio…"] {
            XCTAssertTrue(app.openMenuItem(matching: NSPredicate(format: "title == %@", title)).exists,
                          "The menu lists “\(title)”")
        }
        // Never the menu bar's closed Record menu item of the same title (`openMenuItem`).
        app.chooseMenuItem(RecordingSourceTitles.recordMacAudioOnly, id: AX.Mac.toolbarRecordSource("macAudio"))
        app.waitForRecordingPane()
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording Mac audio only")
        stop(app)
        assertRecordControl(app, reads: macAudioOnly)
    }

    /// A click on the Record capsule records with the current source.
    @MainActor func testRecordControlClickRecords() {
        let app = launch(source: "both")
        app.waitFor(AX.MacHome.recordControl).click()
        app.waitForRecordingPane()
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording the microphone and Mac audio")
        stop(app)
    }

    @MainActor func testSourceControlsAreDisabledWhileRecording() {
        let app = launch(source: "both")
        record(app, expecting: "Recording the microphone and Mac audio")

        app.menuBars.menuBarItems[RecordingSourceTitles.recordMenu].click()
        for title in [RecordingSourceTitles.recordBoth, RecordingSourceTitles.recordMicrophoneOnly,
                      RecordingSourceTitles.recordMacAudioOnly] {
            let verb = app.menuBars.menuItems[title].firstMatch
            XCTAssertTrue(verb.waitForExistence(timeout: 5), "Record has “\(title)”")
            XCTAssertFalse(verb.isEnabled, "“\(title)” is disabled while recording")
        }
        app.typeKey(.escape, modifierFlags: [])
        // The Record capsule (and its source menu) gives way to "Stop · 0:12"; the sidebar shows the recording line.
        app.waitFor(AX.Mac.toolbarRecordingPill)
        app.waitForGone(AX.MacHome.recordControl)
        XCTAssertFalse(app.element(AX.MacHome.source).exists, "No source menu while recording")

        app.portBOpenSettings(.recording)
        let picker = app.scrollTo(AX.RecordingSource.picker)
        Wait.enabled(picker, false)
        Wait.check(picker, "Record From “\(both)”") { ($0.value as? String) == self.both }

        // Stop from the menu (the Settings window is in front), then the controls come back.
        app.shortcut(".")
        app.waitForGone(AX.Mac.toolbarRecordingPill, timeout: 15)
        Wait.enabled(picker, true)
    }

    // MARK: First use, permissions and notes

    @MainActor func testExplainerShowsOnceBeforeTheFirstMacAudioRecording() {
        let app = launch(source: "both", explained: false)
        app.shortcut("n")
        app.waitFor(AX.MacAudioExplainer.sheet)
        app.button(AX.MacAudioExplainer.cancel, title: "Cancel").click()
        app.waitForGone(AX.MacAudioExplainer.sheet)
        XCTAssertFalse(app.element(AX.Recording.screen).exists, "Cancel records nothing")

        app.shortcut("n")
        app.waitFor(AX.MacAudioExplainer.sheet)
        app.button(AX.MacAudioExplainer.continueButton, title: "Continue").click()
        app.waitForGone(AX.MacAudioExplainer.sheet)
        app.waitForRecordingPane()
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording the microphone and Mac audio")
        stop(app)

        // Seen once: the next recording of Mac audio starts at once.
        record(app, expecting: "Recording the microphone and Mac audio")
        XCTAssertFalse(app.element(AX.MacAudioExplainer.sheet).exists)
        stop(app)
    }

    @MainActor func testMicrophoneOnlyNeverShowsTheExplainer() {
        let app = launch(source: "microphone", explained: false)
        record(app, expecting: "Recording the microphone")
        XCTAssertFalse(app.element(AX.MacAudioExplainer.sheet).exists)
        stop(app)
    }

    /// "Mac audio needs a one-time OK" (after a shortcut or the menu bar item recorded the microphone only, before the
    /// explainer was answered; set here by the launch hook): its click explains without recording, Continue clears
    /// it, and the next ⌘N records both at once.
    @MainActor func testOneTimeOKNoticeExplainsWithoutRecording() {
        let app = launch(appDefaultSource: true, explained: nil,
                         extraEnvironment: ["TRANSCRIBE_MAC_AUDIO_FALLBACK_SEEN": "1"])
        let note = app.portBWaitForNotice("macAudioOK")
        Wait.check(note, "the one-time OK notice") { $0.label == "Mac audio needs a one-time OK" }
        note.click()
        app.waitFor(AX.MacAudioExplainer.sheet)
        app.button(AX.MacAudioExplainer.continueButton, title: "Continue").click()
        app.waitForGone(AX.MacAudioExplainer.sheet)
        XCTAssertFalse(app.element(AX.Recording.screen).waitForExistence(timeout: 2), "The notice records nothing")
        app.portBWaitForNoNotice("macAudioOK")

        record(app, expecting: "Recording the microphone and Mac audio")
        XCTAssertFalse(app.element(AX.MacAudioExplainer.sheet).exists, "Explained: no second question")
        stop(app)
    }

    @MainActor func testMicDeniedWhileRecordingBothOffersMacAudioOnly() {
        let app = launch(source: "both", mic: "denied")
        app.shortcut("n")
        app.waitFor(AX.Library.MicDenied.sheet)
        app.waitFor(AX.Library.MicDenied.importInstead)
        app.waitFor(AX.Library.MicDenied.macAudioOnly).click()
        app.waitForGone(AX.Library.MicDenied.sheet)
        app.waitForRecordingPane()
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording Mac audio only")
        stop(app)
    }

    @MainActor func testMicDeniedWithTheMicrophoneOnlyHasNoMacAudioChoice() {
        let app = launch(source: "microphone", mic: "denied")
        app.shortcut("n")
        app.waitFor(AX.Library.MicDenied.sheet)
        XCTAssertFalse(app.element(AX.Library.MicDenied.macAudioOnly).exists)
        app.element(AX.Library.MicDenied.close).click()
        app.waitForGone(AX.Library.MicDenied.sheet)
    }

    @MainActor func testSilentMacAudioShowsANoteWithPrivacySettings() {
        let app = launch(source: "macAudio", macAudio: "silent")
        record(app, expecting: "Recording Mac audio only")
        Wait.label(app.waitFor(AX.Recording.macAudioNote, timeout: 20),
                   equals: "No sound from Mac audio. If you turned off access, allow Transcribe in Privacy & Security.")
        // Not clicked: it would open System Settings.
        app.waitFor(AX.Recording.macAudioNoteOpenSettings)
        stop(app)
    }

    /// 2026-12-01: a muted output is named as the cause, with no Privacy Settings button.
    @MainActor func testMutedMacAudioShowsANoteWithoutPrivacySettings() {
        let app = launch(source: "macAudio", macAudio: "muted")
        record(app, expecting: "Recording Mac audio only")
        Wait.label(app.waitFor(AX.Recording.macAudioNote, timeout: 20),
                   equals: "Your Mac’s sound is muted, so Mac audio is recording silence. Unmute to record it.")
        XCTAssertFalse(app.element(AX.Recording.macAudioNoteOpenSettings).exists)
        stop(app)
    }

    @MainActor func testLostMacAudioCarriesOnWithTheMicrophone() {
        let app = launch(source: "both", macAudio: "lost")
        record(app, expecting: "Recording the microphone and Mac audio")
        Wait.label(app.waitFor(AX.Recording.macAudioNote, timeout: 20), equals: "Mac audio stopped. Recording the microphone only.")
        XCTAssertFalse(app.element(AX.Recording.macAudioNoteOpenSettings).exists)
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.textValue, timeout: 5)
        stop(app)
    }

    // MARK: The transcript

    /// A call recorded with both: the far speaker's name carries the Mac audio glyph, and the speaker heard on both
    /// streams is named without being learned.
    @MainActor func testCallTranscriptShowsTheGlyphAndTheNotLearnedLine() {
        let app = launch(source: "both", script: "callVoices")
        record(app, expecting: "Recording the microphone and Mac audio")
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.textValue, timeout: 5)
        stop(app)
        app.waitFor(AX.Transcript.screen, timeout: 15)
        app.waitFor(AX.Transcript.turnChip(0), timeout: 15)

        // A turn's name shows where the speaker changes. Which turns belong to which speaker is the script's
        // business: look through the first turns that show a name.
        let turns = (0..<10).filter { app.element(AX.Transcript.turnChip($0)).exists }
        let withGlyph = turns.filter { app.element(AX.Transcript.turnSource($0)).exists }
        XCTAssertFalse(withGlyph.isEmpty, "A speaker heard through Mac audio has the glyph")
        XCTAssertLessThan(withGlyph.count, turns.count, "The local speaker has none")
        for i in withGlyph { Wait.label(app.element(AX.Transcript.turnSource(i)), equals: "Heard through Mac audio") }

        var sawNotLearned = false
        var seen = Set<String>()
        for i in turns where !withGlyph.contains(i) {
            let chip = app.element(AX.Transcript.turnChip(i))
            guard seen.insert(chip.textValue).inserted else { continue }
            chip.click()
            // A voice that needs a name opens the naming popover; a named one plays.
            let more = app.element(AX.NamingPopover.moreButton)
            guard more.waitForExistence(timeout: 3) else { continue }
            more.click()
            app.waitFor(AX.NameSpeaker.sheet)
            if app.element(AX.NameSpeaker.notLearned).waitForExistence(timeout: 2) {
                Wait.label(app.element(AX.NameSpeaker.notLearned), contains: "heard on both your microphone and Mac audio")
                XCTAssertFalse(app.element(AX.NameSpeaker.rememberToggle).exists, "Nothing to remember from a mixed voice")
                sawNotLearned = true
            }
            app.element(AX.NameSpeaker.closeButton).click()
            app.waitForGone(AX.NameSpeaker.sheet)
            if sawNotLearned { break }
        }
        XCTAssertTrue(sawNotLearned, "The speaker heard on both streams says it is not learned")
    }
}

/// Menu titles the source tests choose (the UI-test target does not link TranscribeKit's `RecordingSourceCopy` and
/// `RecordMenuModel`). The Record menu of the menu bar and the Record capsule's menu hold one verb per source since
/// the glass build of 2026-12-19; "Record From" is the capsule menu's label and the setting's name.
enum RecordingSourceTitles {
    static let recordFrom = "Record From"
    static let recordMenu = "Record"
    static let recordBoth = "Record Mic and Mac Audio"
    static let recordMicrophoneOnly = "Record Microphone Only"
    static let recordMacAudioOnly = "Record Mac Audio Only"
}
