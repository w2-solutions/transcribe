import XCTest

/// The Mac main window with the `library` seed, on the shell of the glass build of 2026-12-19 (`mac-shell-glass.md`;
/// the home of 2026-12-16 before it): the glass sidebar (Recordings and People, the Now area with the place line,
/// Settings), the top bar (the Record capsule, the search field; Person, Tag, When and From under it only while
/// searching), the timeline column, the pane, and a row opening its transcript. No Favourites, Unnamed item or New
/// Recording pill. Also the screenshots the spec asks for (main window light and dark, every Settings pane, a
/// recording in Both mode in the pane) as kept attachments. Updated for the glass build without a compiler; not run.
final class MacSmokeTests: FlowTestCase {
    @MainActor func testMainWindowSidebarAndTranscript() {
        // Summaries off: with them on, the fake model titles the untitled recordings "Conversation summary" at launch,
        // and this test reads the date title (as the other date-title tests do).
        let app = UITestApp.launch(seed: "library", extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.MacHome.screen, timeout: 20)
        for id in [AX.MacHome.recordings, AX.MacHome.people, AX.MacHome.search, AX.MacHome.settings,
                   AX.MacHome.column, AX.MacHome.footer] {
            app.waitFor(id)
        }
        // The four menus show only while searching (the scope bar).
        XCTAssertFalse(app.element(AX.MacHome.menu("tag")).exists, "No scope bar until the search has the focus")
        app.showSearchScopeBar()
        for menu in ["person", "tag", "when", "whose"] {
            app.waitFor(AX.MacHome.menu(menu))
        }
        // The tags, by name, in the Tag menu.
        XCTAssertEqual(app.sidebarTagNames(), ["Ideas", "Personal", "Work"])
        // Gone in the redesign: Favourites (round 2), the Unnamed filter, the New Recording pill and its source line, the
        // Voices badge.
        XCTAssertFalse(app.staticTexts["Favourites"].exists, "No Favourites")
        XCTAssertFalse(app.element(RetiredAX.sidebarUnnamed).exists, "No Unnamed item")
        XCTAssertFalse(app.element(RetiredAX.sidebarNewRecording).exists, "No New Recording pill")
        XCTAssertFalse(app.element(RetiredAX.sidebarNewRecordingSource).exists)
        XCTAssertFalse(app.element(RetiredAX.sidebarVoicesBadge).exists, "No badge on People")
        Wait.label(app.waitFor(AX.MacHome.footer), contains: "Nothing is uploaded")

        // The one record control is the top bar's capsule, right of the sidebar; Settings is the sidebar's last row,
        // under the place line; neither is in the window toolbar.
        let key = app.waitFor(AX.MacHome.recordControl)
        let column = app.waitFor(AX.MacHome.column)
        let settings = app.waitFor(AX.MacHome.settings)
        let footer = app.waitFor(AX.MacHome.footer)
        XCTAssertLessThan(key.frame.midY, column.frame.midY, "The Record capsule is at the top of the window")
        XCTAssertGreaterThan(key.frame.minX, settings.frame.maxX, "The Record capsule is right of the sidebar")
        XCTAssertLessThan(settings.frame.maxX, column.frame.minX + 1, "Settings is in the sidebar, left of the column")
        XCTAssertGreaterThan(settings.frame.midY, footer.frame.midY, "Settings is the sidebar's last row")
        for id in [AX.MacHome.settings, AX.MacHome.recordControl, AX.MacHome.source] {
            XCTAssertFalse(app.toolbars.descendants(matching: .any).matching(identifier: id).firstMatch.exists,
                           "\(id) is not in the toolbar")
        }
        XCTAssertFalse(app.element(AX.Mac.toolbarStop).exists, "No stop button while nothing records")

        // The timeline: three rows under Today and Yesterday; nothing selected yet.
        Wait.value(app.waitFor(AX.Home.section(0)), equals: "Today")
        app.assertCount(3, of: AX.Home.row)
        app.waitFor(AX.MacHome.detailEmpty)
        let window = app.windows.containing(.any, identifier: AX.MacHome.screen).firstMatch
        XCTAssertEqual(window.title, "Transcribe", "The window is named Transcribe with nothing selected")

        app.openHomeRow(1)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.turn(0))
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
        // The people chips (a chip's value is its kind, so its name is read from its label), on the inspector's Info
        // tab while the inspector is drawn.
        app.showTranscriptInfo()
        Wait.until(app.waitFor(AX.Transcript.chip(0)), "label == %@ OR title == %@", "Liam", "Liam")
        Wait.until(app.waitFor(AX.Transcript.chip(1)), "label == %@ OR title == %@", "Karan", "Karan")
        app.waitFor(AX.Transcript.copyButton)
        app.waitForGone(AX.MacHome.detailEmpty)
        // The transcript's title (an untitled recording: its date) heads the pane, right of the timeline column.
        let title = app.waitFor(AX.Transcript.title)
        Wait.until(title, "label CONTAINS %@", "Wed 18 Nov")
        XCTAssertGreaterThanOrEqual(title.frame.minX, app.element(AX.MacHome.column).frame.maxX,
                                    "The title is over the transcript, right of the timeline column")
    }

    /// The Record capsule, and the chevron beside it that opens the menu of verbs with a click; while recording
    /// "Stop · 0:12" takes the capsule's place in the top bar and the sidebar shows the recording line.
    @MainActor func testRecordControlChevronOpensItsMenu() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        let control = app.waitFor(AX.MacHome.recordControl)
        // Its label; `Wait.label` would read its value on the Mac, the default source ("Microphone").
        Wait.until(control, "label == %@", "Record")
        let controlFrame = control.frame
        app.chooseFromPlainMenu(AX.MacHome.source, item: "Record Microphone Only",
                                id: AX.Mac.toolbarRecordSource("microphone"))
        // Choosing a verb records with its source, in the detail pane.
        let stop = app.waitFor(AX.Mac.toolbarStop, timeout: 10)
        app.waitFor(AX.Mac.toolbarRecordingPill)
        app.waitForRecordingPane()
        XCTAssertEqual(stop.frame.minX, controlFrame.minX, accuracy: 2, "Stop is where the Record capsule was")
        XCTAssertFalse(app.element(AX.MacHome.recordControl).exists, "Stop takes the capsule's place")
        stop.click()
        app.waitFor(AX.MacHome.recordControl, timeout: 20)

        // The chevron's menu also holds Import Audio… (Escape closes it without recording).
        app.openRecordMenu()
        XCTAssertTrue(app.openMenuItem(matching: NSPredicate(format: "title == %@", "Import Audio…")).exists,
                      "The capsule's menu")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(app.element(AX.Mac.toolbarStop).exists, "Nothing records")
    }

    /// An empty library: the timeline says "No recordings yet" and the pane is the first-launch pane with its Record
    /// button, not "Select a recording" (there is nothing to select).
    @MainActor func testEmptyLibraryLeavesTheDetailPlain() {
        let app = UITestApp.launch(seed: "empty")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.waitFor(AX.MacHome.timelineEmpty, timeout: 20)
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "empty")
        XCTAssertFalse(app.staticTexts["Select a recording"].exists, "Nothing to select, so no instruction")
        XCTAssertFalse(app.element(AX.MacHome.detailEmpty).exists, "Nothing to select, so no instruction")
        app.waitFor(AX.MacShell.firstLaunch)
        app.waitFor(AX.MacHome.newRecording)
    }

    /// The sidebar's Settings row opens Settings (the sidebar window); ⌘, opens it too.
    @MainActor func testSettingsRowOpensSettings() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        let gear = app.waitFor(AX.MacHome.settings)
        XCTAssertEqual(gear.label, "Settings", "The row reads Settings")
        gear.click()
        app.waitFor(AX.Settings.sidebarWindow)
        app.waitFor(AX.Settings.screen)
        app.closeSettingsWindow()

        app.shortcut(",")
        app.waitFor(AX.Settings.sidebarWindow)
        app.waitFor(AX.Settings.screen)
    }

    /// Screenshots for review (kept attachments): the main window light and dark with a transcript, every Settings
    /// pane, and a recording of the microphone and Mac audio in the detail pane. Automatic summaries are off, so the
    /// fake model never titles every recording "Conversation summary" and the screenshots keep the seed's titles.
    @MainActor func testScreenshotsForReview() {
        let noSummaries = ["TRANSCRIBE_SUMMARIES": "off"]
        let app = UITestApp.launch(seed: "library", route: "transcript:1", extraEnvironment: noSummaries)
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.turn(0))
        attach(app.windows.firstMatch, "main-light")
        for pane in ["overview", "recording", "calls", "alwaysOn", "dictation", "summaries", "models", "icloud",
                     "sharing", "claude", "general", "about"] {
            app.openSettings(tab: pane)
            attach(app.windows.containing(.any, identifier: AX.Settings.screen).firstMatch, "settings-\(pane)")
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
        both.waitFor(AX.MacHome.screen, timeout: 20)
        both.shortcut("n")
        both.waitForRecordingPane()
        Wait.label(both.waitFor(AX.Recording.source), equals: "Recording the microphone and Mac audio")
        both.waitFor(AX.Recording.levelMeterMic)
        attach(both.windows.containing(.any, identifier: AX.MacHome.screen).firstMatch, "main-while-recording")
        both.popOutRecording()
        attach(both.windows.containing(.any, identifier: AX.Mac.recordingWindow).firstMatch, "recording-both")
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
