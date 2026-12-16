import XCTest

/// The transcript of the redesign of 2026-12-16 (`transcript-redesign.md`, tranche 2.6), new home only: the subtitle
/// with its space, the space sheet, the people chips and their menus, Discard Voice…, the ask field. The `canvas` seed at
/// its clock (Wed 16 Dec 2026, 3:30 pm): newest first, 1 is "Site handover with Karan" (yesterday 4:10 pm, 42:10, in
/// Work, Karan and Liam), 2 is "Weekly sync" (an unnamed Speaker 4).
final class TranscriptRedesignTests: FlowTestCase {
    static let now = "2026-12-16T15:30:00+11:00"

    @MainActor private func launch(route: String = "transcript:1") -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", route: route, now: Self.now,
                                   extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"], extraArguments: ["-newHome"])
        app.waitFor(AX.Transcript.screen, timeout: 20)
        return app
    }

    /// "Yesterday · 4:10 pm · 42 min · Work", the space a button of its own.
    @MainActor func testSubtitleNamesTheDayTimeLengthAndSpace() {
        let app = launch()
        let subtitle = app.waitFor(AX.Transcript.subtitle)
        Wait.label(subtitle, contains: "Yesterday · 4:10 pm · 42 min")
        Wait.label(app.waitFor(AX.Transcript.space), equals: "Space, Work")
        XCTAssertTrue(app.element(AX.Transcript.headline).exists)
    }

    /// The space opens the sheet with its reason; choosing another space moves the recording there by hand.
    @MainActor func testTheSpaceSheetMovesTheRecording() {
        let app = launch()
        app.waitFor(AX.Transcript.space).tap()
        app.waitFor(AX.Space.sheet)
        let reason = app.waitFor(AX.Space.sheetReason)
        XCTAssertFalse(reason.label.isEmpty, "The sheet says why the recording is where it is")
        app.waitFor(AX.Space.sheetNone)
        app.waitFor(AX.Space.sheetItem("personal")).tap()
        app.waitForGone(AX.Space.sheet)
        Wait.label(app.element(AX.Transcript.space), equals: "Space, Personal")

        // Chosen by hand now: the reason says so.
        app.element(AX.Transcript.space).tap()
        Wait.label(app.waitFor(AX.Space.sheetReason), contains: "Personal")
    }

    /// A person's chip is named or recognised, and its menu offers Rename…, This isn't…, Play… and Open….
    @MainActor func testAPersonsChipHasItsMenu() {
        let app = launch()
        let chip = app.waitFor(AX.Transcript.chip(0))
        Wait.value(chip, in: ["named", "autoLabelled"])
        chip.tap()
        app.waitFor(AX.Transcript.chipMenu(0, "rename"))
        app.waitFor(AX.Transcript.chipMenu(0, "notThem"))
        app.waitFor(AX.Transcript.chipMenu(0, "play"))
        XCTAssertFalse(app.element(AX.Transcript.chipMenu(0, "discard")).exists, "Only an unnamed voice is discarded")
    }

    /// An unnamed voice is discarded after a confirmation; it then stops looking like it needs a name.
    @MainActor func testDiscardingAnUnnamedVoice() {
        let app = launch(route: "transcript:2")
        app.waitFor(AX.Transcript.chip(0))
        guard let i = (0..<6).first(where: { (app.element(AX.Transcript.chip($0)).value as? String) == "unnamed" }) else {
            XCTFail("Weekly sync has an unnamed voice")
            return
        }
        app.element(AX.Transcript.chip(i)).tap()
        app.waitFor(AX.Transcript.chipMenu(i, "discard")).tap()
        app.waitFor(AX.Transcript.discardConfirm).tap()
        Wait.value(app.element(AX.Transcript.chip(i)), equals: "discarded")
    }

    /// "Ask about this conversation" opens the chat sheet.
    @MainActor func testTheAskFieldOpensTheChat() {
        let app = launch()
        app.waitFor(AX.Transcript.askField).tap()
        app.waitFor(AX.Chat.field)
    }
}
