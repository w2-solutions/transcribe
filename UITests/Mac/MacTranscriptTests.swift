import XCTest

/// The Mac transcript (redesign §2.3, §3.1, §4.9, §4.12): clicking anywhere on a turn plays from it and clicking the
/// playing turn again pauses; Space then plays and pauses; the timestamp still seeks; the window is named after the
/// transcript; and the text follows playback, with "Back to now" after scrolling away. Recording B (`library`, route
/// `transcript:1`, 0:24): Liam 0:00.5, Karan 0:06.95, Liam 0:14.7, Karan 0:19.75.
final class MacTranscriptTests: FlowTestCase {
    /// `summaries` off: an untitled recording then shows its date, not an automatic title made at launch (F2).
    @MainActor private func launchB(summaries: Bool = true) -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", route: "transcript:1",
                                   extraEnvironment: summaries ? [:] : ["TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.turn(0))
        return app
    }

    /// Clicking a turn's time plays from that turn; clicking it again while it plays pauses; another turn moves there.
    /// (Glass build: the words are selectable, so one click on them selects nothing and plays nothing.)
    @MainActor func testClickingATurnPlaysFromItAndClickingAgainPauses() {
        let app = launchB()
        let play = app.waitFor(AX.Player.playButton)
        let scrubber = app.waitFor(AX.Transcript.playerPosition)
        Wait.label(play, equals: "Play")

        let turn2 = app.waitFor(AX.Transcript.turnText(2))
        XCTAssertTrue(turn2.label.hasPrefix("Liam, "), "A turn's text names its speaker for VoiceOver: \(turn2.label)")
        turn2.click()
        Wait.label(play, equals: "Play")
        let time2 = app.waitFor(AX.Transcript.turnTimestamp(2))
        time2.click()
        Wait.label(play, equals: "Pause", timeout: 5)
        Wait.until(scrubber, "value MATCHES %@", "0:(1[4-9]|2[0-4]) of 0:24", timeout: 5,
                   "Clicking turn 2 should play from 0:14 or later")
        Wait.value(turn2, equals: "Now playing", timeout: 5)

        // Turn 2 runs to 0:19.7: a second click while it plays pauses.
        time2.click()
        Wait.label(play, equals: "Play", timeout: 5)

        // Turn 0 plays from the start.
        app.element(AX.Transcript.turnTimestamp(0)).click()
        Wait.label(play, equals: "Pause", timeout: 5)
        Wait.until(scrubber, "value MATCHES %@", "0:0[0-6] of 0:24", timeout: 5, "Clicking turn 0 should play from the start")
        play.click()
        Wait.label(play, equals: "Play", timeout: 5)
    }

    /// After a click on a turn the transcript has keyboard focus, so Space pauses and plays again; Space typed into a
    /// field (Find in Transcript) is text, never Play.
    @MainActor func testSpacePlaysAndPausesAfterClickingATurn() {
        let app = launchB()
        let play = app.waitFor(AX.Player.playButton)
        app.waitFor(AX.Transcript.turnTimestamp(1)).click()
        Wait.label(play, equals: "Pause", timeout: 5)
        app.typeKey(" ", modifierFlags: [])
        Wait.label(play, equals: "Play", timeout: 5)
        app.typeKey(" ", modifierFlags: [])
        Wait.label(play, equals: "Pause", timeout: 5)
        app.typeKey(" ", modifierFlags: [])
        Wait.label(play, equals: "Play", timeout: 5)

        // Find in Transcript (⋯): a space in its field stays in the field.
        app.chooseFromPlainMenu(AX.Transcript.moreButton, item: "Find in Transcript", id: AX.Transcript.searchButton)
        let field = app.waitFor(AX.Transcript.searchField)
        field.click()
        field.typeText("I just")
        Wait.check(field, "the field to read “I just”") { ($0.value as? String) == "I just" }
        XCTAssertEqual(play.label, "Play", "A space typed into Find does not play")
        app.waitFor(AX.Transcript.searchClose).click()
        app.waitForGone(AX.Transcript.searchField)
    }

    /// A double-click on a turn's words plays from it; a drag over them selects, and ⌘C copies just those words
    /// without playing (glass build, decision 3: both on the same text).
    @MainActor func testDoubleClickPlaysAndADragSelects() {
        let app = launchB()
        let play = app.waitFor(AX.Player.playButton)
        let words = app.waitFor(AX.Transcript.turnText(2))
        let pasteboard = NSPasteboard.general
        let kept = pasteboard.string(forType: .string)
        defer { pasteboard.clearContents(); if let kept { pasteboard.setString(kept, forType: .string) } }

        pasteboard.clearContents()
        let start = words.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: words.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)))
        app.shortcut("c")
        let copied = pasteboard.string(forType: .string) ?? ""
        XCTAssertFalse(copied.isEmpty, "A drag selects words and ⌘C copies them")
        XCTAssertTrue(words.label.contains(copied), "Only words of this turn: \(copied)")
        XCTAssertEqual(play.label, "Play", "Selecting does not play")

        words.doubleClick()
        Wait.label(play, equals: "Pause", timeout: 5)
        Wait.until(app.element(AX.Transcript.playerPosition), "value MATCHES %@", "0:(1[4-9]|2[0-4]) of 0:24", timeout: 5,
                   "A double-click on turn 2 plays from 0:14 or later")
    }

    /// The timestamp is still a button of its own: it seeks to its turn.
    @MainActor func testTimestampSeeks() {
        let app = launchB()
        app.waitFor(AX.Transcript.turnTimestamp(2)).click()
        Wait.until(app.element(AX.Transcript.playerPosition), "value MATCHES %@", "0:(1[4-9]|2[0-4]) of 0:24", timeout: 5,
                   "Clicking turn 2's time should move the playhead to 0:14 or later")
    }

    /// The window is named after the transcript (its title, or for an untitled recording its date and time), and
    /// "Transcribe" again once nothing is selected.
    @MainActor func testWindowTitleFollowsTheTranscript() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.openHomeRow(1)
        app.waitFor(AX.Transcript.screen)
        let window = app.windows.containing(.any, identifier: AX.MacHome.screen).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        // B is untitled, recorded on Wed 18 Nov at 2:24 pm.
        Wait.check(window, "the window title to name B") { $0.title.contains("18 Nov") && $0.title.contains("2:24") }

        // A click on the row's title gives the timeline the keyboard focus for ⌫ (opening the row may have moved it
        // to the transcript).
        app.element(AX.Home.rowTitle(1)).click()
        app.typeKey(.delete, modifierFlags: [])
        app.button(AX.MacHome.deleteConfirm, title: "Delete").click()
        app.waitFor(AX.MacHome.detailEmpty)
        Wait.check(window, "the window title to read Transcribe") { $0.title == "Transcribe" }
    }

    /// Recording C stretched to 10 minutes (`TRANSCRIBE_STRETCH`): while it plays the text follows; scrolling away
    /// shows "Back to now", which brings the playing turn back.
    @MainActor func testBackToNowAfterScrollingAway() {
        let app = UITestApp.launch(seed: "library", route: "transcript:2", extraEnvironment: ["TRANSCRIBE_STRETCH": "10"])
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.turnTimestamp(0)).click()
        Wait.label(app.waitFor(AX.Player.playButton), equals: "Pause", timeout: 5)
        XCTAssertFalse(app.element(AX.Transcript.backToNow).exists, "Following: no Back to now")

        // Scroll far down with the wheel, away from the playing turn.
        // The turns' list is not an AXScrollView on the Mac since the redesign: scroll over the turns themselves.
        let pane = app.element(AX.Transcript.screen)
        for _ in 0..<6 { pane.scroll(byDeltaX: 0, deltaY: -2000) }
        let back = app.waitFor(AX.Transcript.backToNow, timeout: 5)
        Wait.label(back, equals: "Back to now")
        back.click()
        app.waitForGone(AX.Transcript.backToNow, timeout: 5)
        // The playing turn is on screen again (still in the first minute of the recording).
        let playing = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'transcript.turn.' AND identifier ENDSWITH '.text' AND value == 'Now playing'"))
            .firstMatch
        XCTAssertTrue(playing.waitForExistence(timeout: 5), "A turn reads Now playing")
        Wait.check(playing, "the playing turn to be on screen") { $0.isHittable }
        app.element(AX.Player.playButton).click()
    }
    // MARK: Round 2 (D1): the title, renamed in place

    /// One click on the title (the transcript pane's headline, above the people line) edits it in place with all of it
    /// selected, so typing replaces it; Return saves; Esc cancels; an empty field clears the title (B shows its date
    /// again). Under the redesign the title is a text (`transcript.title`, its label the title shown) that becomes the
    /// field (`transcript.titleField`) only while editing.
    @MainActor func testOneClickRenamesTheTitleInPlace() {
        // Automatic summaries off: with them on, the fake model titles B at launch, so it never shows its date.
        let app = launchB(summaries: false)
        let title = app.waitFor(AX.Transcript.title)
        let dateTitle = title.label
        XCTAssertTrue(dateTitle.contains("18 Nov"), "B is untitled, so it shows its date: \(dateTitle)")
        XCTAssertFalse(app.element(AX.Transcript.titleField).exists, "No field until the title is clicked")
        let column = app.waitFor(AX.MacHome.column).frame
        XCTAssertGreaterThanOrEqual(title.frame.minX, column.maxX, "The title is over the transcript, right of the timeline")

        title.click()
        var field = app.waitFor(AX.Transcript.titleField)
        Wait.check(field, "the title field takes the focus") { $0.hasKeyboardFocusValue }
        app.typeText("Supplier call")
        app.typeKey(.return, modifierFlags: [])
        app.waitForGone(AX.Transcript.titleField, timeout: 5)
        Wait.until(app.element(AX.Transcript.title), "label == %@", "Supplier call", timeout: 5, "Return saves")

        // A second click selects all of it: typing replaces it.
        app.element(AX.Transcript.title).click()
        field = app.waitFor(AX.Transcript.titleField)
        Wait.check(field, "the title field takes the focus") { $0.hasKeyboardFocusValue }
        app.typeText("Weekly sync")
        app.typeKey(.return, modifierFlags: [])
        app.waitForGone(AX.Transcript.titleField, timeout: 5)
        Wait.until(app.element(AX.Transcript.title), "label == %@", "Weekly sync", timeout: 5, "replaced, not appended")
        Wait.label(app.element(AX.Home.rowTitle(1)), contains: "Weekly sync", timeout: 5)

        // Esc cancels what was typed.
        app.element(AX.Transcript.title).click()
        field = app.waitFor(AX.Transcript.titleField)
        Wait.check(field, "the title field takes the focus") { $0.hasKeyboardFocusValue }
        app.typeText("Not this")
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.Transcript.titleField, timeout: 5)
        Wait.until(app.element(AX.Transcript.title), "label == %@", "Weekly sync", timeout: 5, "Esc cancels")

        // An empty field clears the title: the date again.
        app.element(AX.Transcript.title).click()
        field = app.waitFor(AX.Transcript.titleField)
        Wait.check(field, "the title field takes the focus") { $0.hasKeyboardFocusValue }
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        app.waitForGone(AX.Transcript.titleField, timeout: 5)
        Wait.until(app.element(AX.Transcript.title), "label == %@", dateTitle, timeout: 5, "the date again")
        Wait.check(app.element(AX.Home.rowTitle(1)), "the row is untitled again", timeout: 5) {
            !$0.textValue.contains("Weekly sync")
        }
    }

    /// Return or Esc in the title gives the keyboard focus back to the transcript, so Space plays at once.
    @MainActor func testSpacePlaysRightAfterRenaming() {
        // Automatic summaries off, as `testOneClickRenamesTheTitleInPlace` (which passes): with them on, the fake model
        // titles B and fills its Summary card in the moments the test clicks the title (T5).
        let app = launchB(summaries: false)
        let play = app.waitFor(AX.Player.playButton)
        app.waitFor(AX.Transcript.title).click()
        let field = app.waitFor(AX.Transcript.titleField)
        Wait.check(field, "the title field takes the focus") { $0.hasKeyboardFocusValue }
        app.typeText("Supplier call")
        app.typeKey(.return, modifierFlags: [])
        app.waitForGone(AX.Transcript.titleField, timeout: 5)
        Wait.until(app.element(AX.Transcript.title), "label == %@", "Supplier call", timeout: 5, "Return saves")
        app.typeKey(" ", modifierFlags: [])
        Wait.label(play, equals: "Pause", timeout: 5)
        app.typeKey(" ", modifierFlags: [])
        Wait.label(play, equals: "Play", timeout: 5)

        app.element(AX.Transcript.title).click()
        Wait.check(app.waitFor(AX.Transcript.titleField), "the title field takes the focus") { $0.hasKeyboardFocusValue }
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.Transcript.titleField, timeout: 5)
        app.typeKey(" ", modifierFlags: [])
        Wait.label(play, equals: "Pause", timeout: 5)
    }

    /// ⋯ Rename… starts the same in-place edit (no alert).
    @MainActor func testRenameFromTheMoreMenuEditsInPlace() {
        let app = launchB()
        app.chooseFromPlainMenu(AX.Transcript.moreButton, item: "Rename…", id: AX.Transcript.Menu.rename)
        let field = app.waitFor(AX.Transcript.titleField)
        Wait.check(field, "the title field takes the focus") { $0.hasKeyboardFocusValue }
        XCTAssertFalse(app.element(AX.Transcript.Menu.renameField).exists, "No rename alert")
        app.typeText("Roadmap")
        app.typeKey(.return, modifierFlags: [])
        app.waitForGone(AX.Transcript.titleField, timeout: 5)
        Wait.until(app.element(AX.Transcript.title), "label == %@", "Roadmap", timeout: 5, "Return saves")
    }
}
