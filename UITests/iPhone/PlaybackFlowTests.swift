import XCTest

/// Playing and copying a transcript (redesign §2.3, §4.9, §4.11, §4.12). Mostly recording B (`library`, route
/// `transcript:1`, 0:24): Liam 0:00.5, Karan 0:06.95, Liam 0:14.7, Karan 0:19.75.
final class PlaybackFlowTests: FlowTestCase {
    @MainActor private func launchB() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", route: "transcript:1")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.turn(0))
        return app
    }

    // MARK: The player bar

    @MainActor func testPlayPauseSpeedAndSeek() {
        let app = launchB()
        let play = app.waitFor(AX.Player.playButton)
        let time = app.waitFor(AX.Player.time)
        Wait.label(play, equals: "Play")

        let before = time.label
        play.press()
        Wait.label(play, equals: "Pause")
        Wait.label(time, changesFrom: before, timeout: 2)
        play.press()
        Wait.label(play, equals: "Play")

        let speed = app.waitFor(AX.Transcript.playerSpeed)
        Wait.label(speed, equals: "Speed")
        Wait.value(speed, equals: "1×")
        speed.press()
        Wait.value(speed, equals: "1.5×")

        // The timestamp is still a button of its own: turn 2 starts at 0:15 (rounded to the nearest second).
        app.waitFor(AX.Transcript.turnTimestamp(2)).press()
        // The scrubber's value reads "0:15 of 0:24"; anything from 0:14 to the end means the seek landed.
        Wait.until(app.element(AX.Transcript.playerPosition), "value MATCHES %@", "0:(1[4-9]|2[0-4]) of 0:24", timeout: 5,
                   "Seeking to turn 2 should move the playhead to 0:14 or later")
    }

    // MARK: Tap a turn to play

    /// Tapping anywhere on a turn's text plays from that turn; tapping the playing turn again pauses; tapping another
    /// turn moves there.
    @MainActor func testTappingATurnPlaysFromItAndTappingAgainPauses() {
        let app = launchB()
        let play = app.waitFor(AX.Player.playButton)
        let scrubber = app.waitFor(AX.Transcript.playerPosition)
        Wait.label(play, equals: "Play")

        let turn2 = app.showTurn(2)
        XCTAssertTrue(turn2.label.hasPrefix("Liam, "), "A turn's text names its speaker for VoiceOver: \(turn2.label)")
        turn2.press()
        Wait.label(play, equals: "Pause", timeout: 5)
        Wait.until(scrubber, "value MATCHES %@", "0:(1[4-9]|2[0-4]) of 0:24", timeout: 5,
                   "Tapping turn 2 should play from 0:14 or later")
        Wait.value(turn2, equals: "Now playing", timeout: 5)

        // Turn 2 runs to 0:19.7: a second tap while it plays pauses.
        turn2.press()
        Wait.label(play, equals: "Play", timeout: 5)

        // Another turn plays from its own start.
        app.showTurn(0).press()
        Wait.label(play, equals: "Pause", timeout: 5)
        Wait.until(scrubber, "value MATCHES %@", "0:0[0-6] of 0:24", timeout: 5,
                   "Tapping turn 0 should play from its start")
        Wait.value(app.element(AX.Transcript.turnText(0)), equals: "Now playing", timeout: 5)
        app.element(AX.Transcript.turnText(0)).press()
        Wait.label(play, equals: "Play", timeout: 5)
    }

    // MARK: Follow playback and Back to now

    /// A long transcript (recording C stretched to 5 minutes of long talk, about 60 turns): a tapped turn low on the
    /// screen scrolls up to the reading line as it plays; a manual scroll away shows "Back to now", which brings the
    /// playing turn back and goes.
    @MainActor func testFollowsPlaybackAndBackToNowReturnsToThePlayingTurn() {
        // Summaries off: with them on, the fake model summarises the seeded recordings at launch, and the summary card
        // arriving in the header pushed the chosen turn down under the player between choosing it and the tap (G4
        // reruns: "turn 4 has no hit point"). The header's layout is not what this test is about.
        let app = UITestApp.launch(seed: "library", route: "transcript:2",
                                   extraEnvironment: ["TRANSCRIBE_STRETCH": "5", "TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.turn(0))
        let play = app.waitFor(AX.Player.playButton)
        let window = app.windows.firstMatch
        XCTAssertFalse(app.element(AX.Transcript.backToNow).exists, "No Back to now before playback")

        // The lowest turn whose text is on screen, below the middle of the window and clear of the player (text that
        // runs under the player's hard bottom edge is obscured, and a tap there lands on the bar's band, not the turn).
        // Chosen again until it holds still for half a second, so a late layout change never moves it under the bar.
        app.waitFor(AX.Transcript.player)
        func lowestTurn() -> Int? {
            let playerTop = app.element(AX.Transcript.player).frame.minY
            return (1...12).last { i in
                let text = app.element(AX.Transcript.turnText(i))
                return text.exists && text.isHittable && text.frame.minY > window.frame.height * 0.5
                    && text.frame.maxY < playerTop
            }
        }
        var low: Int?
        for _ in 0..<6 {
            guard let found = lowestTurn() else { break }
            let before = app.element(AX.Transcript.turnText(found)).frame
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let text = app.element(AX.Transcript.turnText(found))
            if text.frame == before, text.isHittable { low = found; break }
        }
        guard let low else { return XCTFail("No turn on the lower half of the screen") }
        let lowText = app.element(AX.Transcript.turnText(low))
        lowText.press()
        Wait.label(play, equals: "Pause", timeout: 5)
        // Following playback scrolls the playing turn up to about 30% of the window.
        Wait.check(lowText, "turn \(low) scrolled up to the reading line", timeout: 5) {
            $0.frame.minY < window.frame.height * 0.45
        }
        XCTAssertFalse(app.element(AX.Transcript.backToNow).exists, "Following needs no Back to now")

        // Scroll away by hand while it plays: Back to now appears.
        app.swipeUp()
        app.swipeUp()
        let backToNow = app.waitFor(AX.Transcript.backToNow, timeout: 5)
        Wait.label(backToNow, contains: "Back to now")
        XCTAssertFalse(app.element(AX.Transcript.turnText(low)).isHittable, "The playing turn was scrolled away")

        backToNow.press()
        app.waitForGone(AX.Transcript.backToNow, timeout: 5)
        let playing = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'transcript.turn.' AND identifier ENDSWITH '.text' AND value == 'Now playing'"))
            .firstMatch
        Wait.check(playing, "the playing turn back on screen", timeout: 5) {
            $0.isHittable && $0.frame.minY < window.frame.height * 0.6
        }
        Wait.label(play, equals: "Pause")
    }

    /// A seek lands on screen even while paused: a tap on the scrubber 80% along brings the turn at that time into
    /// view (it used to scroll back to the turn from before the seek, or not at all while paused).
    @MainActor func testSeekingWhilePausedScrollsToTheNewPosition() {
        let app = UITestApp.launch(seed: "library", route: "transcript:2",
                                   extraEnvironment: ["TRANSCRIBE_STRETCH": "5"])
        app.waitFor(AX.Transcript.screen, timeout: 20)
        let first = app.waitFor(AX.Transcript.turnText(0))
        let play = app.waitFor(AX.Player.playButton)
        Wait.label(play, equals: "Play")
        let window = app.windows.firstMatch

        let scrubber = app.waitFor(AX.Transcript.playerPosition)
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        Wait.until(scrubber, "value MATCHES %@", "^[34]:[0-9]{2} of .*", timeout: 5,
                   "The tap should seek about 80% into the recording")
        Wait.label(play, equals: "Play")
        let playing = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'transcript.turn.' AND identifier ENDSWITH '.text' AND value == 'Now playing'"))
            .firstMatch
        Wait.check(playing, "the turn at the new position on screen, paused", timeout: 5) {
            $0.isHittable && $0.frame.minY < window.frame.height * 0.7
        }
        XCTAssertFalse(first.isHittable, "The transcript scrolled away from the start")
    }

    // MARK: Copy

    /// The Copy control at the top right copies with speakers and times, with no setting to read.
    @MainActor func testCopyPutsSpeakersAndTimesOnThePasteboard() {
        let app = launchB()
        let copy = app.waitFor(AX.Transcript.copyButton)
        XCTAssertGreaterThan(copy.frame.minX, app.windows.firstMatch.frame.width * 0.6, "Copy sits at the top right")
        XCTAssertLessThan(copy.frame.maxY, app.element(AX.Transcript.turn(0)).frame.minY, "Copy sits above the text")
        copy.press()
        Wait.label(app.element(AX.Transcript.copiedToast), contains: "Copied with speakers and times", timeout: 5)

        let text = Self.pasteboard(app)
        XCTAssertTrue(text.hasPrefix("Liam · 0:01 Hey, Karan."), "Copy starts with the speaker and time: \(text)")
        for header in ["Karan · 0:07 Uh yes", "Liam · 0:15 Awesome.", "Karan · 0:20 Oh yeah"] {
            XCTAssertTrue(text.contains(header), "“\(header)” missing from the copy: \(text)")
        }
    }

    /// The Copy menu's "Copy text only" leaves the speakers and times out; Share… is beside it.
    @MainActor func testCopyTextOnlyLeavesSpeakersAndTimesOut() {
        let app = launchB()
        app.waitFor(AX.Transcript.copyButton).press(forDuration: 1.0)
        Wait.label(app.waitFor(AX.Transcript.CopyMenu.withSpeakers, timeout: 5), contains: "Copy with speakers and times")
        app.waitFor(AX.Transcript.Menu.shareText)
        app.waitFor(AX.Transcript.CopyMenu.textOnly).press()
        Wait.label(app.element(AX.Transcript.copiedToast), contains: "Copied as text", timeout: 5)

        let text = Self.pasteboard(app)
        XCTAssertTrue(text.hasPrefix("Hey, Karan."), "Text only starts with the words: \(text)")
        XCTAssertTrue(text.contains("Awesome. Alright"), text)
        XCTAssertFalse(text.contains("Liam"), "No speaker names in text only: \(text)")
        XCTAssertFalse(text.contains("Karan ·"), "No speaker names in text only: \(text)")
        XCTAssertFalse(text.contains("0:0"), "No times in text only: \(text)")
    }

    /// A turn's context menu copies that turn with its speaker and time, and does not play it.
    @MainActor func testCopyTurnFromTheTurnMenu() {
        let app = launchB()
        app.openTurnMenu(2, choose: AX.Transcript.TurnMenu.copy(2))
        Wait.label(app.element(AX.Transcript.copiedToast), equals: "Copied", timeout: 5)
        Wait.label(app.element(AX.Player.playButton), equals: "Play")
        XCTAssertEqual(Self.pasteboard(app), "Liam · 0:15 Awesome. Alright, I think that'll do. Thanks.")
    }

    // MARK: Helpers

    /// What the pasteboard holds, pasted into the transcript's own Find field (⋯ → Find in transcript), which is closed
    /// again afterwards.
    @MainActor static func pasteboard(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> String {
        app.waitFor(AX.Transcript.moreButton, file: file, line: line).press()
        app.waitFor(AX.Transcript.searchButton, timeout: 5, file: file, line: line).press()
        let text = app.pastedText(into: app.waitFor(AX.Transcript.searchField, file: file, line: line), file: file, line: line)
        app.waitFor(AX.Transcript.searchClose, file: file, line: line).press()
        app.waitForGone(AX.Transcript.searchField, file: file, line: line)
        return text
    }
}
