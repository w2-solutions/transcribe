import XCTest

/// The Mac Recording window (redesign §3.5.2, §3.6): `empty` seed with the `newVoices` script (conversation B, two
/// new voices), recording the microphone (`UITestApp` keeps old flows on it). Closing or hiding the window keeps the
/// recording running; the live strip (`mac.toolbar.recordingPill`, at the foot of the home's column since the redesign of
/// 2026-12-16) takes the record key's place, brings the window back and has its own stop button. After processing, the two new voices show as Speaker 1 and Speaker 2
/// in the speakers line and on the turns, with nothing asking to name them.
/// On the Mac the recording screen carries `AX.Mac.recordingWindow` (it replaces the shared `AX.Recording.screen`).
final class MacRecordingTests: FlowTestCase {
    @MainActor private func startRecording() -> XCUIApplication {
        let app = UITestApp.launch(seed: "empty", script: "newVoices")
        app.portBWaitForHome()
        app.portBWaitForEmptyTimeline()
        app.shortcut("n")
        app.waitFor(AX.Mac.recordingWindow)
        // Live text (display-only) runs at 10× under `instant`.
        Wait.label(app.element(AX.Recording.liveText), contains: "Karan", timeout: 5)
        return app
    }

    @MainActor private func recordingWindow(_ app: XCUIApplication) -> XCUIElement {
        app.windows.containing(.any, identifier: AX.Mac.recordingWindow).firstMatch
    }

    /// The finished recording: selected, finished in the timeline, two unnamed voices in the speakers line and on the
    /// turns (the "2 new voices" banner is gone by design), and no question or banner about naming them.
    @MainActor private func assertTwoQuietNewVoices(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.Transcript.screen, timeout: 15, file: file, line: line)
        app.portBWaitForFinished(row: 0, timeout: 15, file: file, line: line)
        // The people chips (redesign: `transcript.chip.<i>`, label "Speaker 1, not named").
        Wait.label(app.waitFor(AX.Transcript.chip(0), timeout: 15, file: file, line: line),
                   equals: "Speaker 1, not named", file: file, line: line)
        Wait.label(app.element(AX.Transcript.chip(1)), equals: "Speaker 2, not named", file: file, line: line)
        XCTAssertFalse(app.element(AX.Transcript.chip(2)).exists, "Two voices", file: file, line: line)
        Wait.label(app.element(AX.Transcript.turnChip(0)), equals: "Speaker 1", file: file, line: line)
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Speaker 2", file: file, line: line)
        XCTAssertFalse(app.element(RetiredAX.newVoicesBanner).exists, "No banner nags to name the voices",
                       file: file, line: line)
        XCTAssertFalse(app.element(AX.Transcript.askBanner).exists, "Nothing to ask", file: file, line: line)
        app.assertCount(1, of: AX.Home.row, file: file, line: line)
    }

    @MainActor func testCloseWindowThenStripReopensThenStop() {
        let app = startRecording()
        let window = recordingWindow(app)
        XCTAssertTrue(window.exists, "The recording opens in its own window")
        // While recording, the column's foot shows the live strip instead of the record key.
        app.waitFor(AX.Mac.toolbarRecordingPill)
        app.waitFor(AX.Mac.toolbarStop)
        XCTAssertFalse(app.element(AX.MacHome.recordControl).exists, "The strip takes the record control's place")
        window.buttons[XCUIIdentifierCloseWindow].click()
        app.waitForGone(AX.Mac.recordingWindow)

        // The recording keeps running: the strip brings the window back, and the timeline shows it recording.
        Wait.value(app.waitFor(AX.Home.rowStatus(0)), equals: "recording")
        app.waitFor(AX.Mac.toolbarRecordingPill).click()
        app.waitFor(AX.Mac.recordingWindow)
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.textValue, timeout: 5)

        app.element(AX.Recording.stopButton).click()
        app.waitForGone(AX.Mac.recordingWindow)
        app.waitForGone(AX.Mac.toolbarRecordingPill)
        app.waitFor(AX.MacHome.recordControl)

        // Processing runs, then the new recording's transcript is selected in the main window.
        assertTwoQuietNewVoices(app)
    }

    @MainActor func testMinimiseThenStopFromTheMenu() {
        let app = startRecording()
        app.element(AX.Recording.minimiseButton).click()
        app.waitForGone(AX.Mac.recordingWindow)
        app.waitFor(AX.Mac.toolbarRecordingPill)

        // Stop Recording (⌘.) works with the window closed.
        app.shortcut(".")
        app.waitForGone(AX.Mac.toolbarRecordingPill, timeout: 15)
        assertTwoQuietNewVoices(app)
    }

    /// The live strip's own stop button stops without the Recording window.
    @MainActor func testToolbarStripStopButtonStops() {
        let app = startRecording()
        app.element(AX.Recording.minimiseButton).click()
        app.waitForGone(AX.Mac.recordingWindow)
        app.waitFor(AX.Mac.toolbarStop).click()
        app.waitForGone(AX.Mac.toolbarRecordingPill, timeout: 15)
        XCTAssertFalse(app.element(AX.Mac.recordingWindow).exists, "Stopping from the strip opens no window")
        assertTwoQuietNewVoices(app)
    }

    /// The Recording window's ⋯ offers Language, Tags… and Discard Recording…; Discard asks, then keeps nothing.
    @MainActor func testDiscardFromTheMoreMenu() {
        let app = startRecording()
        app.chooseFromPlainMenu(AX.Recording.moreButton, item: "Discard Recording…", id: AX.Recording.Menu.discard)
        // Keep Recording first: nothing changes.
        app.button(nil, title: "Keep Recording").click()
        app.waitFor(AX.Mac.recordingWindow)
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.textValue, timeout: 5)

        app.chooseFromPlainMenu(AX.Recording.moreButton, item: "Discard Recording…", id: AX.Recording.Menu.discard)
        app.button(AX.Recording.discardConfirm, title: "Discard").click()
        app.waitForGone(AX.Mac.recordingWindow, timeout: 15)
        app.waitForGone(AX.Mac.toolbarRecordingPill, timeout: 15)
        app.portBWaitForEmptyTimeline()
        app.assertCount(0, of: AX.Home.row)
    }

    /// Tags… while recording: the picker tags the recording that is still capturing.
    @MainActor func testTagWhileRecording() {
        let app = UITestApp.launch(seed: "library", script: "newVoices")
        app.portBWaitForHome()
        app.shortcut("n")
        app.waitFor(AX.Mac.recordingWindow)
        app.chooseFromPlainMenu(AX.Recording.moreButton, item: "Tags…", id: AX.Recording.Menu.tags)
        app.waitFor(AX.Tags.sheet)
        let personal = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'tags.option.' AND label == 'Personal'")).firstMatch
        XCTAssertTrue(personal.waitForExistence(timeout: 5), "The picker lists the library's tags")
        personal.click()
        Wait.check(personal, "Personal applied") { $0.isSelected }
        app.button(AX.Tags.done, title: "Done").click()
        app.waitForGone(AX.Tags.sheet)

        app.shortcut(".")
        app.waitForGone(AX.Mac.recordingWindow, timeout: 15)
        app.waitFor(AX.Transcript.screen, timeout: 15)
        Wait.label(app.waitFor(AX.Transcript.tag(0), timeout: 15), equals: "Tag, Personal")
        // Only the new recording has Personal: the header's Tag ▾ narrows the timeline to it.
        app.portBFilterByTag(named: "Personal")
        app.assertCount(1, of: AX.Home.row)
    }
}
