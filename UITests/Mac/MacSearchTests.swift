import XCTest

/// Round 3's search, in the Mac window's top bar since the glass build of 2026-12-19 (`mac-shell-glass.md`): the
/// field, and under it while searching (the field has the focus, or the search holds words or a choice) the scope bar
/// with "Person", "Tag", "When" and "From" (ids still `mac.home.menu.person|tag|when|whose`), narrows the timeline (the `library` seed: A and B on
/// Wed 18 Nov in the afternoon with Liam and Karan, A tagged Work, B Work and Ideas; C on Tue 17 Nov at 09:02 with Liam
/// and an unnamed voice, no tag; tags in title order Ideas, Personal, Work). What is chosen in a menu is its value
/// ("Karan", or "None"); there are no chips under the field. ⌘F is Find in Transcript while a transcript is on screen,
/// so the tests focus the field with Search Library (⌥⌘F). `testTheFilterRowAlwaysShows` still tests the menus
/// showing from launch and the rows never moving, which the scope bar replaced: expected to fail (see
/// `redesign-status.md` "Glass build"). Updated for the glass build without a compiler; not run.
final class MacSearchTests: FlowTestCase {
    @MainActor private func launchLibrary() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.waitFor(AX.Home.row(2))
        return app
    }

    /// Search Library (⌥⌘F) focuses the field, whether or not a transcript is on screen.
    @MainActor private func focusSearch(_ app: XCUIApplication) -> XCUIElement {
        let field = app.waitFor(AX.MacHome.search)
        app.shortcut("f", [.command, .option])
        Wait.check(field, "the search field to take focus") { $0.hasKeyboardFocusValue }
        return field
    }

    /// The menus show from launch, without the field's focus, and stay when a row takes the focus (review of round 3:
    /// the timeline never moves as the focus comes and goes; the suggestions float over the rows).
    @MainActor func testTheFilterRowAlwaysShows() {
        let app = launchLibrary()
        let field = app.waitFor(AX.MacHome.search)
        for menu in ["person", "tag", "when", "whose"] { app.waitFor(AX.MacHome.menu(menu)) }
        XCTAssertFalse(field.hasKeyboardFocusValue, "nothing focuses the field at launch")
        let first = app.element(AX.Home.row(0)).frame
        app.openHomeRow(1)
        app.waitFor(AX.MacHome.menu("person"))
        // A click on the row's title gives the timeline the focus back from the transcript, so ⌘F is the search's.
        app.element(AX.Home.rowTitle(1)).click()
        _ = focusSearch(app)
        XCTAssertEqual(app.element(AX.Home.row(0)).frame, first, "the rows stay where they were")
        field.typeText("kar")
        app.waitFor(AX.MacHome.suggestions)
        XCTAssertEqual(app.element(AX.Home.row(0)).frame, first, "the suggestions float over the rows")
    }

    /// A tag already chosen in Tag ▾ is never suggested: with Work chosen, typing "wor" suggests nothing; with Ideas
    /// chosen instead, it suggests Work. (Was: inside the sidebar's Work; the sidebar is gone.)
    @MainActor func testTheSidebarsTagIsNotSuggested() {
        let app = launchLibrary()
        app.chooseFromHeaderMenu("tag", item: "💼  Work", id: AX.MacHome.menuItem("tag", "2"))
        Wait.value(app.waitFor(AX.MacHome.menu("tag")), equals: "💼 Work")
        app.assertCount(2, of: AX.Home.row)
        let field = focusSearch(app)
        field.typeText("wor")
        // "wor" makes no other suggestion in this seed: none show.
        sleep(1)
        XCTAssertFalse(app.element(AX.MacHome.suggestions).exists, "a tag already chosen is not suggested")
        field.typeKey(.escape, modifierFlags: [])
        app.chooseFromHeaderMenu("tag", item: "💼  Work", id: AX.MacHome.menuItem("tag", "2"))
        app.chooseFromHeaderMenu("tag", item: "💡  Ideas", id: AX.MacHome.menuItem("tag", "0"))
        Wait.value(app.waitFor(AX.MacHome.menu("tag")), equals: "💡 Ideas")
        _ = focusSearch(app)
        field.typeText("wor")
        Wait.label(app.waitFor(AX.MacHome.suggestion(0)), contains: "Work")
    }

    /// Person ▸ Karan narrows to A and B; choosing him again removes him.
    @MainActor func testPersonFilterFromTheMenu() {
        let app = launchLibrary()
        app.chooseFromHeaderMenu("person", item: "Karan", id: AX.MacHome.menuItem("person", "1"))
        app.assertCount(2, of: AX.Home.row)
        Wait.value(app.waitFor(AX.MacHome.menu("person")), equals: "Karan")
        app.chooseFromHeaderMenu("person", item: "Karan", id: AX.MacHome.menuItem("person", "1"))
        app.assertCount(3, of: AX.Home.row)
        app.showSearchScopeBar()
        Wait.value(app.element(AX.MacHome.menu("person")), equals: "None")
    }

    /// Tag ▸ Ideas narrows to B; the field's clear button lets go of it. Tag ▸ Work then When ▸ Yesterday finds
    /// nothing (C is from yesterday but carries no tag), and the timeline's Clear Search clears both.
    @MainActor func testTagFilterAndTheSidebarScope() {
        let app = launchLibrary()
        app.chooseFromHeaderMenu("tag", item: "💡  Ideas", id: AX.MacHome.menuItem("tag", "0"))
        app.assertCount(1, of: AX.Home.row)
        app.waitFor(AX.MacHome.searchClear).click()
        app.assertCount(3, of: AX.Home.row)
        app.showSearchScopeBar()
        Wait.value(app.waitFor(AX.MacHome.menu("tag")), equals: "None")

        app.chooseFromHeaderMenu("tag", item: "💼  Work", id: AX.MacHome.menuItem("tag", "2"))
        app.assertCount(2, of: AX.Home.row)
        app.chooseFromHeaderMenu("when", item: "Yesterday", id: AX.MacHome.menuItem("when", "yesterday"))
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "noResults")
        app.button(AX.MacHome.timelineEmptyClear, title: "Clear Search").click()
        app.assertCount(3, of: AX.Home.row)
        app.showSearchScopeBar()
        Wait.value(app.element(AX.MacHome.menu("tag")), equals: "None")
        Wait.value(app.element(AX.MacHome.menu("when")), equals: "None")
    }

    /// Typing "with kar", ↓ highlights Karan, Return chooses him; Delete in the empty field lets go of him; Esc clears
    /// the text, then leaves the field.
    @MainActor func testSuggestionsWithTheKeyboard() {
        let app = launchLibrary()
        let field = focusSearch(app)
        field.typeText("with kar")
        Wait.label(app.waitFor(AX.MacHome.suggestion(0)), contains: "Karan")
        field.typeKey(.downArrow, modifierFlags: [])
        Wait.until(app.element(AX.MacHome.suggestion(0)), "isSelected == true", timeout: 5, "↓ highlights Karan")
        field.typeKey(.return, modifierFlags: [])
        Wait.value(app.waitFor(AX.MacHome.menu("person")), equals: "Karan")
        app.assertCount(2, of: AX.Home.row)
        app.waitForGone(AX.MacHome.suggestions)

        // Delete in the empty field removes the last choice.
        field.typeKey(.delete, modifierFlags: [])
        app.showSearchScopeBar()
        Wait.value(app.element(AX.MacHome.menu("person")), equals: "None")
        app.assertCount(3, of: AX.Home.row)

        field.typeText("zzz")
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "noResults")
        field.typeKey(.escape, modifierFlags: [])
        app.assertCount(3, of: AX.Home.row)
        field.typeKey(.escape, modifierFlags: [])
        Wait.check(field, "the field to let go of the focus") { !$0.hasKeyboardFocusValue }
    }

    /// A keyword narrows the timeline; selecting the row opens its transcript with Find on the keyword; the row shows
    /// the excerpt.
    @MainActor func testKeywordExcerptOpensFindAtTheMatch() {
        let app = launchLibrary()
        let field = focusSearch(app)
        field.typeText("captions")
        app.assertCount(1, of: AX.Home.row)
        app.openHomeRow(0)
        let find = app.waitFor(AX.Transcript.searchField, timeout: 5)
        Wait.check(find, "Find to show the keyword") { ($0.value as? String) == "captions" }
        // While searching the row's second line is the transcript round the match, not its preview.
        Wait.label(app.waitFor(AX.Home.rowExcerpt(0)), contains: "captions")
        XCTAssertFalse(app.element(AX.Home.rowPreview(0)).exists, "The excerpt takes the preview's place")
    }

    /// When ▸ Custom range…: Apply keeps the last seven days (12 to 18 Nov): all three.
    @MainActor func testCustomRange() {
        let app = launchLibrary()
        app.chooseFromHeaderMenu("when", item: "Custom range…", id: AX.MacHome.menuItem("when", "custom"))
        app.button(AX.Search.customApply, title: "Apply").click()
        Wait.value(app.waitFor(AX.MacHome.menu("when")), equals: "12–18 Nov")
        app.assertCount(3, of: AX.Home.row)
    }
}

/// Round 3 (A) on the Mac: every turn's colour bar.
final class MacTranscriptColourTests: FlowTestCase {
    @MainActor func testEveryTurnHasItsSpeakersColourBar() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.MacHome.screen, timeout: 20)
        app.openHomeRow(2)
        app.waitFor(AX.Transcript.turn(0))
        Wait.check(app.waitFor(AX.Transcript.turnBar(0)), "Liam's bar is cyan") { ($0.value as? String) == "Cyan" }
        Wait.check(app.waitFor(AX.Transcript.turnBar(2)), "Liam's later turn too") { ($0.value as? String) == "Cyan" }
        app.waitFor(AX.Transcript.turnBar(1))
    }
}
