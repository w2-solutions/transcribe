import XCTest

/// The Mac transcript pane of the redesign of 2026-12-16 (`transcript-redesign.md`, tranche 2.6), new home only: the
/// subtitle with the source and space, the space popover, the pane's Chat toggle and Share menu, the people chips. The
/// `canvas` seed at its clock (Wed 16 Dec 2026, 3:30 pm); 1 is "Site handover with Karan" (in Work).
final class MacTranscriptRedesignTests: FlowTestCase {
    static let now = "2026-12-16T15:30:00+11:00"

    @MainActor private func launch(route: String = "transcript:1") -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", route: route, now: Self.now,
                                   extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"], extraArguments: ["-newHome"])
        app.waitFor(AX.Transcript.screen, timeout: 20)
        return app
    }

    /// The space is its own button, "Space, Work"; the title block is in the pane.
    @MainActor func testTheSubtitleNamesTheSpace() {
        let app = launch()
        app.waitFor(AX.Transcript.headline)
        app.waitFor(AX.Transcript.subtitle)
        XCTAssertEqual(app.waitFor(AX.Transcript.space).label, "Space, Work")
    }

    /// The space opens a popover with the reason; choosing Personal moves the recording.
    @MainActor func testTheSpacePopoverMovesTheRecording() {
        let app = launch()
        app.waitFor(AX.Transcript.space).click()
        app.waitFor(AX.Space.sheet)
        app.waitFor(AX.Space.sheetReason)
        app.waitFor(AX.Space.sheetItem("personal")).click()
        app.waitForGone(AX.Space.sheet)
        Wait.label(app.element(AX.Transcript.space), equals: "Space, Personal")
    }

    /// The pane's Chat toggle opens the chat panel and closes it again.
    @MainActor func testTheChatToggleOpensThePanel() {
        let app = launch()
        XCTAssertFalse(app.element(AX.Chat.panel).exists, "Closed until asked for")
        app.waitFor(AX.Transcript.chatToggle).click()
        app.waitFor(AX.Chat.panel)
        app.element(AX.Transcript.chatToggle).click()
        app.waitForGone(AX.Chat.panel)
    }

    /// Share ▾ holds Export… (and Share With… where sharing runs).
    @MainActor func testTheShareMenuOffersExport() {
        let app = launch()
        app.waitFor(AX.Transcript.shareMenu).click()
        app.waitFor(AX.Transcript.shareMenuExport)
        app.typeKey(.escape, modifierFlags: [])
    }

    /// A person's chip opens its menu with Play….
    @MainActor func testAPersonsChipHasItsMenu() {
        let app = launch()
        app.waitFor(AX.Transcript.chip(0)).click()
        app.waitFor(AX.Transcript.chipMenu(0, "play"))
        app.typeKey(.escape, modifierFlags: [])
    }
}
