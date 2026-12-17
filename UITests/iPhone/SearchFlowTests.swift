import XCTest

/// Round 3's search by person, tag, date, time of day and keyword, in the Search tab of the redesign of 2026-12-16
/// (`home-timeline.md` "Search tab as built"). The `library` seed (clock frozen at Wed 18 Nov 2026 14:31): A (Wed 18 Nov
/// 14:29, Liam and Karan recognised, Work), B (Wed 18 Nov 14:24, Liam and Karan named, Work and Ideas), C (Tue 17 Nov
/// 09:02, Liam named and an unnamed Speaker 2, no tag). Before anything is chosen the tab offers pills (people, tags,
/// When, Whose); once a chip is on, the results take their place, and further filters come from the field's
/// suggestions or the filter line's menus above the field (2026-12-17, `testTheFilterLineAddsAFilterAfterTheFirst`). Clearing every chip brings the offers back (the Library showed every recording instead).
final class SearchFlowTests: FlowTestCase {
    @MainActor private func openSearch(file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(2), timeout: 20, file: file, line: line)
        app.portAOpenSearch(file: file, line: line)
        app.waitFor(AX.Search.offers, file: file, line: line)
        return app
    }

    /// Presses an offered pill, found by its id's prefix and its label, scrolling to it when needed.
    @MainActor private func pressPill(_ app: XCUIApplication, _ prefix: String, _ label: String,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let pill = app.portASearchPill(prefix, label: label)
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "Search offers “\(label)”", file: file, line: line)
        if !pill.isHittable { app.swipeUp(velocity: .slow) }
        // Clear of the filter line and the field at the bottom (2026-12-17).
        app.portASearchShowAboveFilterLine(pill.identifier, file: file, line: line)
        pill.press()
    }

    /// The offers are back, with no chip and no result.
    @MainActor private func assertOffersBack(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.Search.offers, file: file, line: line)
        app.waitForGone(AX.Search.chip(0), file: file, line: line)
        XCTAssertFalse(app.element(AX.Search.result(0)).exists, "No results with nothing chosen", file: file, line: line)
    }

    /// The empty result's line ("Nothing found for …").
    @MainActor private func emptyLine(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        app.waitFor(AX.Search.empty, file: file, line: line).staticTexts.firstMatch
    }

    /// Opens result `i` and checks its transcript's tags line carries `tag`, then comes back to the results.
    @MainActor private func assertResult(_ app: XCUIApplication, _ i: Int, isTagged tag: String,
                                         file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.Search.resultTitle(i), file: file, line: line).press()
        app.waitFor(AX.Transcript.screen, file: file, line: line)
        let chip = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'transcript.tag.' AND label == %@", "Tag, \(tag)")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "The result is tagged \(tag)", file: file, line: line)
        app.goBack()
        app.waitFor(AX.Search.results, file: file, line: line)
    }

    // MARK: Filters from the pills

    /// Karan: only recordings Karan is named or recognised in (A, B); the chip reads "Person, Karan"; a tap on the chip
    /// removes it.
    @MainActor func testPersonFilter() {
        let app = openSearch()
        pressPill(app, "search.person.", "Person, Karan")
        app.assertCount(2, of: AX.Search.result)
        Wait.label(app.waitFor(AX.Search.chip(0)), equals: "Person, Karan")

        // Liam too: both must be in the recording (still A and B).
        app.portAAddFilterByTyping("liam", suggestion: "Liam")
        app.waitFor(AX.Search.chip(1))
        app.assertCount(2, of: AX.Search.result)

        app.element(AX.Search.chip(1)).press()
        app.element(AX.Search.chip(0)).press()
        assertOffersBack(app)
    }

    /// Ideas: only B; two tags must both be on the recording.
    @MainActor func testTagFilter() {
        let app = openSearch()
        pressPill(app, "search.tag.", "Tag, Ideas")
        app.assertCount(1, of: AX.Search.result)
        Wait.label(app.waitFor(AX.Search.chip(0)), equals: "Tag, Ideas")
        assertResult(app, 0, isTagged: "Ideas")
        // Work as well: still B.
        app.portAAddFilterByTyping("work", suggestion: "Work")
        app.waitFor(AX.Search.chip(1))
        app.assertCount(1, of: AX.Search.result)
        // Personal is on no recording: the empty line names what was searched.
        app.portAAddFilterByTyping("personal", suggestion: "Personal")
        Wait.label(emptyLine(app), contains: "Personal")
        app.assertCount(0, of: AX.Search.result)
    }

    /// Yesterday (C, Tue 17 Nov) and Today (A and B); a date and a time of day together (Today, Morning: nothing, as A
    /// and B began after noon).
    @MainActor func testWhenPresetsAndTimeOfDay() {
        let app = openSearch()
        app.portASearchShowAboveFilterLine(AX.Search.dateItem("yesterday")).press()
        app.assertCount(1, of: AX.Search.result)
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "Date, Yesterday")

        // A second date replaces the first.
        app.portAAddFilterByTyping("today", suggestion: "Today")
        app.assertCount(2, of: AX.Search.result)
        Wait.label(app.element(AX.Search.chip(0)), contains: "Date, Today")
        XCTAssertFalse(app.element(AX.Search.chip(1)).exists, "One date at a time")

        app.portAAddFilterByTyping("afternoon", suggestion: "Afternoon")
        app.assertCount(2, of: AX.Search.result)
        Wait.label(app.waitFor(AX.Search.chip(1)), contains: "Time of day, Afternoon")
        app.portAAddFilterByTyping("morning", suggestion: "Morning")
        app.waitFor(AX.Search.empty)
        app.assertCount(0, of: AX.Search.result)
    }

    /// Custom range…: From and To start at the last seven days (12 to 18 Nov), Apply adds the chip.
    @MainActor func testCustomRange() {
        let app = openSearch()
        app.portASearchShowAboveFilterLine(AX.Search.customRange).press()
        app.waitFor(AX.Search.customApply, timeout: 5).press()
        app.waitForGone(AX.Search.customApply)
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "12 to 18 November 2026")
        app.assertCount(3, of: AX.Search.result)
    }

    // MARK: The filter line (2026-12-17)

    /// After the first choice every other kind stays in sight above the field (Liam: "difficult to know other filter
    /// options after you select the first one"): Karan from the pills, then Ideas from the filter line's Tag menu, which
    /// leaves only B. Person, When and Whose are still offered after both.
    @MainActor func testTheFilterLineAddsAFilterAfterTheFirst() {
        let app = openSearch()
        // Before anything is chosen the line already offers every kind.
        for kind in ["person", "tag", "when", "whose"] {
            app.waitFor(AX.Search.kindButton(kind))
        }
        pressPill(app, "search.person.", "Person, Karan")
        app.assertCount(2, of: AX.Search.result)
        Wait.label(app.waitFor(AX.Search.chip(0)), equals: "Person, Karan")

        // Every kind stays in view on one row of its own, none past the screen's edge (the chips are on the row
        // under it), and Person reads what is chosen.
        let screen = app.frame
        var rowY: CGFloat?
        for kind in ["person", "tag", "when", "whose"] {
            let button = app.element(AX.Search.kindButton(kind))
            XCTAssertTrue(button.waitForExistence(timeout: 5),
                          "The filter line still offers \(kind) after the first choice")
            XCTAssertTrue(button.isHittable, "\(kind) is in view after the first choice")
            XCTAssertTrue(screen.contains(button.frame), "\(kind) is not past the screen's edge")
            if let y = rowY {
                XCTAssertEqual(button.frame.midY, y, accuracy: 2, "\(kind) is on the kinds' row")
            } else {
                rowY = button.frame.midY
            }
        }
        XCTAssertLessThan(rowY ?? 0, app.element(AX.Search.chip(0)).frame.minY, "The chips sit under the kinds")
        Wait.value(app.element(AX.Search.kindButton("person")), equals: "Karan")
        app.element(AX.Search.kindButton("tag")).press()
        // Menu items are found by their identifier where it reaches XCUITest, else by their label.
        var ideas = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'search.menu.tag.' AND label CONTAINS %@", "Ideas")).firstMatch
        if !ideas.waitForExistence(timeout: 3) {
            ideas = app.buttons.matching(NSPredicate(
                format: "label CONTAINS %@ AND NOT (identifier BEGINSWITH 'search.result')", "Ideas")).firstMatch
        }
        XCTAssertTrue(ideas.waitForExistence(timeout: 5), "The Tag menu lists Ideas")
        ideas.press()

        Wait.label(app.waitFor(AX.Search.chip(1)), equals: "Tag, Ideas")
        app.assertCount(1, of: AX.Search.result)
        XCTAssertTrue(app.element(AX.Search.kindButton("person")).exists, "Person stays on the line")
        XCTAssertTrue(app.element(AX.Search.kindButton("when")).exists, "When stays on the line")

        // Clear on the line removes both and brings the offers back.
        app.element(AX.Search.clear).press()
        assertOffersBack(app)
    }

    // MARK: Typing

    /// "meeting with kar" suggests Karan; choosing him makes a chip and leaves "meeting" in the field.
    @MainActor func testTypedSuggestionBecomesAChip() {
        let app = openSearch()
        let field = app.portASearchField()
        field.typeText("meeting with kar")
        let suggestion = app.waitFor(AX.Search.suggestion(0))
        Wait.label(suggestion, contains: "Karan")
        suggestion.press()
        Wait.label(app.waitFor(AX.Search.chip(0)), equals: "Person, Karan")
        Wait.until(field, "value == %@", "meeting", timeout: 5, "The chip took “with kar”")
        app.waitForGone(AX.Search.suggestions)
    }

    /// A date phrase: "yesterday mor" becomes Yesterday and Morning (C at 09:02).
    @MainActor func testTypedDatePhraseBecomesDateAndTimeChips() {
        let app = openSearch()
        app.portASearchField().typeText("yesterday mor")
        app.waitFor(AX.Search.suggestion(0)).press()
        app.waitFor(AX.Search.chip(1))
        app.assertCount(1, of: AX.Search.result)
    }

    /// A keyword: the result shows the transcript's matching excerpt; opening it opens Find in transcript on the
    /// keyword.
    @MainActor func testKeywordExcerptAndOpeningAtTheMatch() {
        let app = openSearch()
        app.portASearchField().typeText("captions")
        app.assertCount(1, of: AX.Search.result)
        Wait.label(app.waitFor(AX.Search.resultExcerpt(0)), contains: "captions")
        app.waitFor(AX.Search.resultTitle(0)).press()
        app.waitFor(AX.Transcript.screen)
        let find = app.waitFor(AX.Transcript.searchField, timeout: 5)
        Wait.until(find, "value == %@", "captions", timeout: 5, "Find shows the search's keyword")
        app.waitFor(AX.Transcript.searchCount)
    }

    /// With filler words hidden (Settings → General), a keyword Find cannot reach ("Karan. Um": B's transcript then
    /// shows "Karan. I") gives no excerpt, and the result opens on its transcript without Find (review of round 3).
    @MainActor func testAKeywordFindCannotReachOpensWithoutFind() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(2), timeout: 20)
        app.portAOpenSettingsPage("general")
        let fillers = app.scrollTo(AX.Settings.removeFillers)
        fillers.flipSwitch()
        Wait.switchState(fillers, on: true)
        app.portAOpenSearch()
        app.portASearchField().typeText("Karan. Um")
        app.assertCount(1, of: AX.Search.result)
        XCTAssertFalse(app.element(AX.Search.resultExcerpt(0)).exists, "No excerpt: Find would show no match")
        app.waitFor(AX.Search.resultTitle(0)).press()
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.turn(0))
        XCTAssertFalse(app.element(AX.Transcript.searchField).waitForExistence(timeout: 2), "The transcript opens without Find")
    }

    // MARK: Clear

    /// Clear removes every chip and the keyword; the empty result's Clear filters does too.
    @MainActor func testClearAndClearFilters() {
        let app = openSearch()
        pressPill(app, "search.person.", "Person, Karan")
        app.portAAddFilterByTyping("ideas", suggestion: "Ideas")
        app.waitFor(AX.Search.chip(1))
        app.assertCount(1, of: AX.Search.result)
        app.waitFor(AX.Search.clear).press()
        assertOffersBack(app)

        app.portASearchField().typeText("zzz")
        Wait.label(emptyLine(app), contains: "Nothing found for “zzz”")
        app.waitFor(AX.Search.clearFilters).press()
        assertOffersBack(app)
        app.waitForGone(AX.Search.clear)
    }
}

/// Round 3 (A): every turn carries its speaker's colour bar, also where the name is not repeated.
final class TranscriptColourFlowTests: FlowTestCase {
    /// C: Liam (Cyan, slot 0) and an unnamed Speaker 2 drawn in a colour of its own. Every turn has a bar in its
    /// speaker's colour; the playing turn keeps it.
    @MainActor func testEveryTurnHasItsSpeakersColourBar() {
        let app = UITestApp.launch(seed: "library", route: "transcript:2")
        app.waitFor(AX.Transcript.turn(0), timeout: 20)
        let liam = app.waitFor(AX.Transcript.turnBar(0))
        Wait.value(liam, equals: "Cyan")
        let speaker2 = app.waitFor(AX.Transcript.turnBar(1))
        let other = speaker2.value as? String ?? ""
        XCTAssertFalse(other.isEmpty || other == "Cyan", "Speaker 2 has a colour of its own: \(other)")
        Wait.value(app.waitFor(AX.Transcript.turnBar(2)), equals: "Cyan")
        Wait.value(app.waitFor(AX.Transcript.turnBar(3)), equals: other)
    }

    /// B: the playing turn keeps its speaker's bar; a screenshot of it is kept for review.
    @MainActor func testThePlayingTurnKeepsItsBar() {
        let app = UITestApp.launch(seed: "library", route: "transcript:1")
        app.waitFor(AX.Transcript.turn(0), timeout: 20)
        let play = app.waitFor(AX.Player.playButton)
        let turn = app.waitFor(AX.Transcript.turnText(1))
        turn.press()
        Wait.label(play, equals: "Pause", timeout: 5)
        Wait.value(turn, equals: "Now playing", timeout: 5)
        Wait.value(app.element(AX.Transcript.turnBar(1)), equals: "Orange")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "playing-turn"
        shot.lifetime = .keepAlways
        add(shot)
        play.press()
    }
}
