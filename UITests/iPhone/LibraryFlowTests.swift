import XCTest

/// Screen 1: the Library with the `library` seed (recordings A, B, C; Liam and Karan saved; A tagged Work, B Work and
/// Ideas, C untagged; Personal on no recording).
final class LibraryFlowTests: FlowTestCase {
    /// Each row's status is a neutral value (spec 7.5) with a one-line summary; unnamed voices never nag: no name link,
    /// no badge, only "and 1 other" in the speakers line.
    @MainActor func testRowsStatusAndQuietUnnamedVoices() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.screen, timeout: 20)
        app.assertCount(3, of: AX.Library.card)
        // A (newest) was auto-labelled and not opened yet; B and C were seen.
        let a = app.element(AX.Library.cardStatus(0))
        Wait.value(a, equals: "new")
        Wait.label(a, contains: "Liam and Karan")
        Wait.label(a, contains: "tagged Work")
        app.waitFor(AX.Library.cardUnseen(0))
        XCTAssertFalse(app.element(AX.Library.cardUnseen(1)).exists, "B was seen: no dot")
        Wait.value(app.element(AX.Library.cardStatus(1)), equals: "ready")

        // C has an unnamed speaker: only counted ("Liam and 1 other"), with nothing asking to name it.
        let c = app.element(AX.Library.cardStatus(2))
        Wait.value(c, equals: "ready")
        Wait.label(c, contains: "Liam and 1 other")
        XCTAssertFalse(c.label.contains("Speaker 2"), "An unnamed voice is counted, not listed")
        let nameButtons = app.element(AX.Library.card(2)).descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Name")).firstMatch
        XCTAssertFalse(nameButtons.exists, "No name link on a row with an unnamed voice")
        XCTAssertFalse(app.element(AX.Library.filter("unnamed")).exists, "No Unnamed chip")
    }

    /// The chip bar: All, then one chip per tag (no Favourites: removed in round 2); search narrows the list.
    @MainActor func testFiltersAndSearch() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(2), timeout: 20)
        app.waitFor(AX.Library.filterBar)
        for (i, name) in ["Ideas", "Personal", "Work"].enumerated() {
            Wait.label(app.element(AX.Library.tagFilter(i)), equals: name)
        }
        XCTAssertFalse(app.element(AX.Library.tagFilter(3)).exists, "Three tags")
        XCTAssertFalse(app.element(AX.Library.filter("unnamed")).exists, "No Unnamed chip")
        XCTAssertFalse(app.element(AX.Library.filter("folders")).exists, "No folder chip")
        XCTAssertFalse(app.element(RetiredAX.filterFavourites).exists, "No Favourites chip")

        app.selectTagFilter(named: "Work")
        app.assertCount(2, of: AX.Library.card)
        app.pressFilterChip(AX.Library.filter("all"))
        app.assertCount(3, of: AX.Library.card)

        app.element(AX.Library.searchButton).press()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The search field should appear")
        field.press()
        field.typeText("Morning")
        app.assertCount(1, of: AX.Library.card)
        field.typeText("zzz")
        app.waitFor(AX.Library.noResults)
        app.assertCount(0, of: AX.Library.card)
    }

    /// Search matches tag names too (B is the only recording tagged Ideas).
    @MainActor func testSearchMatchesTagNames() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(2), timeout: 20)
        app.element(AX.Library.searchButton).press()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The search field should appear")
        field.press()
        field.typeText("Ideas")
        app.assertCount(1, of: AX.Library.card)
        Wait.label(app.element(AX.Library.cardStatus(0)), contains: "tagged Ideas")
    }

    /// An empty library (setup done) shows two quiet lines and no chip bar: nothing to filter yet.
    @MainActor func testEmptyLibrary() {
        let app = UITestApp.launch(seed: "empty")
        Wait.label(app.waitFor(AX.Library.emptyState, timeout: 20), contains: "No recordings yet")
        XCTAssertFalse(app.element(AX.Library.filterBar).exists, "No chip bar without tags")
        XCTAssertFalse(app.element(AX.Library.modelsCard).exists, "No setup card once setup is done")
        XCTAssertFalse(app.element(AX.Library.card(0)).exists)
        app.waitFor(AX.Library.recordButton)
    }

    /// The title menu holds the rare actions: Group by tag (the same setting as the chip bar's toggle), Manage tags…
    /// and Import audio file….
    @MainActor func testTitleMenu() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(2), timeout: 20)
        app.waitFor(AX.Library.tagFilter(0))
        func item(_ id: String, _ title: String) -> XCUIElement {
            let byID = app.element(id)
            let item = byID.waitForExistence(timeout: 3) ? byID : app.buttons[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "The title menu offers \(title)")
            return item
        }
        app.openLibraryTitleMenu()
        _ = item(AX.Library.TitleMenu.manageTags, "Manage tags…")
        _ = item(AX.Library.importButton, "Import audio file…")
        item(AX.Library.TitleMenu.groupByTag, "Group by tag").press()
        app.waitFor(AX.Library.section(0))
        Wait.until(app.element(AX.Library.groupToggle), "isSelected == true", timeout: 5, "The chip bar's toggle follows")
        app.assertCount(4, of: AX.Library.card)
    }

    @MainActor func testSwipeDeleteWithConfirm() {
        let app = UITestApp.launch(seed: "library")
        let card = app.waitFor(AX.Library.card(1), timeout: 20)
        card.swipeLeft()
        // iOS 27 does not always carry the swipe button's identifier into the tree; fall back to its title.
        let delete = app.element(AX.Library.cardDelete(1))
        let deleteButton = delete.waitForExistence(timeout: 2) ? delete : app.buttons["Delete"].firstMatch
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5), "Swipe should reveal Delete")
        deleteButton.press()
        app.waitFor(AX.Library.deleteConfirm).press()
        app.assertCount(2, of: AX.Library.card)
    }

    /// Favourites are gone (round 2, D7): no leading swipe action, no Favourite in the row's menu, even on B, whose
    /// seed still has `isFavourite` set (the field keeps syncing for older devices).
    @MainActor func testNoFavourites() {
        let app = UITestApp.launch(seed: "library")
        let b = app.waitFor(AX.Library.card(1), timeout: 20)
        b.swipeRight()
        XCTAssertFalse(app.element(RetiredAX.cardFavourite(1)).waitForExistence(timeout: 2), "No Favourite swipe action")
        XCTAssertFalse(app.buttons["Favourite"].exists, "No Favourite swipe action")
        XCTAssertFalse(app.buttons["Remove from Favourites"].exists)
        // Put the row back, then its context menu.
        app.waitFor(AX.Library.card(0)).swipeLeft()
        app.waitFor(AX.Library.card(0)).swipeRight()
        b.press(forDuration: 1.2)
        let rename = app.buttons["Rename…"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "The row's menu opens")
        for title in ["Favourite", "Unfavourite", "Remove from Favourites"] {
            XCTAssertFalse(app.buttons[title].exists, "No “\(title)” in the row's menu")
        }
        XCTAssertFalse(app.element(RetiredAX.filterFavourites).exists, "No Favourites chip")
    }

    /// The trailing swipe offers Delete and Tags; Tags opens the tag picker for that row, with its tags applied.
    @MainActor func testSwipeTagsOpensThePicker() {
        let app = UITestApp.launch(seed: "library")
        app.openTagPicker(fromCard: 0)
        XCTAssertTrue(app.navigationBars["Tags"].waitForExistence(timeout: 5), "The picker for a recording")
        // A carries Work only: it is applied and listed first (the row reads the title; the emoji is drawn).
        let work = app.element(AX.Tags.option(0))
        Wait.label(work, equals: "Work")
        Wait.until(work, "isSelected == true", timeout: 5, "Work is applied to A")
        Wait.until(app.element(AX.Tags.option(1)), "isSelected == false", timeout: 5, "Ideas is not on A")
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)
        app.assertCount(3, of: AX.Library.card)
    }

    @MainActor func testSettingsAndVoicesButtonsNavigate() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.settingsButton, timeout: 20).press()
        app.waitFor(AX.Settings.screen)
        app.goBack()
        app.waitFor(AX.Library.voicesButton).press()
        app.waitFor(AX.Voices.screen)
        app.goBack()
        app.waitFor(AX.Library.screen)
    }

    /// The title menu offers Group by tag as soon as the tag chips show (it was missing when opened early in a session:
    /// iOS 27 kept the menu's first set of items).
    @MainActor func testTitleMenuOffersGroupByTagAsSoonAsTagsShow() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.tagFilter(0), timeout: 20)
        app.openLibraryTitleMenu()
        let byID = app.element(AX.Library.TitleMenu.groupByTag)
        let item = byID.waitForExistence(timeout: 3) ? byID : app.buttons["Group by tag"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Group by tag is in the title menu")
        Wait.enabled(item, true)
    }

    /// With three tags the chip bar shows the start of the last one at the screen's edge, so it visibly scrolls; the
    /// group toggle leads the bar.
    @MainActor func testChipBarShowsThatItScrolls() {
        let app = UITestApp.launch(seed: "library")
        let work = app.waitFor(AX.Library.tagFilter(2), timeout: 20)
        let window = app.windows.firstMatch.frame
        let toggle = app.waitFor(AX.Library.groupToggle)
        XCTAssertLessThan(toggle.frame.midX, app.element(AX.Library.filter("all")).frame.minX, "The toggle leads")
        XCTAssertLessThan(work.frame.minX, window.maxX - 12, "Work peeks in at the edge: \(work.frame)")
        XCTAssertGreaterThan(work.frame.maxX, window.maxX, "and runs off it, so the bar reads as scrolling")
    }
}
