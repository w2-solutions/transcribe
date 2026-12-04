import XCTest

/// The Mac main window with the `library` seed (redesign §3.1 to §3.4, round 2): the sidebar (All Recordings, the tags
/// Ideas, Personal and Work, Voices, and the Settings row at its foot; no Favourites, no Unnamed item, no New Recording
/// pill, no counts), the record key floating at the foot of the list column, the list header, and a row opening its
/// transcript. Also the screenshots the spec asks for (main window light and dark, every Settings tab, the Recording
/// window in Both mode) as kept attachments.
final class MacSmokeTests: FlowTestCase {
    @MainActor func testMainWindowSidebarAndTranscript() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Mac.sidebarAll)
        app.waitFor(AX.Mac.sidebarTags)
        app.waitFor(AX.Mac.sidebarNewTag)
        app.waitFor(AX.Mac.sidebarVoices)
        // The tags, by name, under their header.
        XCTAssertEqual(app.sidebarTagNames(), ["Ideas", "Personal", "Work"])
        // Gone in the redesign: Favourites (round 2), the Unnamed filter, the New Recording pill and its source line, the
        // Voices badge.
        XCTAssertFalse(app.element(AX.Mac.sidebarFavourites).exists, "No Favourites in the sidebar")
        XCTAssertFalse(app.outlines.staticTexts["Favourites"].exists, "No Favourites in the sidebar")
        XCTAssertFalse(app.element(RetiredAX.sidebarUnnamed).exists, "No Unnamed item in the sidebar")
        XCTAssertFalse(app.element(RetiredAX.sidebarNewRecording).exists, "No New Recording pill in the sidebar")
        XCTAssertFalse(app.element(RetiredAX.sidebarNewRecordingSource).exists)
        XCTAssertFalse(app.element(RetiredAX.sidebarVoicesBadge).exists, "No badge on Voices")
        Wait.label(app.waitFor(AX.Mac.sidebarFooter), contains: "Nothing is uploaded")

        // Round 2 (D6): the one record key floats at the foot of the list column, and Settings is a row at the foot of
        // the sidebar; neither is in the toolbar.
        let key = app.waitFor(AX.Mac.toolbarRecordSourceMenu)
        let list = app.waitFor(AX.Mac.recordingList)
        app.waitFor(AX.Mac.toolbarRecordMenu)
        XCTAssertEqual(key.frame.midX, list.frame.midX, accuracy: 24, "The key sits on the list column's centre line")
        XCTAssertGreaterThan(key.frame.midY, list.frame.midY, "The key sits at the foot of the list column")
        let settings = app.waitFor(AX.Mac.settingsButton)
        XCTAssertLessThan(settings.frame.maxX, list.frame.minX + 1, "Settings is in the sidebar, left of the list")
        XCTAssertGreaterThan(settings.frame.minY, app.element(AX.Mac.sidebarVoices).frame.maxY,
                             "Settings sits below the sidebar's items")
        XCTAssertLessThan(settings.frame.maxY, app.element(AX.Mac.sidebarFooter).frame.minY + 1,
                          "Settings sits above the privacy line")
        for id in [AX.Mac.settingsButton, AX.Mac.toolbarRecordSourceMenu, AX.Mac.toolbarRecordMenu] {
            XCTAssertFalse(app.toolbars.descendants(matching: .any).matching(identifier: id).firstMatch.exists,
                           "\(id) is not in the toolbar")
        }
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
        // The transcript's title (an untitled recording: its date) sits over the detail column, not over the list.
        app.waitFor(AX.Transcript.title)
        let title = app.waitFor(AX.Transcript.titleField)
        Wait.label(title, contains: "Wed 18 Nov")
        XCTAssertGreaterThanOrEqual(title.frame.minX, app.element(AX.Mac.recordingList).frame.maxX,
                                    "The title is over the transcript, right of the list column")
    }

    /// The record key, and the chevron beside it that opens the source menu with a click; while recording the live strip
    /// and its stop button take the key's place at the foot of the list column.
    @MainActor func testRecordControlChevronOpensItsMenu() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        let control = app.waitFor(AX.Mac.toolbarRecordSourceMenu)
        // Its label; `Wait.label` would read its value on the Mac, the default source ("Microphone").
        Wait.until(control, "label == %@", "Start recording")
        app.chooseFromPlainMenu(AX.Mac.toolbarRecordMenu, item: "Microphone",
                                id: AX.Mac.toolbarRecordSource("microphone"))
        // Choosing a source records with it.
        let stop = app.waitFor(AX.Mac.toolbarStop, timeout: 10)
        app.waitFor(AX.Mac.toolbarRecordingPill)
        let list = app.element(AX.Mac.recordingList).frame
        XCTAssertTrue(list.minX <= stop.frame.midX && stop.frame.midX <= list.maxX, "Stop is in the list column")
        XCTAssertFalse(app.element(AX.Mac.toolbarRecordSourceMenu).exists, "The strip takes the key's place")
        stop.click()
        app.waitFor(AX.Mac.toolbarRecordSourceMenu, timeout: 20)

        // A right-click on the key opens the same menu (Escape closes it without recording).
        app.element(AX.Mac.toolbarRecordSourceMenu).rightClick()
        XCTAssertTrue(app.menuItems["Import Audio…"].firstMatch.waitForExistence(timeout: 5), "The key's menu")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(app.element(AX.Mac.toolbarStop).exists, "Nothing records")
    }

    /// An empty library: the list says "No recordings yet" and the detail column says nothing (there is nothing to
    /// select).
    @MainActor func testEmptyLibraryLeavesTheDetailPlain() {
        let app = UITestApp.launch(seed: "empty")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Library.emptyState, timeout: 20)
        XCTAssertFalse(app.staticTexts["Select a recording"].exists, "Nothing to select, so no instruction")
    }

    /// The Settings row at the foot of the sidebar opens Settings (round 2, D6). With the sidebar collapsed the row
    /// goes with it, and ⌘, still opens Settings.
    @MainActor func testSettingsRowOpensSettings() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        let row = app.waitFor(AX.Mac.settingsButton)
        XCTAssertTrue(app.text("Settings", in: row).exists || row.label == "Settings", "The row reads Settings")
        row.click()
        app.waitFor(AX.Settings.screen)
        app.closeSettingsWindow()

        // View → Hide Sidebar (⌃⌘S): the row hides with the sidebar; ⌘, still opens Settings.
        app.typeKey("s", modifierFlags: [.command, .control])
        app.waitUntilHidden(AX.Mac.sidebarAll)
        app.waitUntilHidden(AX.Mac.settingsButton)
        app.shortcut(",")
        app.waitFor(AX.Settings.screen)
    }

    /// Screenshots for review (kept attachments): the main window light and dark with a transcript, every Settings
    /// tab, and the Recording window recording the microphone and Mac audio. Automatic summaries are off, so the
    /// fake model never titles every recording "Conversation summary" and the screenshots keep the seed's titles.
    @MainActor func testScreenshotsForReview() {
        let noSummaries = ["TRANSCRIBE_SUMMARIES": "off"]
        let app = UITestApp.launch(seed: "library", route: "transcript:1", extraEnvironment: noSummaries)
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
                                    extraEnvironment: noSummaries.merging(["TRANSCRIBE_APPEARANCE": "dark"]) { a, _ in a })
        dark.waitFor(AX.Transcript.screen, timeout: 20)
        dark.waitFor(AX.Transcript.turn(0))
        attach(dark.windows.firstMatch, "main-dark")
        dark.terminate()

        let both = UITestApp.launch(seed: "empty", script: "newVoices", source: "both", macAudioExplained: true,
                                    outputRoute: "builtInSpeaker", extraEnvironment: noSummaries)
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
