import XCTest

/// The redesigned recording screen and processing card (redesign of 2026-12-16, tranche 2.8; `transcript-redesign.md`
/// "Recording" and "Processing"; boards R-iPhone-Recording and R-iPhone-Processing), on the new root (`-newHome`)
/// with the `canvas` seed at the boards' time. The old root's ids and behaviour stay covered by `RecordingFlowTests`
/// and `ProcessingFlowTests`.
final class RecordingRedesignTests: FlowTestCase {
    @MainActor private func startRecording(script: String = "newVoices") -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", script: script, now: "2026-12-16T15:30:00+11:00",
                                   extraArguments: ["-newHome"])
        app.waitFor(AX.Home.recordKey, timeout: 20).press()
        app.waitFor(AX.Recording.screen)
        return app
    }

    @MainActor func testChipsNoteAndLiveText() {
        let app = startRecording()

        // The chips: the language follows Settings, a new recording has no tags, and this iPhone files nowhere (the
        // canvas seed's Work files the MacBook Pro's recordings only).
        Wait.value(app.waitFor(AX.Recording.languageChip), equals: "Automatic")
        Wait.value(app.waitFor(AX.Recording.tagChip), equals: "+ Tag")
        Wait.value(app.waitFor(AX.Recording.spaceChip), equals: "No space")

        Wait.label(app.waitFor(AX.Recording.note),
                   equals: "Transcribed on this iPhone. Speakers are separated when you stop.")

        // The new root names the live text `recording.liveText`; the old id is not used here.
        Wait.label(app.element(AX.Recording.liveText), contains: "Karan", timeout: 5)
        XCTAssertFalse(app.element(AX.Recording.liveTranscript).exists, "One id per root")

        // The iPhone records the microphone only: no source line and no separate meters.
        XCTAssertFalse(app.element(AX.Recording.source).exists)
        XCTAssertFalse(app.element(AX.Recording.levelMeterMic).exists)
        app.waitFor(AX.Recording.statusCapsule)
        app.waitFor(AX.Recording.moreButton)
    }

    @MainActor func testSpaceChipSetsTheSpaceByHand() {
        let app = startRecording()
        let chip = app.waitFor(AX.Recording.spaceChip)
        Wait.value(chip, equals: "No space")
        chip.press()
        chooseMenuItem(app, app.buttons["Work"].firstMatch)
        Wait.value(chip, equals: "Work")

        // And back to none.
        chip.press()
        chooseMenuItem(app, app.buttons["No Space"].firstMatch)
        Wait.value(chip, equals: "No space")
    }

    @MainActor func testMarkCountAndPause() {
        let app = startRecording()
        XCTAssertFalse(app.element(AX.Recording.markCount).exists, "No count before the first mark")
        app.waitFor(AX.Recording.markButton).press()
        Wait.label(app.waitFor(AX.Recording.markCount), equals: "1 mark")
        app.element(AX.Recording.markButton).press()
        Wait.label(app.element(AX.Recording.markCount), equals: "2 marks")

        let pause = app.element(AX.Recording.pauseButton)
        Wait.label(pause, equals: "Pause recording")
        pause.press()
        Wait.label(pause, equals: "Resume recording")
        Wait.label(app.element(AX.Recording.stopButton), equals: "Stop recording, paused")
        pause.press()
        Wait.label(pause, equals: "Pause recording")
    }

    @MainActor func testMinimiseShowsTheNowCard() {
        let app = startRecording()
        app.waitFor(AX.Recording.minimiseButton).press()
        app.waitForGone(AX.Recording.screen)
        Wait.value(app.waitFor(AX.NowCard.card), equals: "recording")
    }

    @MainActor func testProcessingCardStepsAndCollapse() {
        let app = startRecording(script: "holdAtSeparating")
        Wait.label(app.element(AX.Recording.liveText), contains: "Karan", timeout: 5)
        app.element(AX.Recording.stopButton).press()
        app.waitFor(AX.Transcript.screen, timeout: 15)

        // The card, with the new root's ids: steps by place, the running one "running".
        app.waitFor(AX.Processing.card, timeout: 15)
        XCTAssertFalse(app.element(AX.Processing.panel).exists, "One id per root")
        Wait.value(app.element(AX.Processing.cardStep(0)), equals: "done")
        Wait.value(app.element(AX.Processing.cardStep(1)), equals: "running")
        Wait.value(app.element(AX.Processing.cardStep(2)), equals: "waiting")
        Wait.label(app.element(AX.Processing.stepCounter), equals: "Step 2 of 3")
        Wait.label(app.element(AX.Processing.continueInBackground), equals: "Continue in background")

        // Show transcript now folds it into the pill.
        app.waitFor(AX.Processing.showTranscript).press()
        app.waitForGone(AX.Processing.card)
        app.waitFor(AX.Processing.pill)
        XCTAssertFalse(app.element(AX.Processing.collapsedPill).exists, "One id per root")
    }

    /// Taps a menu item once it has stopped moving (as `RecordingFlowTests`: a menu still opening drops the tap).
    @MainActor private func chooseMenuItem(_ app: XCUIApplication, _ item: XCUIElement,
                                           file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No menu item \(item)", file: file, line: line)
        var last = CGRect.null
        var steady = 0
        Wait.check(item, "the menu item to stop moving", timeout: 5, file: file, line: line) {
            let frame = $0.frame
            steady = frame == last ? steady + 1 : 0
            last = frame
            return steady >= 2
        }
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
}
