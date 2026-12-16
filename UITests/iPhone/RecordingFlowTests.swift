import XCTest

/// The recording screen (redesign §2.2; the redesign of 2026-12-16's root) and the hand-off to the transcript: `empty`
/// seed with the `newVoices` script (conversation B, two new voices). The record key is in the middle of the tab bar;
/// a minimised recording shows as the home's red Now card, and the key then reads "Show recording".
final class RecordingFlowTests: FlowTestCase {
    @MainActor private func startRecording(script: String = "newVoices") -> XCUIApplication {
        let app = UITestApp.launch(seed: "empty", script: script)
        app.portAStartRecording()
        return app
    }

    @MainActor func testRecordPauseMarkMinimiseStop() {
        let app = startRecording()

        // Live text (display-only) runs at 10× under `instant`.
        Wait.label(app.element(AX.Recording.liveText), contains: "Karan", timeout: 5)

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

        // Minimised while paused: the home's Now card says so, and the record key shows the recording.
        app.element(AX.Recording.minimiseButton).press()
        app.waitFor(AX.Home.screen)
        Wait.value(app.waitFor(AX.NowCard.card), equals: "recording")
        let card = app.waitFor(AX.NowCard.open)
        Wait.label(card, contains: "Recording paused")
        let key = app.element(AX.Home.recordKey)
        Wait.label(key, equals: "Show recording")
        card.press()
        app.waitFor(AX.Recording.screen)

        pause.press()
        Wait.label(pause, equals: "Pause recording")
        Wait.label(stop, equals: "Stop recording")

        app.element(AX.Recording.markButton).press()
        app.waitFor(AX.Recording.markToast, timeout: 5)

        // Minimised while recording: the card reads the elapsed time, and the record key shows the recording again.
        app.element(AX.Recording.minimiseButton).press()
        let live = app.waitFor(AX.NowCard.open)
        Wait.label(live, contains: "Recording, ")
        XCTAssertFalse(live.label.contains("paused"), "The card is live again: \(live.label)")
        Wait.label(key, equals: "Show recording")
        key.press()
        app.waitFor(AX.Recording.screen)

        app.element(AX.Recording.stopButton).press()
        app.waitFor(AX.Transcript.screen)

        // Processing finished: two unnamed speakers, and nothing nags about naming them.
        app.waitFor(AX.Transcript.speakers, timeout: 15)
        app.portAWaitChip(0, unnamed: "Speaker 1")
        app.portAWaitChip(1, unnamed: "Speaker 2")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(0)).textValue, "Speaker 1")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Speaker 2")
        XCTAssertFalse(app.element(RetiredAX.newVoicesBanner).exists, "No “2 new voices” banner")
        XCTAssertFalse(app.element(RetiredAX.recognisedBanner).exists)
        XCTAssertFalse(app.element(AX.Transcript.askBanner).exists)

        // Back on the home the key starts recordings again, the card is gone, and the row reads finished.
        app.goBack()
        app.waitFor(AX.Home.screen)
        Wait.label(app.waitFor(AX.Home.recordKey), equals: "Start recording")
        app.waitForGone(AX.NowCard.card)
        app.portAWaitForFinished(row: 0)
        app.assertCount(1, of: AX.Home.row)
    }

    /// A long recording: the live transcript keeps to the room above the controls and shows the newest words.
    @MainActor func testLongLiveTextStaysAboveTheControls() {
        let app = startRecording(script: "longTalk")

        // The 90 s script plays at 10× under `instant`. The words start at once: there is no title to make way.
        let card = app.element(AX.Recording.liveText)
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
        app.waitFor(AX.Home.recordKey, timeout: 20).press()
        app.waitFor(AX.Library.MicDenied.sheet)
        XCTAssertTrue(app.element(AX.Library.MicDenied.openSettings).exists)
        XCTAssertTrue(app.element(AX.Library.MicDenied.importInstead).exists)
        XCTAssertFalse(app.element(AX.Library.MicDenied.macAudioOnly).exists, "Mac audio is the Mac's")
        app.element(AX.Library.MicDenied.close).press()
        app.waitForGone(AX.Library.MicDenied.sheet)
        XCTAssertFalse(app.element(AX.Recording.screen).exists)
    }

    // MARK: The ⋯ menu

    /// ⋯ → Tags… tags the recording while it records (it reaches the transcript and the home's row), and ⋯ →
    /// Language sets this recording's language, which is also the new default in Settings → Recording.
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
        app.waitFor(AX.Home.screen)
        Wait.label(app.waitFor(AX.Home.rowStatus(0)), contains: "tagged Client X")
        app.portAOpenSettingsPage("recording")
        let language = app.scrollTo(AX.Settings.languageRow)
        Wait.check(language, "the Language row reading French") {
            $0.label.contains("French") || ($0.value as? String ?? "").contains("French")
        }
    }

    /// ⋯ → Discard recording… asks first: Keep recording carries on; Discard deletes it and returns to the home.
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
        app.waitFor(AX.Home.screen)
        app.waitFor(AX.Home.empty)
        Wait.label(app.waitFor(AX.Home.recordKey), equals: "Start recording")
        XCTAssertFalse(app.element(AX.NowCard.card).exists, "Nothing is recording")
        XCTAssertFalse(app.element(AX.Home.row(0)).exists, "The discarded recording is gone")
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
