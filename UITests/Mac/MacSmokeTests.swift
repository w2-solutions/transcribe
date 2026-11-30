import XCTest

/// The Mac main window with the `library` seed (redesign §3.1 to §3.4): the sidebar (All Recordings, Favourites, the
/// tags Ideas, Personal and Work, Voices; no Unnamed item, no New Recording pill, no counts), the toolbar's one record
/// control and the Settings gear, the list header, and a row opening its transcript. Also the screenshots the spec asks
/// for (main window light and dark, every Settings tab, the Recording window in Both mode) as kept attachments.
final class MacSmokeTests: FlowTestCase {
    @MainActor func testMainWindowSidebarAndTranscript() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Mac.sidebarAll)
        app.waitFor(AX.Mac.sidebarFavourites)
        app.waitFor(AX.Mac.sidebarTags)
        app.waitFor(AX.Mac.sidebarNewTag)
        app.waitFor(AX.Mac.sidebarVoices)
        // The tags, by name, under their header.
        XCTAssertEqual(app.sidebarTagNames(), ["Ideas", "Personal", "Work"])
        // Gone in the redesign: the Unnamed filter, the New Recording pill and its source line, the Voices badge.
        XCTAssertFalse(app.element(RetiredAX.sidebarUnnamed).exists, "No Unnamed item in the sidebar")
        XCTAssertFalse(app.element(RetiredAX.sidebarNewRecording).exists, "No New Recording pill in the sidebar")
        XCTAssertFalse(app.element(RetiredAX.sidebarNewRecordingSource).exists)
        XCTAssertFalse(app.element(RetiredAX.sidebarVoicesBadge).exists, "No badge on Voices")
        Wait.label(app.waitFor(AX.Mac.sidebarFooter), contains: "Nothing is uploaded")

        // The toolbar: one record control (Mac audio is offered by the fake engine) and the gear.
        app.waitFor(AX.Mac.toolbarRecordSourceMenu)
        app.waitFor(AX.Mac.settingsButton)
        XCTAssertFalse(app.element(AX.Mac.toolbarStop).exists, "No stop button while nothing records")

        // The list: its header names the selection and counts it; three rows; nothing selected yet.
        let header = app.waitFor(AX.Mac.listHeader)
        XCTAssertTrue(app.text("All Recordings", in: header).waitForExistence(timeout: 5), "The header names the list")
        XCTAssertTrue(app.text("3 recordings", in: header).exists, "The header counts the list")
        app.waitFor(AX.Mac.recordingList)
        app.assertCount(3, of: AX.Library.card)
        app.waitFor(AX.Mac.detailEmpty)
        let window = app.windows.containing(.any, identifier: AX.Mac.main).firstMatch
        XCTAssertEqual(window.title, "Transcribe", "The window is named Transcribe with nothing selected")

        app.openCard(1)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.turn(0))
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
        Wait.label(app.waitFor(AX.Transcript.speaker(1)), equals: "Liam")
        Wait.label(app.waitFor(AX.Transcript.speaker(2)), equals: "Karan")
        app.waitFor(AX.Transcript.copyButton)
        app.waitForGone(AX.Mac.detailEmpty)
        // The transcript's title and date sit over the detail column, not over the list.
        let title = app.waitFor(AX.Transcript.macTitle)
        Wait.label(title, contains: "Wed 18 Nov")
        XCTAssertGreaterThanOrEqual(title.frame.minX, app.element(AX.Mac.recordingList).frame.maxX,
                                    "The title is over the transcript, right of the list column")
    }

    /// The record control: the key with "Record", and a chevron that opens the source menu with a click.
    @MainActor func testRecordControlChevronOpensItsMenu() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        let control = app.waitFor(AX.Mac.toolbarRecordSourceMenu)
        Wait.label(control, equals: "Start recording")
        app.chooseFromPlainMenu(AX.Mac.toolbarRecordMenu, item: "Microphone",
                                id: AX.Mac.toolbarRecordSource("microphone"))
        // Choosing a source records with it.
        app.waitFor(AX.Mac.toolbarStop, timeout: 10).click()
        app.waitFor(AX.Mac.toolbarRecordSourceMenu, timeout: 20)
    }

    /// An empty library: the list says "No recordings yet" and the detail column says nothing (there is nothing to
    /// select).
    @MainActor func testEmptyLibraryLeavesTheDetailPlain() {
        let app = UITestApp.launch(seed: "empty")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Library.emptyState, timeout: 20)
        XCTAssertFalse(app.staticTexts["Select a recording"].exists, "Nothing to select, so no instruction")
    }

    /// The gear opens Settings, also with the sidebar collapsed (it sits over the list column).
    @MainActor func testSettingsGearOpensSettingsWithTheSidebarCollapsed() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Mac.settingsButton).click()
        app.waitFor(AX.Settings.screen)
        app.closeSettingsWindow()

        // View → Hide Sidebar (⌃⌘S): the gear stays and still opens Settings.
        app.typeKey("s", modifierFlags: [.command, .control])
        app.waitUntilHidden(AX.Mac.sidebarAll)
        let gear = app.waitFor(AX.Mac.settingsButton)
        XCTAssertTrue(gear.isHittable, "The gear stays on screen with the sidebar collapsed")
        gear.click()
        app.waitFor(AX.Settings.screen)
    }

    /// Screenshots for review (kept attachments): the main window light and dark with a transcript, every Settings
    /// tab, and the Recording window recording the microphone and Mac audio.
    @MainActor func testScreenshotsForReview() {
        let app = UITestApp.launch(seed: "library", route: "transcript:1")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.turn(0))
        attach(app.windows.firstMatch, "main-light")
        for tab in ["general", "recording", "icloud", "shortcuts", "claude", "updates", "about"] {
            app.openSettings(tab: tab)
            attach(app.windows.containing(.any, identifier: AX.Settings.screen).firstMatch, "settings-\(tab)")
        }
        app.closeSettingsWindow()
        app.terminate()

        let dark = UITestApp.launch(seed: "library", route: "transcript:1",
                                    extraEnvironment: ["TRANSCRIBE_APPEARANCE": "dark"])
        dark.waitFor(AX.Transcript.screen, timeout: 20)
        dark.waitFor(AX.Transcript.turn(0))
        attach(dark.windows.firstMatch, "main-dark")
        dark.terminate()

        let both = UITestApp.launch(seed: "empty", script: "newVoices", source: "both", macAudioExplained: true,
                                    outputRoute: "builtInSpeaker")
        both.waitFor(AX.Mac.main, timeout: 20)
        both.shortcut("n")
        both.waitFor(AX.Mac.recordingWindow)
        Wait.label(both.waitFor(AX.Recording.source), equals: "Recording the microphone and Mac audio")
        both.waitFor(AX.Recording.levelMeterMic)
        attach(both.windows.containing(.any, identifier: AX.Mac.recordingWindow).firstMatch, "recording-both")
        attach(both.windows.containing(.any, identifier: AX.Mac.main).firstMatch, "main-while-recording")
        both.shortcut(".")
        both.waitForGone(AX.Mac.recordingWindow, timeout: 15)
    }

    @MainActor private func attach(_ element: XCUIElement, _ name: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Nothing to screenshot for \(name)")
        let shot = XCTAttachment(screenshot: element.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
