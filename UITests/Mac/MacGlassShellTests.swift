import XCTest

/// The Mac window shell of the glass build of 2026-12-19 (`mac-shell-glass.md`, `recording-in-place.md`,
/// `transcript-redesign.md` "Glass build"): the glass sidebar and top bar, the search scope bar that shows only while
/// searching, the first-launch pane, record in place with Pop Out and Show in Transcribe, and the transcript's
/// inspector. Fake engine only (`UITestApp.launch`). Written without a compiler; never run.
final class MacGlassShellTests: FlowTestCase {
    static let now = "2026-12-16T15:30:00+11:00"

    @MainActor private func launchCanvas(route: String? = nil) -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", route: route, now: Self.now,
                                   extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"])
        app.portBWaitForHome()
        return app
    }

    /// The sidebar holds Recordings, People and Settings; the top bar holds the Record capsule, its Record From
    /// chevron and the search field. The scope bar's menus are not drawn until the search field is used.
    @MainActor func testTheSidebarAndTopBar() {
        let app = launchCanvas()
        app.waitFor(AX.MacHome.recordings)
        app.waitFor(AX.MacHome.people)
        app.waitFor(AX.MacHome.settings)
        Wait.label(app.waitFor(AX.MacHome.recordControl), equals: "Record")
        app.waitFor(AX.MacHome.source)
        app.waitFor(AX.MacHome.search)
        XCTAssertFalse(app.element(AX.Mac.toolbarStop).exists, "Nothing is recording")

        XCTAssertFalse(app.element(AX.MacHome.menu("tag")).exists, "The scope bar shows only while searching")
        app.showSearchScopeBar()
        for name in ["person", "tag", "when", "whose"] {
            app.waitFor(AX.MacHome.menu(name))
        }
    }

    /// Hide Sidebar takes the sidebar's rows away and leaves a Show Sidebar button in the top bar, which brings them
    /// back.
    @MainActor func testTheSidebarHidesAndShows() {
        let app = launchCanvas()
        app.waitFor(AX.MacHome.recordings)
        app.waitFor(AX.MacShell.sidebarToggle).click()
        app.waitForGone(AX.MacHome.recordings)
        app.waitFor(AX.MacHome.recordControl)
        app.waitFor(AX.MacShell.sidebarToggle).click()
        app.waitFor(AX.MacHome.recordings)
    }

    /// An empty library shows the first-launch pane in the detail, with its own Record button.
    @MainActor func testAnEmptyLibraryShowsTheFirstLaunchPane() {
        let app = UITestApp.launch(seed: "empty")
        app.portBWaitForHome()
        app.waitFor(AX.MacShell.firstLaunch, timeout: 15)
        app.waitFor(AX.MacShell.firstLaunchRecord)
        app.waitFor(AX.MacShell.firstLaunchImport)
        XCTAssertFalse(app.element(AX.Recording.screen).exists, "Nothing is recording")
    }

    /// ⌘N records in the main window's pane; Pop Out moves the recording to the Recording window and Show in
    /// Transcribe brings it back; Stop in the top bar ends it and the transcript takes the pane.
    @MainActor func testRecordingInPlacePopsOutAndBack() {
        let app = UITestApp.launch(seed: "empty", script: "newVoices")
        app.portBWaitForHome()
        app.portBWaitForEmptyTimeline()
        app.shortcut("n")
        app.waitForRecordingPane()
        XCTAssertFalse(app.element(AX.Mac.recordingWindow).exists, "A recording started in the app shows in the pane")
        app.waitFor(AX.Mac.toolbarStop)
        XCTAssertFalse(app.element(AX.MacShell.firstLaunch).exists, "The recording takes the pane")

        app.popOutRecording()
        app.waitFor(AX.RecordingPane.showInApp).click()
        app.waitForGone(AX.Mac.recordingWindow)
        app.waitForRecordingPane()

        app.waitFor(AX.Mac.toolbarStop).click()
        app.waitFor(AX.Transcript.screen, timeout: 15)
        app.waitForGone(AX.Mac.toolbarStop)
        Wait.label(app.waitFor(AX.MacHome.recordControl), equals: "Record")
    }

    /// A transcript opens with its inspector: Summary, Info and Chat tabs; the people chips are on Info; the
    /// inspector toggle closes and opens it.
    @MainActor func testTheTranscriptInspectorAndItsTabs() {
        let app = launchCanvas(route: "transcript:1")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Inspector.tab("summary"))
        app.waitFor(AX.Transcript.chatToggle)
        app.waitFor(AX.Inspector.tab("info")).click()
        app.waitFor(AX.Transcript.chip(0))

        app.waitFor(AX.Inspector.toggle).click()
        app.waitForGone(AX.Inspector.tab("info"))
        app.waitFor(AX.Inspector.toggle).click()
        app.waitFor(AX.Inspector.tab("info"))
    }
}
