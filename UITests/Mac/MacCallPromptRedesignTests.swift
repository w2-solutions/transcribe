import XCTest

/// The call prompt and the record control on the redesign's home (the canvas seed; boards R-Mac-CallPrompt,
/// R-Mac-CallEnded and A2-Mac). The prompt's behaviour is `MacCallPromptTests`; these check what the boards changed:
/// the prompt's width and words, and the record capsule, in the top bar since the glass build of 2026-12-19
/// (`mac-shell-glass.md`: "Record", its chevron whose value is the source, its menu of verbs with Import Audio…, and
/// "Stop · 0:12" in its place while recording, which shows in the detail pane). Updated for the glass build without a
/// compiler; not run. Never run while `/Applications/Transcribe.app` shares the test copy's bundle id, and
/// never two Mac UI runs at once.
final class MacCallPromptRedesignTests: FlowTestCase {
    private let microphone = "Microphone", both = "Microphone and Mac audio"

    @MainActor private func launch(source: String? = nil, call: String? = nil) -> XCUIApplication {
        var environment: [String: String] = [:]
        if let call { environment["TRANSCRIBE_CALL_PROMPT"] = call }
        let app = UITestApp.launch(seed: "canvas", script: "newVoices", source: source, macAudioExplained: true,
                                   now: "2026-12-16T15:30:00+11:00", extraEnvironment: environment)
        app.waitFor(AX.MacHome.screen, timeout: 20)
        return app
    }

    /// The board's prompt: 300 wide, the app in a call, what Record captures; Not Now dismisses it.
    @MainActor func testThePromptIsTheBoardsWidthAndWords() {
        let app = launch(call: "com.apple.FaceTime")
        Wait.label(app.waitFor(AX.CallPrompt.title), equals: "FaceTime is in a call")
        Wait.label(app.element(AX.CallPrompt.body), equals: "Records your microphone. Let everyone know you're recording.")
        let width = app.element(AX.CallPrompt.panel).frame.width
        XCTAssertEqual(width, 300, accuracy: 2, "the prompt is 300 pt wide, as on the board")
        XCTAssertTrue(app.element(AX.CallPrompt.name).exists, "the meeting name field")
        XCTAssertTrue(app.element(AX.CallPrompt.record).isHittable, "Record")
        app.element(AX.CallPrompt.notNow).click()
        app.waitForGone(AX.CallPrompt.panel, timeout: 5)
    }

    /// The capsule reads "Record" (it carries no value since the glass build), and its chevron ("Record From") names
    /// the source as its value.
    @MainActor func testTheCapsuleNamesTheSource() {
        let app = launch(source: "both")
        let key = app.waitFor(AX.MacHome.recordControl)
        Wait.until(key, "label == %@", "Record")
        let words = app.waitFor(AX.MacHome.source)
        Wait.check(words, "the words to read “\(both)”") { ($0.value as? String) == self.both }
    }

    /// The chevron opens the record menu: one verb per source and Import Audio…; picking one records with it, in the
    /// detail pane.
    @MainActor func testTheWordsOpenTheRecordMenu() {
        let app = launch(source: "both")
        app.openRecordMenu()
        for title in [RecordingSourceTitles.recordBoth, RecordingSourceTitles.recordMicrophoneOnly,
                      RecordingSourceTitles.recordMacAudioOnly, "Import Audio…"] {
            XCTAssertTrue(app.openMenuItem(matching: NSPredicate(format: "title == %@", title)).exists,
                          "The menu lists “\(title)”")
        }
        app.chooseMenuItem(RecordingSourceTitles.recordMicrophoneOnly, id: AX.Mac.toolbarRecordSource("microphone"))
        app.waitForRecordingPane()
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording the microphone")
        app.element(AX.Recording.stopButton).click()
        app.waitForGone(AX.Recording.screen, timeout: 15)
    }

    /// A click on the capsule records in the detail pane; "Stop" takes the capsule's place, and the sidebar shows the
    /// recording line, until the recording stops.
    @MainActor func testTheKeyRecordsAndTheStripTakesItsPlace() {
        let app = launch()
        app.waitFor(AX.MacHome.recordControl).click()
        app.waitForRecordingPane()
        app.waitFor(AX.Mac.toolbarRecordingPill)
        XCTAssertFalse(app.element(AX.MacHome.recordControl).exists, "no record key while recording")
        app.element(AX.Mac.toolbarStop).click()
        app.waitFor(AX.MacHome.recordControl, timeout: 15)
    }
}
