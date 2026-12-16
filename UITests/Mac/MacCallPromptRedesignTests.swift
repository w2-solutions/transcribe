import XCTest

/// The call prompt and the record control on the redesign's home (`-newHome`, the canvas seed; boards R-Mac-CallPrompt,
/// R-Mac-CallEnded and A2-Mac). The prompt's behaviour is `MacCallPromptTests`; these check what the boards changed:
/// the prompt's width and words, and the home's record capsule (`MacHomeRecordDock`: the key, "New Recording" with the
/// source, its menu, and the live strip in its place while recording).
///
/// The capsule tests need `MacHomeView` to place `MacHomeRecordDock` (tranche 2.12). Never run while
/// `/Applications/Transcribe.app` shares the test copy's bundle id, and never two Mac UI runs at once.
final class MacCallPromptRedesignTests: FlowTestCase {
    private let microphone = "Microphone", both = "Microphone and Mac audio"

    @MainActor private func launch(source: String? = nil, call: String? = nil) -> XCUIApplication {
        var environment: [String: String] = [:]
        if let call { environment["TRANSCRIBE_CALL_PROMPT"] = call }
        let app = UITestApp.launch(seed: "canvas", script: "newVoices", source: source, macAudioExplained: true,
                                   now: "2026-12-16T15:30:00+11:00", extraEnvironment: environment,
                                   extraArguments: ["-newHome"])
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

    /// The capsule's key says the source as its value, and the words under "New Recording" name it too.
    @MainActor func testTheCapsuleNamesTheSource() {
        let app = launch(source: "both")
        let key = app.waitFor(AX.MacHome.recordControl)
        Wait.check(key, "the key to read “\(both)”") { ($0.value as? String) == self.both }
        let words = app.waitFor(AX.MacHome.source)
        Wait.check(words, "the words to read “\(both)”") { ($0.value as? String) == self.both }
    }

    /// The words open the record menu: the sources and Import Audio…; picking one records with it.
    @MainActor func testTheWordsOpenTheRecordMenu() {
        let app = launch(source: "both")
        app.waitFor(AX.MacHome.source).click()
        for title in [both, microphone, "Mac audio only", "Import Audio…"] {
            XCTAssertTrue(app.menuItems[title].firstMatch.waitForExistence(timeout: 5), "The menu lists “\(title)”")
        }
        app.menuItems[microphone].firstMatch.click()
        app.waitFor(AX.Mac.recordingWindow)
        Wait.label(app.waitFor(AX.Recording.source), equals: "Recording the microphone")
        app.element(AX.Recording.stopButton).click()
        app.waitForGone(AX.Mac.recordingWindow, timeout: 15)
    }

    /// A click on the key records; the live strip takes the capsule's place until the recording stops.
    @MainActor func testTheKeyRecordsAndTheStripTakesItsPlace() {
        let app = launch()
        app.waitFor(AX.MacHome.recordControl).click()
        app.waitFor(AX.Mac.recordingWindow)
        app.typeKey(.escape, modifierFlags: [])
        app.waitFor(AX.Mac.toolbarRecordingPill)
        XCTAssertFalse(app.element(AX.MacHome.recordControl).exists, "no record key while recording")
        app.element(AX.Mac.toolbarStop).click()
        app.waitFor(AX.MacHome.recordControl, timeout: 15)
    }
}
