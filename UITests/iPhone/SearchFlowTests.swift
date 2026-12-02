import XCTest

/// Round 3: the Library search by person, tag, date, time of day and keyword. The `library` seed (clock frozen at Wed
/// 18 Nov 2026 14:31): A (Wed 18 Nov 14:29, Liam and Karan recognised, Work), B (Wed 18 Nov 14:24, Liam and Karan
/// named, Work and Ideas), C (Tue 17 Nov 09:02, Liam named and an unnamed Speaker 2, no tag). The Person menu lists
/// Liam (3 recordings) then Karan (2); the Tag menu Ideas, Personal, Work.
final class SearchFlowTests: FlowTestCase {
    @MainActor private func openSearch(file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(2), timeout: 20, file: file, line: line)
        app.waitFor(AX.Library.searchButton, file: file, line: line).press()
        app.waitFor(AX.Search.filterRow, file: file, line: line)
        return app
    }

    /// Opens a filter button's menu and chooses the item with this identifier.
    @MainActor private func choose(_ app: XCUIApplication, menu: String, item: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        openMenu(app, menu, until: app.element(item), file: file, line: line)
        app.element(item).press()
    }

    /// Presses a filter button until its menu shows `content` (a press while the keyboard is still coming up can be
    /// lost).
    @MainActor private func openMenu(_ app: XCUIApplication, _ menu: String, until content: XCUIElement,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let button = app.waitFor(menu, file: file, line: line)
        for _ in 0..<3 {
            button.press()
            if content.waitForExistence(timeout: 3) { return }
        }
        XCTFail("The \(menu) menu did not open", file: file, line: line)
    }

    /// Opens the When menu's submenu (Month, Time of day) and chooses the item whose label starts with `title`.
    @MainActor private func chooseInWhenSubmenu(_ app: XCUIApplication, submenu: String, title: String,
                                                file: StaticString = #filePath, line: UInt = #line) {
        let sub = app.buttons[submenu].firstMatch
        openMenu(app, AX.Search.whenButton, until: sub, file: file, line: line)
        sub.press()
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(submenu) offers \(title)", file: file, line: line)
        item.press()
    }

    /// iOS 27's own close button beside the search field (at the bottom of the screen; a hidden navigation bar keeps
    /// another "Close" at the top).
    @MainActor private func closeSearch(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let half = app.windows.firstMatch.frame.midY
        let close = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "close")).allElementsBoundByIndex
            .first { $0.exists && $0.isHittable && $0.frame.minY > half }
        guard let close else { return XCTFail("The search has a close button", file: file, line: line) }
        close.press()
    }

    /// The search field, focused (the dock's Search focuses it; a tap makes sure).
    @MainActor private func field(_ app: XCUIApplication) -> XCUIElement {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The search field shows")
        return field
    }

    // MARK: Filters from the menus

    /// Person ▸ Karan: only recordings Karan is named or recognised in (A, B); the chip reads "Person, Karan" and the
    /// button's value names him; a tap on the chip removes it.
    @MainActor func testPersonFilter() {
        let app = openSearch()
        Wait.value(app.element(AX.Search.personButton), equals: "None")
        choose(app, menu: AX.Search.personButton, item: AX.Search.personItem(1))
        app.assertCount(2, of: AX.Library.card)
        Wait.label(app.waitFor(AX.Search.chip(0)), equals: "Person, Karan")
        Wait.value(app.element(AX.Search.personButton), equals: "Karan")

        // Liam too: both must be in the recording (still A and B).
        choose(app, menu: AX.Search.personButton, item: AX.Search.personItem(0))
        app.assertCount(2, of: AX.Library.card)
        app.waitFor(AX.Search.chip(1))

        app.element(AX.Search.chip(1)).press()
        app.element(AX.Search.chip(0)).press()
        app.waitForGone(AX.Search.chip(0))
        app.assertCount(3, of: AX.Library.card)
    }

    /// Tag ▸ Ideas: only B; two tags must both be on the recording.
    @MainActor func testTagFilter() {
        let app = openSearch()
        choose(app, menu: AX.Search.tagButton, item: AX.Search.tagItem(0))
        app.assertCount(1, of: AX.Library.card)
        Wait.label(app.waitFor(AX.Search.chip(0)), equals: "Tag, Ideas")
        Wait.label(app.element(AX.Library.cardStatus(0)), contains: "tagged Ideas")
        // Work as well: still B.
        choose(app, menu: AX.Search.tagButton, item: AX.Search.tagItem(2))
        app.assertCount(1, of: AX.Library.card)
        // Personal is on no recording: the empty line names what was searched.
        choose(app, menu: AX.Search.tagButton, item: AX.Search.tagItem(1))
        Wait.label(app.waitFor(AX.Library.noResults), contains: "Personal")
        app.assertCount(0, of: AX.Library.card)
    }

    /// When ▸ Yesterday (C, Tue 17 Nov) and ▸ Today (A and B); a date and a time of day together (Today, Morning:
    /// nothing, as A and B began after noon).
    @MainActor func testWhenPresetsAndTimeOfDay() {
        let app = openSearch()
        choose(app, menu: AX.Search.whenButton, item: AX.Search.dateItem("yesterday"))
        app.assertCount(1, of: AX.Library.card)
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "Date, Yesterday")

        // A second date replaces the first.
        choose(app, menu: AX.Search.whenButton, item: AX.Search.dateItem("today"))
        app.assertCount(2, of: AX.Library.card)
        Wait.label(app.element(AX.Search.chip(0)), contains: "Date, Today")
        XCTAssertFalse(app.element(AX.Search.chip(1)).exists, "One date at a time")

        chooseInWhenSubmenu(app, submenu: "Time of day", title: "Afternoon")
        app.assertCount(2, of: AX.Library.card)
        Wait.label(app.waitFor(AX.Search.chip(1)), contains: "Time of day, Afternoon")
        chooseInWhenSubmenu(app, submenu: "Time of day", title: "Morning")
        app.waitFor(AX.Library.noResults)
        app.assertCount(0, of: AX.Library.card)
    }

    /// When ▸ Custom range…: From and To start at the last seven days (12 to 18 Nov), Apply adds the chip.
    @MainActor func testCustomRange() {
        let app = openSearch()
        choose(app, menu: AX.Search.whenButton, item: AX.Search.customRange)
        app.waitFor(AX.Search.customApply, timeout: 5).press()
        app.waitForGone(AX.Search.customApply)
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "12 to 18 November 2026")
        app.assertCount(3, of: AX.Library.card)
    }

    // MARK: Typing

    /// "meeting with kar" suggests Karan; choosing him makes a chip and leaves "meeting" in the field.
    @MainActor func testTypedSuggestionBecomesAChip() {
        let app = openSearch()
        let field = field(app)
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
        field(app).typeText("yesterday mor")
        app.waitFor(AX.Search.suggestion(0)).press()
        app.waitFor(AX.Search.chip(1))
        app.assertCount(1, of: AX.Library.card)
    }

    /// A keyword: the row shows the transcript's matching excerpt; opening it opens Find in transcript on the keyword.
    @MainActor func testKeywordExcerptAndOpeningAtTheMatch() {
        let app = openSearch()
        field(app).typeText("captions")
        app.assertCount(1, of: AX.Library.card)
        Wait.label(app.waitFor(AX.Library.cardExcerpt(0)), contains: "captions")
        app.openCard(0)
        app.waitFor(AX.Transcript.screen)
        let find = app.waitFor(AX.Transcript.searchField, timeout: 5)
        Wait.until(find, "value == %@", "captions", timeout: 5, "Find shows the search's keyword")
        app.waitFor(AX.Transcript.searchCount)
    }

    /// With filler words hidden, a keyword Find cannot reach ("Karan. Um": B's transcript then shows "Karan. I") gives no
    /// excerpt, and the result opens on its transcript without Find (review of round 3).
    @MainActor func testAKeywordFindCannotReachOpensWithoutFind() {
        let app = UITestApp.launch(seed: "library", route: "settings")
        let fillers = app.scrollTo(AX.Settings.removeFillers)
        fillers.flipSwitch()
        Wait.switchState(fillers, on: true)
        app.goBack()
        app.waitFor(AX.Library.card(2), timeout: 20)
        app.waitFor(AX.Library.searchButton).press()
        field(app).typeText("Karan. Um")
        app.assertCount(1, of: AX.Library.card)
        XCTAssertFalse(app.element(AX.Library.cardExcerpt(0)).exists, "No excerpt: Find would show no match")
        app.openCard(0)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.turn(0))
        XCTAssertFalse(app.element(AX.Transcript.searchField).waitForExistence(timeout: 2), "The transcript opens without Find")
    }

    // MARK: Clear and leaving

    /// Clear removes every chip and the keyword; the empty result's Clear filters does too.
    @MainActor func testClearAndClearFilters() {
        let app = openSearch()
        choose(app, menu: AX.Search.personButton, item: AX.Search.personItem(1))
        choose(app, menu: AX.Search.tagButton, item: AX.Search.tagItem(0))
        app.assertCount(1, of: AX.Library.card)
        app.waitFor(AX.Search.clear).press()
        app.waitForGone(AX.Search.chip(0))
        app.assertCount(3, of: AX.Library.card)

        field(app).typeText("zzz")
        Wait.label(app.waitFor(AX.Library.noResults), contains: "Nothing found for “zzz”")
        app.waitFor(AX.Search.clearFilters).press()
        app.assertCount(3, of: AX.Library.card)
        app.waitForGone(AX.Search.clear)
    }

    /// The chip bar's tag carries into the search as a Tag chip; closing the search brings the chip bar back with that
    /// tag selected and no search filters.
    @MainActor func testChipBarTagCarriesIntoSearchAndBack() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(2), timeout: 20)
        app.selectTagFilter(named: "Ideas")
        app.assertCount(1, of: AX.Library.card)
        app.waitFor(AX.Library.searchButton).press()
        app.waitFor(AX.Search.filterRow)
        XCTAssertFalse(app.element(AX.Library.filterBar).exists, "The filter row takes the chip bar's place")
        Wait.label(app.waitFor(AX.Search.chip(0)), equals: "Tag, Ideas")
        app.assertCount(1, of: AX.Library.card)

        // Widen inside the search: Ideas off shows everything.
        app.element(AX.Search.chip(0)).press()
        app.assertCount(3, of: AX.Library.card)

        // Leave: the Library as it was (Ideas selected).
        closeSearch(app)
        app.waitFor(AX.Library.filterBar)
        app.waitForGone(AX.Search.filterRow)
        app.assertCount(1, of: AX.Library.card)
        Wait.until(app.element(AX.Library.tagFilter(0)), "isSelected == true", timeout: 5, "Ideas is selected again")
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
