import XCTest

/// The processing layout (redesign §2.3.4; the processing card of 2026-12-16, `transcript-redesign.md` "Processing"):
/// `processingHeld` seed with the `holdAtSeparating` script — separation reports 60% and then waits, with the
/// transcript's paragraphs already there. The card's steps are by place (0 transcribing, 1 separating, 2 matching).
final class ProcessingFlowTests: FlowTestCase {
    @MainActor private func launchHeld() -> XCUIApplication {
        let app = UITestApp.launch(seed: "processingHeld", script: "holdAtSeparating", route: "transcript:latest")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Processing.card)
        return app
    }

    @MainActor func testPanelStepsAndCounter() {
        let app = launchHeld()
        Wait.value(app.element(AX.Processing.cardStep(0)), equals: "done")
        Wait.value(app.element(AX.Processing.cardStep(1)), equals: "running")
        Wait.value(app.element(AX.Processing.cardStep(2)), equals: "waiting")
        Wait.label(app.element(AX.Processing.stepCounter), equals: "Step 2 of 3")
        // The transcript is readable while speakers are pending, and the tags line is there already.
        XCTAssertTrue(app.element(AX.Transcript.speakersPendingPill).exists)
        XCTAssertTrue(app.element(AX.Transcript.tags).exists, "Tags can be added while it processes")
        XCTAssertFalse(app.element(AX.Transcript.speakers).exists, "No speakers line until separation finishes")
    }

    @MainActor func testShowTranscriptNowCollapsesThePanel() {
        let app = launchHeld()
        app.waitFor(AX.Processing.showTranscript).press()
        app.waitForGone(AX.Processing.card)
        app.waitFor(AX.Processing.pill)
        app.waitFor(AX.Transcript.speakersPendingPill)
    }

    @MainActor func testContinueInBackgroundReturnsToLibrary() {
        let app = launchHeld()
        app.waitFor(AX.Processing.continueInBackground).press()
        app.waitFor(AX.Home.screen)
        let status = app.waitFor(AX.Home.rowStatus(0))
        Wait.value(status, equals: "processing")
        Wait.label(status, contains: "Separating")
    }

    /// Copy works before the speakers are known: the times without speakers ("0:01\n…" blocks), and the Copy menu
    /// has only "Copy with times" and "Copy text only". The pasteboard is read by pasting into the Search tab's field
    /// (this layout has no Find).
    @MainActor func testCopyInTheProcessingLayout() {
        let app = launchHeld()
        app.waitFor(AX.Transcript.copyButton).press()
        Wait.label(app.element(AX.Transcript.copiedToast), contains: "Copied with times", timeout: 5)

        app.goBack()
        app.waitFor(AX.Home.screen)
        app.portAOpenSearch()
        let text = app.pastedText(into: app.waitFor(AX.Search.bottomField))
        XCTAssertTrue(text.hasPrefix("0:01 "), "Times first, no speaker: \(text)")
        XCTAssertFalse(text.contains("Speaker"), "No speakers before separation: \(text)")
        XCTAssertFalse(text.contains(" · "), "No “name · time” headers: \(text)")
    }

    /// The Copy menu while processing: "Copy with times" and "Copy text only", no Share…; text only leaves the times
    /// out.
    @MainActor func testCopyTextOnlyInTheProcessingLayout() {
        let app = launchHeld()
        app.waitFor(AX.Transcript.copyButton).press(forDuration: 1.0)
        Wait.label(app.waitFor(AX.Transcript.CopyMenu.withSpeakers, timeout: 5), equals: "Copy with times")
        XCTAssertFalse(app.element(AX.Transcript.Menu.shareText).exists, "No Share… while processing")
        app.waitFor(AX.Transcript.CopyMenu.textOnly).press()
        Wait.label(app.element(AX.Transcript.copiedToast), contains: "Copied as text", timeout: 5)

        app.goBack()
        app.waitFor(AX.Home.screen)
        app.portAOpenSearch()
        let plain = app.pastedText(into: app.waitFor(AX.Search.bottomField))
        XCTAssertFalse(plain.hasPrefix("0:"), "No times in text only: \(plain)")
        XCTAssertFalse(plain.contains("0:0"), "No times in text only: \(plain)")
    }

    /// The processing layout's ⋯ has Rename…, Tags… and Delete (no Favourite: removed in round 2), and none of the
    /// ready layout's items that need speakers or the finished text.
    @MainActor func testMoreMenuWhileProcessing() {
        let app = launchHeld()
        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.rename, timeout: 5)
        app.waitFor(AX.Transcript.Menu.tags)
        app.waitFor(AX.Transcript.Menu.delete)
        XCTAssertFalse(app.element(RetiredAX.menuFavourite).exists, "No Favourite in ⋯")
        XCTAssertFalse(app.element(AX.Transcript.nameSpeakersButton).exists, "No Name speakers… before separation")
        XCTAssertFalse(app.element(AX.Transcript.searchButton).exists)

        app.element(AX.Transcript.Menu.tags).press()
        app.waitFor(AX.Tags.sheet)
        let field = app.waitFor(AX.Tags.field)
        field.press()
        field.typeText("Pending")
        app.waitFor(AX.Tags.create).press()
        Wait.label(app.waitFor(AX.Tags.option(0)), contains: "Pending")
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)
        Wait.label(app.waitFor(AX.Transcript.tag(0)), equals: "Tag, Pending")
        app.waitFor(AX.Processing.card)
    }
}
