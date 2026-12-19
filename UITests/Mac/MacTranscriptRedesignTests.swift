import XCTest

/// The Mac transcript pane of the redesign of 2026-12-16 (`transcript-redesign.md`, tranche 2.6), new home only: the
/// subtitle with the source and space, the space popover, the Share menu, and since the glass build of 2026-12-19
/// (`transcript-redesign.md` "Glass build") the inspector: its Chat tab (`transcript.chatToggle`, the old Chat
/// toggle's id) and the people chips on its Info tab. The
/// `canvas` seed at its clock (Wed 16 Dec 2026, 3:30 pm); 1 is "Site handover with Karan" (in Work). Updated for the
/// glass build without a compiler; not run.
final class MacTranscriptRedesignTests: FlowTestCase {
    static let now = "2026-12-16T15:30:00+11:00"

    @MainActor private func launch(route: String = "transcript:1") -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", route: route, now: Self.now,
                                   extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"])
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

    /// The inspector's Chat tab shows the chat panel; another tab takes its place, and the toolbar's inspector toggle
    /// closes the inspector.
    @MainActor func testTheChatToggleOpensThePanel() {
        let app = launch()
        XCTAssertFalse(app.element(AX.Chat.panel).exists, "Closed until asked for")
        app.waitFor(AX.Transcript.chatToggle).click()
        app.waitFor(AX.Chat.panel)
        app.waitFor(AX.Inspector.tab("info")).click()
        app.waitForGone(AX.Chat.panel)

        app.element(AX.Transcript.chatToggle).click()
        app.waitFor(AX.Chat.panel)
        app.waitFor(AX.Inspector.toggle).click()
        app.waitForGone(AX.Chat.panel)
        app.waitForGone(AX.Inspector.tab("info"))
    }

    /// Share ▾ holds Export… (and Share With… where sharing runs).
    @MainActor func testTheShareMenuOffersExport() {
        let app = launch()
        app.waitFor(AX.Transcript.shareMenu).click()
        app.waitFor(AX.Transcript.shareMenuExport)
        app.typeKey(.escape, modifierFlags: [])
    }

    /// A person's chip (on the inspector's Info tab) opens its menu with Play….
    @MainActor func testAPersonsChipHasItsMenu() {
        let app = launch()
        app.showTranscriptInfo()
        app.waitFor(AX.Transcript.chip(0)).click()
        app.waitFor(AX.Transcript.chipMenu(0, "play"))
        app.typeKey(.escape, modifierFlags: [])
    }
}
