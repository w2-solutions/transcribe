import XCTest

/// The prompt that asks whether to record when another app starts a call. `TRANSCRIBE_CALL_PROMPT` plays a call out with
/// the fake engine, as if FaceTime had started one. UI tests launch with the microphone as the source. Ported to the
/// redesign of 2026-12-16 (tranche 3.3b): the app opens on the new home, and the setting is on Settings' Recording pane.
final class MacCallPromptTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ call: String) -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", extraEnvironment: ["TRANSCRIBE_CALL_PROMPT": call])
        app.portBWaitForHome()
        return app
    }

    /// A prompt that exists and can be queried can still lie past the screen's edge, where nobody sees it. Both frames
    /// are in Core Graphics' coordinates (top left of the main display).
    private func assertOnOneScreen(_ frame: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(UInt32(ids.count), &ids, &count)
        let screens = ids.prefix(Int(count)).map(CGDisplayBounds)
        XCTAssertTrue(screens.contains { $0.contains(frame) }, "\(frame) is not wholly on one of \(screens)",
                      file: file, line: line)
    }

    @MainActor func testTheCallIsAskedAboutAndNotNowDismissesIt() {
        let app = launch("com.apple.FaceTime")
        Wait.label(app.waitFor(AX.CallPrompt.title), equals: "FaceTime is in a call")
        Wait.label(app.element(AX.CallPrompt.body), equals: "Records your microphone. Let everyone know you're recording.")
        assertOnOneScreen(app.element(AX.CallPrompt.panel).frame)
        app.element(AX.CallPrompt.notNow).click()
        app.waitForGone(AX.CallPrompt.panel, timeout: 5)
        XCTAssertFalse(app.element(AX.CallPrompt.panel).waitForExistence(timeout: 4),
                       "a dismissed call is not asked about again")
    }

    @MainActor func testRecordStartsARecordingNamedAsTyped() {
        let app = launch("com.apple.FaceTime")
        let name = app.waitFor(AX.CallPrompt.name)
        name.click()
        name.typeText("Weekly sync")
        app.element(AX.CallPrompt.record).click()
        app.waitForGone(AX.CallPrompt.panel, timeout: 5)
        // Transcribe is in front in a UI test, so the start shows the Recording window, as ⌘N does.
        app.waitFor(AX.Mac.recordingWindow)
        app.element(AX.Recording.stopButton).click()
        app.waitForGone(AX.Mac.recordingWindow, timeout: 15)
        XCTAssertTrue(app.staticTexts["Weekly sync"].waitForExistence(timeout: 10), "the recording has the typed name")
        // A timeline row carries that name as its title.
        let row = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'home.row.' AND identifier ENDSWITH '.title' AND (label == %@ OR value == %@)",
            "Weekly sync", "Weekly sync")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "a timeline row is titled with the typed name")
    }

    @MainActor func testARecordedCallThatEndsAsksWhetherToStop() {
        // The call ends 6 s after it starts; the question waits `CallPromptRules.sameCallGap` (30 s) in case of a mute.
        let app = launch("com.apple.FaceTime,ends:6")
        app.waitFor(AX.CallPrompt.record).click()
        app.waitFor(AX.Mac.recordingWindow)
        Wait.label(app.waitFor(AX.CallPrompt.title, timeout: 50), equals: "The FaceTime call ended")
        Wait.label(app.element(AX.CallPrompt.body), equals: "Transcribe is still recording.")
        app.element(AX.CallPrompt.stopRecording).click()
        app.waitForGone(AX.Mac.recordingWindow, timeout: 15)
        app.waitForGone(AX.CallPrompt.panel, timeout: 5)
    }

    @MainActor func testThePromptGoesWhenTheCallEnds() {
        let app = launch("com.apple.FaceTime,ends:4")
        app.waitFor(AX.CallPrompt.panel)
        app.waitForGone(AX.CallPrompt.panel, timeout: 10)
    }

    @MainActor func testTurningTheSettingOffHidesThePrompt() {
        let app = launch("com.apple.FaceTime")
        app.waitFor(AX.CallPrompt.panel)
        // "Ask to record calls" is in Settings → Calls since the glass build of 2026-12-19 (it was in Recording).
        app.portBOpenSettings(.calls)
        app.scrollTo(AX.CallPrompt.setting).click()
        app.waitForGone(AX.CallPrompt.panel, timeout: 5)
    }

    @MainActor func testNoPromptWhileRecordingNorForThatCallAfter() {
        let app = launch("com.apple.FaceTime,after:8")
        // ⌘N records in the main window's detail pane (glass build of 2026-12-19).
        app.shortcut("n")
        app.waitForRecordingPane()
        XCTAssertFalse(app.element(AX.CallPrompt.panel).waitForExistence(timeout: 12), "no prompt while recording")
        app.element(AX.Recording.stopButton).click()
        app.waitForGone(AX.Recording.screen, timeout: 15)
        XCTAssertFalse(app.element(AX.CallPrompt.panel).waitForExistence(timeout: 4),
                       "a call that began while recording is not asked about after")
    }
}
