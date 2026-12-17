import XCTest

/// The Mac's People section in the new home (board P-Mac-People; `people.md` "Mac People"), on the canvas
/// seed at the boards' moment: three unnamed voices (Priya? from Physio appointment today, Speaker 4 from Weekly sync
/// yesterday, Speaker 3 from Footy club committee on Thursday), five voices (Liam as You, Karan, Mei, Priya, Sam) and
/// Dana under Sharing With.
final class MacPeopleRedesignTests: FlowTestCase {
    @MainActor private func launchPeople() -> XCUIApplication {
        // Toasts held longer: the Discard toast's 5 s ran out before a Mac query reached its Undo (G3b).
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_TOAST_HOLD": "10"])
        app.waitFor(AX.MacHome.screen, timeout: 30)
        app.waitFor(AX.MacHome.people).click()
        app.waitFor(AX.People.macScreen, timeout: 20)
        return app
    }

    /// The board's left column: the unnamed card, the voices with "You" first, Sharing With; nothing selected.
    @MainActor func testTheListShowsTheBoardsSections() {
        let app = launchPeople()
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Unnamed voices · 3")
        Wait.value(app.waitFor(AX.People.unnamedRow(0)), equals: "Priya?")
        Wait.value(app.waitFor(AX.People.unnamedRow(1)), equals: "Speaker 4")
        Wait.value(app.waitFor(AX.People.unnamedRow(2)), equals: "Speaker 3")
        Wait.check(app.waitFor(AX.People.unnamedRow(0)), "the spoken label") { $0.label.contains("Today · 27 min recording") }
        XCTAssertFalse(app.element(AX.People.unnamedShowAll).exists, "Three voices need no Show all")

        Wait.value(app.waitFor(AX.People.voices), equals: "Voices")
        Wait.value(app.waitFor(AX.People.voice(0)), equals: "Liam")
        Wait.check(app.waitFor(AX.People.voice(0)), "the spoken label") { $0.label.contains("you") }
        Wait.value(app.waitFor(AX.People.voice(1)), equals: "Karan")
        Wait.check(app.waitFor(AX.People.voice(3)), "the spoken label") { $0.label.contains("Needs a new sample on this Mac") }
        Wait.value(app.waitFor(AX.People.sharingWith(0)), equals: "Dana")

        app.waitFor(AX.People.macDetailEmpty)
    }

    /// Clicking a voice shows the person page in the right pane; another voice replaces it.
    @MainActor func testSelectingAVoiceShowsThePersonPage() {
        let app = launchPeople()
        app.waitFor(AX.People.voice(1)).click()
        app.waitFor(AX.Person.screen)
        XCTAssertFalse(app.element(AX.People.macDetailEmpty).exists)
        Wait.check(app.element(AX.People.voice(1)), "Karan selected") { $0.isSelected }

        app.element(AX.People.voice(2)).click()
        app.waitFor(AX.Person.screen)
        Wait.check(app.element(AX.People.voice(2)), "Mei selected") { $0.isSelected }
    }

    /// "Name" on an unnamed row opens the Name sheet for that voice over the window.
    @MainActor func testNameOpensTheNameSheet() {
        let app = launchPeople()
        app.waitFor(AX.People.unnamedRowName(1)).click()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 4")
        app.element(AX.NameSpeaker.closeButton).click()
        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Unnamed voices · 3")
    }

    /// Discard Voice from the row's context menu: the voice leaves the list, the toast offers Undo, and Undo puts it
    /// back.
    @MainActor func testDiscardFromTheMenuAndUndo() {
        let app = launchPeople()
        app.contextMenu(on: app.waitFor(AX.People.unnamedRow(2)), choose: ["Discard Voice"])
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Unnamed voices · 2")
        Wait.value(app.waitFor(AX.People.discardToastText), equals: "Discarded \u{201C}Speaker 3\u{201D}")

        app.waitFor(AX.People.discardUndo).click()
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Unnamed voices · 3")
        app.waitForGone(AX.People.discardToast)
        Wait.value(app.waitFor(AX.People.unnamedRow(2)), equals: "Speaker 3")
    }

    /// The keyboard: a click selects an unnamed voice (its pane shows), ↓ moves to the next, ⌫ discards it and the
    /// selection moves on to the next unnamed voice.
    @MainActor func testArrowKeysAndDeleteDiscard() {
        let app = launchPeople()
        app.waitFor(AX.People.unnamedRow(0)).click()
        Wait.value(app.waitFor(AX.People.MacUnnamed.title), equals: "Priya?")

        app.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [])
        Wait.value(app.waitFor(AX.People.MacUnnamed.title), equals: "Speaker 4")
        Wait.label(app.waitFor(AX.People.MacUnnamed.source), contains: "Weekly sync")

        app.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Unnamed voices · 2")
        Wait.value(app.waitFor(AX.People.MacUnnamed.title), equals: "Speaker 3")
        app.waitFor(AX.People.discardToast)
    }

    /// The unnamed pane's buttons: Name… opens the Name sheet; Discard Voice discards.
    @MainActor func testTheUnnamedPaneActs() {
        let app = launchPeople()
        app.waitFor(AX.People.unnamedRow(0)).click()
        app.waitFor(AX.People.MacUnnamed.name).click()
        app.waitFor(AX.NameSpeaker.sheet)
        app.element(AX.NameSpeaker.closeButton).click()
        app.waitForGone(AX.NameSpeaker.sheet)

        app.waitFor(AX.People.MacUnnamed.discard).click()
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Unnamed voices · 2")
        Wait.value(app.waitFor(AX.People.unnamedRow(0)), equals: "Speaker 4")
    }

    /// A space scopes the list: under Work only Work's people and the unnamed voices of Work's recordings, and no
    /// Sharing With.
    @MainActor func testASpaceScopesTheList() {
        let app = launchPeople()
        app.waitFor(AX.Spaces.switcherItem("work")).click()
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Unnamed voices · 1")
        Wait.value(app.waitFor(AX.People.unnamedRow(0)), equals: "Speaker 4")
        app.waitForGone(AX.People.sharingWith(0))
        XCTAssertFalse(app.element(AX.People.voice(4)).exists, "Sam is in Renovation, not Work")

        app.waitFor(AX.Spaces.switcherAll).click()
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Unnamed voices · 3")
    }

    /// A name under Shared With You shows that sender's copies alone (2026-12-17, Liam; `search-tab.md` "Shared by one
    /// sender"): Recordings at All with Sam in the header's search (Person ▾ reads "Sam") and only Sam's copy "Quote
    /// for the deck", none of the user's own recordings.
    @MainActor func testASenderShowsOnlyTheirCopiesOnRecordings() {
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "canvas"])
        app.waitFor(AX.MacHome.screen, timeout: 30)
        app.waitFor(AX.MacHome.people).click()
        app.waitFor(AX.People.macScreen, timeout: 20)
        app.scrollTo(AX.People.sharedWithYou(0)).click()

        Wait.value(app.waitFor(AX.MacHome.menu("person"), timeout: 10), equals: "Sam")
        Wait.label(app.waitFor(AX.Home.rowTitle(0), timeout: 10), equals: "Quote for the deck")
        XCTAssertFalse(app.element(AX.Home.row(1)).waitForExistence(timeout: 2), "Only Sam's copy shows")
    }
}
