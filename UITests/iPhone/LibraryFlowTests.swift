import XCTest

/// Recordings, the home of the redesign of 2026-12-16 (it replaced the Library), with the `library` seed (recordings A,
/// B, C; Liam and Karan saved; A tagged Work, B Work and Ideas, C untagged; Personal on no recording). Rows count from 0
/// across the day sections, newest first: A and B today, C yesterday.
final class LibraryFlowTests: FlowTestCase {
    /// Each row's status is a neutral value (spec 7.5) with a one-line summary; unnamed voices never nag: no name link,
    /// no badge, only "and 1 other" in the people line.
    @MainActor func testRowsStatusAndQuietUnnamedVoices() {
        let app = UITestApp.launch(seed: "library")
        app.portAWaitForHome()
        app.assertCount(3, of: AX.Home.row, timeout: 20)
        // A (newest) was auto-labelled and not opened yet; B and C were seen.
        let a = app.element(AX.Home.rowStatus(0))
        Wait.value(a, equals: "new")
        Wait.label(a, contains: "Liam and Karan")
        Wait.label(a, contains: "tagged Work")
        app.waitFor(AX.Home.rowUnseen(0))
        XCTAssertFalse(app.element(AX.Home.rowUnseen(1)).exists, "B was seen: no dot")
        Wait.value(app.element(AX.Home.rowStatus(1)), equals: "ready")

        // C has an unnamed speaker: only counted ("Liam and 1 other"), with nothing asking to name it.
        let c = app.element(AX.Home.rowStatus(2))
        Wait.value(c, equals: "ready")
        Wait.label(c, contains: "Liam and 1 other")
        XCTAssertFalse(c.label.contains("Speaker 2"), "An unnamed voice is counted, not listed")
        let nameButtons = app.element(AX.Home.row(2)).descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Name")).firstMatch
        XCTAssertFalse(nameButtons.exists, "No name link on a row with an unnamed voice")
        XCTAssertFalse(app.element(AX.Home.rowAsk(2)).exists, "Nothing asks about an unnamed voice")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'unnamed'"))
            .firstMatch.exists, "Nothing on the home counts unnamed voices")
    }

    /// Search matches tag names too (B is the only recording tagged Ideas). Search is its own tab now.
    @MainActor func testSearchMatchesTagNames() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(2), timeout: 20)
        app.portAOpenSearch()
        // Return keeps the words as a keyword and puts the suggestions away.
        app.portASearchField().typeText("Ideas\n")
        app.assertCount(1, of: AX.Search.result)
        // The result is B: its transcript carries Ideas (the row shows only its first tag, Work).
        app.waitFor(AX.Search.resultTitle(0)).press()
        app.waitFor(AX.Transcript.screen)
        let ideas = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'transcript.tag.' AND label == 'Tag, Ideas'")).firstMatch
        XCTAssertTrue(ideas.waitForExistence(timeout: 10), "The one result is tagged Ideas")
    }

    /// An empty library (setup done) shows the first-run home (glass build of 2026-12-19: "Record a conversation.
    /// See who said what." with the three steps, where "No recordings yet" was), no Now card and no rows; the record
    /// key is there.
    @MainActor func testEmptyLibrary() {
        let app = UITestApp.launch(seed: "empty")
        Wait.label(app.waitFor(AX.Home.empty, timeout: 20), contains: "Record a conversation.")
        XCTAssertFalse(app.element(AX.NowCard.card).exists, "No setup card once setup is done")
        XCTAssertFalse(app.element(AX.Home.row(0)).exists)
        app.waitFor(AX.Home.recordKey)
    }

    /// The ⋯ menu holds the rare actions: Import Audio File…, and no longer Manage Spaces… or Manage Tags… (the space
    /// row's Edit and Search hold them since 2026-12-18).
    @MainActor func testMoreMenuHoldsTheRareActions() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(2), timeout: 20)
        func item(_ id: String, _ title: String) -> XCUIElement {
            let byID = app.element(id)
            let item = byID.waitForExistence(timeout: 3) ? byID : app.buttons[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "The ⋯ menu offers \(title)")
            return item
        }
        app.waitFor(AX.Home.more).press()
        _ = item(AX.Home.More.importAudio, "Import Audio File…")
        XCTAssertFalse(app.buttons["Manage Tags…"].exists, "Manage Tags… is in Search now")
        XCTAssertFalse(app.buttons["Manage Spaces…"].exists, "Manage Spaces… is the space row's Edit now")
        // Close the menu with a tap outside it (top of the screen, beside the switcher).
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)).tap()
        app.assertCount(3, of: AX.Home.row)
    }

    @MainActor func testSwipeDeleteWithConfirm() {
        let app = UITestApp.launch(seed: "library")
        let row = app.waitFor(AX.Home.row(1), timeout: 20)
        row.swipeLeft()
        // iOS 27 does not always carry the swipe button's identifier into the tree; fall back to its title.
        let delete = app.element(AX.Home.rowSwipeDelete(1))
        let deleteButton = delete.waitForExistence(timeout: 2) ? delete : app.buttons["Delete"].firstMatch
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5), "Swipe should reveal Delete")
        deleteButton.press()
        app.waitFor(AX.Home.deleteConfirm).press()
        app.assertCount(2, of: AX.Home.row)
    }

    /// Favourites are gone (round 2, D7): the leading swipe is Tags only, and the row's menu has no Favourite, even on
    /// B, whose seed still has `isFavourite` set (the field keeps syncing for older devices).
    @MainActor func testNoFavourites() {
        let app = UITestApp.launch(seed: "library")
        let b = app.waitFor(AX.Home.row(1), timeout: 20)
        b.swipeRight()
        XCTAssertFalse(app.element(RetiredAX.cardFavourite(1)).waitForExistence(timeout: 2), "No Favourite swipe action")
        XCTAssertFalse(app.buttons["Favourite"].exists, "No Favourite swipe action")
        XCTAssertFalse(app.buttons["Remove from Favourites"].exists)
        // Put the row back, then its context menu.
        b.swipeLeft()
        b.press(forDuration: 1.2)
        let byID = app.element(AX.Home.RowMenu.rename)
        let rename = byID.waitForExistence(timeout: 3) ? byID : app.buttons["Rename…"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "The row's menu opens")
        for title in ["Favourite", "Unfavourite", "Remove from Favourites"] {
            XCTAssertFalse(app.buttons[title].exists, "No “\(title)” in the row's menu")
        }
        XCTAssertFalse(app.element(RetiredAX.filterFavourites).exists, "No Favourites chip")
    }

    /// The leading swipe offers Tags, which opens the tag picker for that row, with its tags applied.
    @MainActor func testSwipeTagsOpensThePicker() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(0), timeout: 20).swipeRight()
        let byID = app.element(AX.Home.rowSwipeTags(0))
        let tags = byID.waitForExistence(timeout: 2) ? byID : app.buttons["Tags"].firstMatch
        XCTAssertTrue(tags.waitForExistence(timeout: 5), "Swipe should reveal Tags")
        tags.press()
        app.waitFor(AX.Tags.sheet)
        XCTAssertTrue(app.navigationBars["Tags"].waitForExistence(timeout: 5), "The picker for a recording")
        // A carries Work only: it is applied and listed first (the row reads the title; the emoji is drawn).
        let work = app.element(AX.Tags.option(0))
        Wait.label(work, equals: "Work")
        Wait.until(work, "isSelected == true", timeout: 5, "Work is applied to A")
        Wait.until(app.element(AX.Tags.option(1)), "isSelected == false", timeout: 5, "Ideas is not on A")
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)
        app.assertCount(3, of: AX.Home.row)
    }

    /// Settings and People are tabs; Recordings brings the home back.
    @MainActor func testSettingsAndPeopleTabsNavigate() {
        let app = UITestApp.launch(seed: "library")
        app.portAWaitForHome()
        app.portAOpenSettings()
        app.portAOpenPeople()
        app.portAOpenHome()
        app.waitFor(AX.Home.row(0))
    }
}
