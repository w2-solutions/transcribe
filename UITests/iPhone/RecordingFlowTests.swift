import XCTest

/// The recording screen (redesign §2.2) and the hand-off to the transcript: `empty` seed with the `newVoices` script
/// (conversation B, two new voices).
final class RecordingFlowTests: FlowTestCase {
    @MainActor private func startRecording(script: String = "newVoices") -> XCUIApplication {
        let app = UITestApp.launch(seed: "empty", script: script)
        app.waitFor(AX.Library.recordButton, timeout: 20).press()
        app.waitFor(AX.Recording.screen)
        return app
    }

    @MainActor func testRecordPauseMarkMinimiseStop() {
        let app = startRecording()

        // Live text (display-only) runs at 10× under `instant`.
        Wait.label(app.element(AX.Recording.liveTranscript), contains: "Karan", timeout: 5)

        // The iPhone records the microphone only: no source line, no separate level meter (the key's bars are the
        // meter), no Mac audio notes. No title or date either: the words start under the top row.
        XCTAssertFalse(app.element(AX.Recording.source).exists, "No source line on the iPhone")
        XCTAssertFalse(app.element(AX.Recording.levelMeter).exists, "The key's bars are the meter on the iPhone")
        XCTAssertFalse(app.element(AX.Recording.levelMeterMic).exists)
        XCTAssertFalse(app.element(AX.Recording.levelMeterMacAudio).exists)
        XCTAssertFalse(app.element(AX.Recording.headphonesHint).exists)
        XCTAssertFalse(app.element(RetiredAX.recordingTitle).exists, "No “New recording” title")
        XCTAssertFalse(app.element(RetiredAX.recordingDate).exists, "No long date")
        app.waitFor(AX.Recording.statusCapsule)
        app.waitFor(AX.Recording.moreButton)

        let elapsed = app.waitFor(AX.Recording.elapsed)
        let start = elapsed.label
        Wait.label(elapsed, changesFrom: start, timeout: 5)

        // The record key is the stop button, and says when the recording is paused.
        let stop = app.element(AX.Recording.stopButton)
        Wait.label(stop, equals: "Stop recording")
        let pause = app.element(AX.Recording.pauseButton)
        Wait.label(pause, equals: "Pause recording")
        pause.press()
        Wait.label(pause, equals: "Resume recording")
        Wait.label(stop, equals: "Stop recording, paused")

        // Minimised while paused: the record key becomes the live strip, which says so.
        app.element(AX.Recording.minimiseButton).press()
        app.waitFor(AX.Library.screen)
        let strip = app.waitFor(AX.Library.recordingPill)
        Wait.label(strip, contains: "Recording paused")
        Wait.label(strip, contains: "Show recording")
        XCTAssertFalse(app.element(AX.Library.recordButton).exists, "The key gives way to the live strip")
        strip.press()
        app.waitFor(AX.Recording.screen)

        pause.press()
        Wait.label(pause, equals: "Pause recording")
        Wait.label(stop, equals: "Stop recording")

        app.element(AX.Recording.markButton).press()
        app.waitFor(AX.Recording.markToast, timeout: 5)

        // Minimised while recording: the strip reads the elapsed time and shows the recording again.
        app.element(AX.Recording.minimiseButton).press()
        let live = app.waitFor(AX.Library.recordingPill)
        Wait.label(live, contains: "Recording, ")
        Wait.label(live, contains: "Show recording")
        XCTAssertFalse(live.label.contains("paused"), "The strip is live again: \(live.label)")
        XCTAssertFalse(app.element(AX.Library.recordButton).exists)
        live.press()
        app.waitFor(AX.Recording.screen)

        app.element(AX.Recording.stopButton).press()
        app.waitFor(AX.Transcript.screen)

        // Processing finished: two unnamed speakers, and nothing nags about naming them.
        app.waitFor(AX.Transcript.speakers, timeout: 15)
        Wait.label(app.waitFor(AX.Transcript.speaker(1)), equals: "Speaker 1")
        Wait.label(app.waitFor(AX.Transcript.speaker(2)), equals: "Speaker 2")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(0)).textValue, "Speaker 1")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Speaker 2")
        XCTAssertFalse(app.element(RetiredAX.newVoicesBanner).exists, "No “2 new voices” banner")
        XCTAssertFalse(app.element(RetiredAX.recognisedBanner).exists)
        XCTAssertFalse(app.element(AX.Transcript.askBanner).exists)

        // Back in the Library the key is back in the dock, and the row reads finished.
        app.goBack()
        app.waitFor(AX.Library.screen)
        app.waitFor(AX.Library.recordButton)
        app.waitForGone(AX.Library.recordingPill)
        app.waitForFinished(card: 0)
        app.assertCount(1, of: AX.Library.card)
    }

    /// A long recording: the live transcript keeps to the room above the controls and shows the newest words.
    @MainActor func testLongLiveTextStaysAboveTheControls() {
        let app = startRecording(script: "longTalk")

        // The 90 s script plays at 10× under `instant`. The words start at once: there is no title to make way.
        let card = app.element(AX.Recording.liveTranscript)
        Wait.label(card, contains: "review meeting to Thursday?", timeout: 20)
        XCTAssertFalse(app.element(RetiredAX.recordingTitle).exists, "No title on the recording screen")

        let stop = app.element(AX.Recording.stopButton)
        let pause = app.element(AX.Recording.pauseButton)
        XCTAssertLessThanOrEqual(card.frame.maxY, stop.frame.minY, "The live transcript runs under the stop button")
        XCTAssertLessThanOrEqual(card.frame.maxY, pause.frame.minY, "The live transcript runs under the pause button")
        XCTAssertGreaterThan(card.frame.height, 300, "The live transcript did not grow to use the screen")
        XCTAssertTrue(stop.isHittable)

        stop.press()
        app.waitFor(AX.Transcript.screen)
    }

    @MainActor func testMicDeniedShowsSheet() {
        let app = UITestApp.launch(seed: "empty", mic: "denied")
        app.waitFor(AX.Library.recordButton, timeout: 20).press()
        app.waitFor(AX.Library.MicDenied.sheet)
        XCTAssertTrue(app.element(AX.Library.MicDenied.openSettings).exists)
        XCTAssertTrue(app.element(AX.Library.MicDenied.importInstead).exists)
        XCTAssertFalse(app.element(AX.Library.MicDenied.macAudioOnly).exists, "Mac audio is the Mac's")
        app.element(AX.Library.MicDenied.close).press()
        app.waitForGone(AX.Library.MicDenied.sheet)
        XCTAssertFalse(app.element(AX.Recording.screen).exists)
    }

    // MARK: The ⋯ menu

    /// ⋯ → Tags… tags the recording while it records (it reaches the transcript and the Library row), and ⋯ →
    /// Language sets this recording's language, which is also the new default in Settings.
    @MainActor func testMoreMenuTagsAndLanguage() {
        let app = startRecording()
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.label, timeout: 5)

        app.waitFor(AX.Recording.moreButton).press()
        chooseMenuItem(app, app.element(AX.Recording.Menu.tags))
        app.waitFor(AX.Tags.sheet)
        let field = app.waitFor(AX.Tags.field)
        field.press()
        field.typeText("Client X")
        Wait.label(app.waitFor(AX.Tags.create), contains: "Client X")
        app.element(AX.Tags.create).press()
        // Created and applied at once; the field clears for the next one.
        Wait.label(app.waitFor(AX.Tags.option(0)), contains: "Client X")
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)
        app.waitFor(AX.Recording.screen)

        app.element(AX.Recording.moreButton).press()
        chooseMenuItem(app, app.element(AX.Recording.Menu.language))
        chooseMenuItem(app, app.buttons["French"].firstMatch)
        app.waitFor(AX.Recording.screen)

        app.element(AX.Recording.stopButton).press()
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.speakers, timeout: 15)
        Wait.label(app.waitFor(AX.Transcript.tag(0)), equals: "Tag, Client X")

        app.goBack()
        app.waitFor(AX.Library.screen)
        app.waitFor(AX.Library.cardTag(0, 0))
        app.openSettings()
        let language = app.scrollTo(AX.Settings.languageRow)
        Wait.check(language, "the Language row reading French") {
            $0.label.contains("French") || ($0.value as? String ?? "").contains("French")
        }
    }

    /// ⋯ → Discard recording… asks first: Keep recording carries on; Discard deletes it and returns to the Library.
    @MainActor func testDiscardAsksFirstAndReturnsToAnEmptyLibrary() {
        let app = startRecording()
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.label, timeout: 5)

        app.waitFor(AX.Recording.moreButton).press()
        chooseMenuItem(app, app.element(AX.Recording.Menu.discard))
        let alert = app.alerts["Discard this recording?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "No discard confirmation")
        XCTAssertTrue(alert.staticTexts["The audio and text so far are deleted. This can't be undone."].exists)
        alert.buttons["Keep recording"].press()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        app.waitFor(AX.Recording.screen)
        let kept = elapsed.label
        Wait.label(elapsed, changesFrom: kept, timeout: 5)

        app.element(AX.Recording.moreButton).press()
        chooseMenuItem(app, app.element(AX.Recording.Menu.discard))
        app.waitFor(AX.Recording.discardConfirm).press()
        app.waitForGone(AX.Recording.screen)
        app.waitFor(AX.Library.screen)
        app.waitFor(AX.Library.emptyState)
        app.waitFor(AX.Library.recordButton)
        XCTAssertFalse(app.element(AX.Library.recordingPill).exists, "Nothing is recording")
        XCTAssertFalse(app.element(AX.Library.card(0)).exists, "The discarded recording is gone")
    }

    // MARK: Helpers

    /// Chooses an item of the recording screen's ⋯ menu. XCUITest finds the items over the full-screen cover but
    /// reports them as not hittable on iOS 27, so this waits for the menu to finish opening (the item's frame stops
    /// moving; a tap during the open animation is dropped) and taps the middle of the item.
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
