import XCTest

/// People and a person's page (redesign of 2026-12-16, `people.md`; boards P-iPhone-People and P-iPhone-Person), on the
/// canvas seed: three unnamed voices (Priya? from today's Physio appointment, Speaker 4, Speaker 3),
/// five voices (Liam as You, Karan with two sample groups, Mei, Priya needing a new sample, Sam).
final class PeopleRedesignTests: FlowTestCase {
    @MainActor private func launchOnPeople() -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_TOAST_HOLD": "8"])
        // TabShell draws its own bar (no system tab bar): the tab by its id.
        app.waitFor(AX.Tabs.people, timeout: 20).press()
        app.waitFor(AX.People.screen, timeout: 20)
        return app
    }

    /// Opens the voice at `i` in the Voices list (Liam 0, Karan 1, Mei 2, Priya 3, Sam 4).
    @MainActor private func openVoice(_ i: Int, in app: XCUIApplication) {
        app.scrollTo(AX.People.voice(i)).press()
        app.waitFor(AX.Person.screen)
    }

    @MainActor func testUnnamedVoicesListSuggestionFirstAndCollapse() {
        let app = launchOnPeople()
        let heading = app.waitFor(AX.People.unnamed)
        app.assertCount(3, of: AX.People.unnamedRow)
        XCTAssertTrue(app.element(AX.People.unnamedRow(0)).label.contains("Priya?"),
                      "the suggested voice of today's recording comes first")
        XCTAssertTrue(app.element(AX.People.discardHint).exists, "the discard footnote shows until the first discard")
        Wait.value(heading, equals: "expanded")

        heading.press()
        Wait.value(heading, equals: "collapsed")
        app.waitForGone(AX.People.unnamedRow(0))
        heading.press()
        Wait.value(heading, equals: "expanded")
        app.waitFor(AX.People.unnamedRow(0))
    }

    @MainActor func testNameOpensTheNameSheet() {
        let app = launchOnPeople()
        app.waitFor(AX.People.unnamedRowName(0)).press()
        app.waitFor(AX.NameSpeaker.sheet)
    }

    @MainActor func testSwipeToDiscardThenUndo() {
        let app = launchOnPeople()
        let row = app.waitFor(AX.People.unnamedRow(2))
        row.swipeLeft()
        // The swipe action's identifier does not always reach XCUITest; its label does.
        let byID = app.element(AX.People.unnamedRowDiscard(2))
        (byID.waitForExistence(timeout: 3) ? byID : app.buttons["Discard this voice"].firstMatch).press()

        let toast = app.waitFor(AX.People.discardToast)
        XCTAssertTrue(toast.label.contains("Discarded"), "the toast names the discarded voice")
        app.assertCount(2, of: AX.People.unnamedRow)
        app.waitForGone(AX.People.discardHint)

        app.waitFor(AX.People.discardUndo).press()
        app.assertCount(3, of: AX.People.unnamedRow)
    }

    @MainActor func testVoicesListYouFirstAndThePersonPage() {
        let app = launchOnPeople()
        app.waitFor(AX.People.voices)
        let first = app.scrollTo(AX.People.voice(0))
        Wait.value(first, equals: "Liam")

        first.press()
        app.waitFor(AX.Person.screen)
        XCTAssertTrue(app.element(AX.Person.name).label.contains("Liam"))
        app.waitFor(AX.Person.status)
        app.waitFor(AX.Person.colour)
        app.waitFor(AX.Person.addToSpace)
        app.waitFor(AX.Person.meSpacesNote)
        // Glass build of 2026-12-19: the tiles and Recent recordings (the old "Appears in" ids), then Advanced, which
        // holds the samples, Merge and Forget.
        app.scrollTo(AX.Person.tiles)
        app.scrollTo(AX.Person.appearsIn(0))
        app.openPersonAdvanced()
        app.scrollTo(AX.Person.samples)
        app.scrollTo(AX.Person.forget)
        XCTAssertTrue(app.element(AX.Person.merge).exists)
    }

    /// "Show all 5" under Appears in on Liam's page opens the Search tab with Liam's chip alone and his five
    /// recordings (2026-12-17; `Router.showRecordings(person:)`, `people.md`).
    @MainActor func testShowAllOpensSearchFilteredToThePerson() {
        let app = launchOnPeople()
        openVoice(0, in: app)   // Liam: in all five recordings, so the page shows two and "Show all 5"
        app.scrollTo(AX.Person.showAll).press()

        app.waitFor(AX.Search.tab, timeout: 10)
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "Liam")
        XCTAssertFalse(app.element(AX.Search.chip(1)).exists, "The person's chip is the only one")
        app.waitFor(AX.Search.result(0), timeout: 10)
        // The results are lazy: the fifth is scrolled to, and there is no sixth.
        app.scrollTo(AX.Search.result(4))
        XCTAssertFalse(app.element(AX.Search.result(5)).waitForExistence(timeout: 2), "Liam's five recordings only")
    }

    @MainActor func testSampleGroupsExpandOnTap() {
        let app = launchOnPeople()
        openVoice(1, in: app)   // Karan: two sound groups
        app.openPersonAdvanced()
        let second = app.scrollTo(AX.Person.group(1))
        Wait.value(app.element(AX.Person.group(0)), equals: "expanded")
        Wait.value(second, equals: "collapsed")
        second.press()
        Wait.value(app.element(AX.Person.group(1)), equals: "expanded")
    }

    @MainActor func testRenameInPlace() {
        let app = launchOnPeople()
        openVoice(2, in: app)   // Mei
        app.waitFor(AX.Person.edit).press()
        let field = app.waitFor(AX.Person.nameField)
        field.press()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Mei Lin")
        app.waitFor(AX.Person.edit).press()
        app.waitForGone(AX.Person.nameField)
        Wait.label(app.element(AX.Person.name), contains: "Mei Lin")
    }

    @MainActor func testForgetAsksFirstAndCancelKeepsTheVoice() {
        let app = launchOnPeople()
        openVoice(4, in: app)   // Sam
        app.openPersonAdvanced()
        app.scrollTo(AX.Person.forget).press()
        let confirm = app.waitFor(AX.Person.forgetConfirm)
        XCTAssertTrue(confirm.exists)
        // An iPhone confirmation dialog shows no Cancel button to XCUITest (`sharing-ui-status.md`): a tap outside
        // it cancels, as Cancel does.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        app.waitForGone(AX.Person.forgetConfirm)
        app.waitFor(AX.Person.screen)
        XCTAssertTrue(app.element(AX.Person.name).label.contains("Sam"))
    }
}
