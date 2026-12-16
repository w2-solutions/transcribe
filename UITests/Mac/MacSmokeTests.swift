import XCTest

/// The Mac main window with the `library` seed, on the home of 2026-12-16 (board A2-Mac, `home-timeline.md` "Mac home
/// as built"; ported in tranche 3.3a): the header (Recordings | People, the search with Person, Tag, When and Whose,
/// the Settings gear), the timeline column with the record control at its foot and the privacy footer, the pane, and
/// a row opening its transcript. No sidebar any more: no Favourites, Unnamed item or New Recording pill to look for
/// there. Also the screenshots the spec asks for (main window light and dark, every Settings pane, the Recording
/// window in Both mode) as kept attachments.
final class MacSmokeTests: FlowTestCase {
    @MainActor func testMainWindowSidebarAndTranscript() {
        // Summaries off: with them on, the fake model titles the untitled recordings "Conversation summary" at launch,
        // and this test reads the date title (as the other date-title tests do).
        let app = UITestApp.launch(seed: "library", extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.MacHome.screen, timeout: 20)
        for id in [AX.MacHome.sections, AX.MacHome.search, AX.MacHome.menu("person"), AX.MacHome.menu("tag"),
                   AX.MacHome.menu("when"), AX.MacHome.menu("whose"), AX.MacHome.settings, AX.MacHome.column,
                   AX.MacHome.footer] {
            app.waitFor(id)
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

        // The one record control floats at the foot of the timeline column, and Settings is the header's gear; neither
        // is in the window toolbar.
        let key = app.waitFor(AX.MacHome.recordControl)
        let column = app.waitFor(AX.MacHome.column)
        XCTAssertTrue(column.frame.minX <= key.frame.midX && key.frame.midX <= column.frame.maxX,
                      "The key is in the timeline column")
        XCTAssertGreaterThan(key.frame.midY, column.frame.midY, "The key sits at the foot of the column")
        let settings = app.waitFor(AX.MacHome.settings)
        XCTAssertLessThan(settings.frame.maxY, column.frame.minY + 1, "Settings is in the header, above the column")
        XCTAssertGreaterThan(settings.frame.minX, column.frame.maxX, "Settings sits at the header's right")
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
        // The people chips (a chip's value is its kind, so its name is read from its label).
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

    /// The record key, and "New Recording" beside it that opens the source menu with a click; while recording the live
    /// strip and its stop button take the control's place at the foot of the column.
    @MainActor func testRecordControlChevronOpensItsMenu() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        let control = app.waitFor(AX.MacHome.recordControl)
        // Its label; `Wait.label` would read its value on the Mac, the default source ("Microphone").
        Wait.until(control, "label == %@", "Start recording")
        app.chooseFromPlainMenu(AX.MacHome.source, item: "Microphone", id: AX.Mac.toolbarRecordSource("microphone"))
        // Choosing a source records with it.
        let stop = app.waitFor(AX.Mac.toolbarStop, timeout: 10)
        app.waitFor(AX.Mac.toolbarRecordingPill)
        let column = app.element(AX.MacHome.column).frame
        XCTAssertTrue(column.minX <= stop.frame.midX && stop.frame.midX <= column.maxX, "Stop is in the column")
        XCTAssertFalse(app.element(AX.MacHome.recordControl).exists, "The strip takes the control's place")
        stop.click()
        app.waitFor(AX.MacHome.recordControl, timeout: 20)

        // A right-click on the key opens the same menu (Escape closes it without recording).
        app.element(AX.MacHome.recordControl).rightClick()
        XCTAssertTrue(app.menuItems["Import Audio…"].firstMatch.waitForExistence(timeout: 5), "The key's menu")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(app.element(AX.Mac.toolbarStop).exists, "Nothing records")
    }

    /// An empty library: the timeline says "No recordings yet" and the pane says nothing (there is nothing to select).
    @MainActor func testEmptyLibraryLeavesTheDetailPlain() {
        let app = UITestApp.launch(seed: "empty")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.waitFor(AX.MacHome.timelineEmpty, timeout: 20)
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "empty")
        XCTAssertFalse(app.staticTexts["Select a recording"].exists, "Nothing to select, so no instruction")
        XCTAssertFalse(app.element(AX.MacHome.detailEmpty).exists, "Nothing to select, so no instruction")
    }

    /// The header's gear opens Settings (the sidebar window); ⌘, opens it too. The sidebar and its ⌃⌘S went with the
    /// redesign, so the gear is always on screen.
    @MainActor func testSettingsRowOpensSettings() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        let gear = app.waitFor(AX.MacHome.settings)
        XCTAssertEqual(gear.label, "Settings", "The gear reads Settings")
        gear.click()
        app.waitFor(AX.Settings.sidebarWindow)
        app.waitFor(AX.Settings.screen)
        app.closeSettingsWindow()

        app.shortcut(",")
        app.waitFor(AX.Settings.sidebarWindow)
        app.waitFor(AX.Settings.screen)
    }

    /// Screenshots for review (kept attachments): the main window light and dark with a transcript, every Settings
    /// pane, and the Recording window recording the microphone and Mac audio. Automatic summaries are off, so the
    /// fake model never titles every recording "Conversation summary" and the screenshots keep the seed's titles.
    @MainActor func testScreenshotsForReview() {
        let noSummaries = ["TRANSCRIBE_SUMMARIES": "off"]
        let app = UITestApp.launch(seed: "library", route: "transcript:1", extraEnvironment: noSummaries)
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.turn(0))
        attach(app.windows.firstMatch, "main-light")
        for pane in ["overview", "icloud", "sharing", "claude", "recording", "alwaysOn", "shortcuts", "dictation",
                     "summaries", "general", "about"] {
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
        both.waitFor(AX.Mac.recordingWindow)
        Wait.label(both.waitFor(AX.Recording.source), equals: "Recording the microphone and Mac audio")
        both.waitFor(AX.Recording.levelMeterMic)
        attach(both.windows.containing(.any, identifier: AX.Mac.recordingWindow).firstMatch, "recording-both")
        attach(both.windows.containing(.any, identifier: AX.MacHome.screen).firstMatch, "main-while-recording")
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
