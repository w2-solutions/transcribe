import XCTest

/// The Spaces screens of the redesign of 2026-12-16 (tranche 2.9; boards Spaces-Manage and Spaces-How; `spaces.md`):
/// Manage Spaces (order, counts, Move Down, No space), New Space (a taken name, then Create), a space's page (the
/// explainer once, People, New recordings on, Let Claude read, Share all of, Delete). Over the `canvas` seed with
/// the fake engine; opened with `TRANSCRIBE_ROUTE=spaces` (Manage Spaces pushed on the Recordings tab).
///
/// The canvas library: Work (Site handover, Weekly sync; Karan, Priya and Mei; new recordings on the MacBook Pro),
/// Personal (Physio), Footy club (the committee), Renovation (Kitchen tiles; Sam), nothing in no space.
final class SpacesRedesignTests: FlowTestCase {
    // MARK: Helpers

    @MainActor private func launch(sharing: Bool = false) -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", route: "spaces", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: sharing ? ["TRANSCRIBE_SHARING": "canvas"] : [:])
        app.waitFor(AX.Spaces.manage, timeout: 30)
        app.waitFor(AX.Spaces.manageRow(3), timeout: 20)
        return app
    }

    /// Opens the space in row `i` of Manage Spaces and waits for its page.
    @MainActor private func openSpace(_ app: XCUIApplication, row i: Int) {
        app.waitFor(AX.Spaces.manageRow(i)).press()
        app.waitFor(AX.Space.detail)
        app.waitFor(AX.Space.people)
    }

    // MARK: Manage Spaces

    @MainActor func testManageSpacesListsTheSpacesInOrderWithTheirCounts() {
        let app = launch()
        let expected: [(String, String)] = [("Work", "2 recordings · 3 people"),
                                            ("Personal", "1 recording · No people"),
                                            ("Footy club", "1 recording · No people"),
                                            ("Renovation", "1 recording · 1 person")]
        for (i, (name, line)) in expected.enumerated() {
            let row = app.waitFor(AX.Spaces.manageRow(i))
            Wait.label(row, equals: name)
            Wait.value(row, equals: line)
            XCTAssertTrue(app.element(AX.Spaces.manageRowHandle(i)).exists, "Row \(i) has its drag handle")
            Wait.label(app.element(AX.Spaces.manageRowHandle(i)), equals: "Drag to reorder \(name)")
        }
        app.assertCount(4, of: AX.Spaces.manageRow)
        XCTAssertTrue(app.element(AX.Spaces.manageNew).exists, "New Space… is under the card")
        Wait.value(app.scrollTo(AX.Spaces.manageNoSpace), equals: "No recordings")
    }

    @MainActor func testMoveDownChangesTheOrder() {
        let app = launch()
        app.waitFor(AX.Spaces.manageRow(0)).press(forDuration: 1.2)
        let moveDown = app.buttons["Move Down"].firstMatch
        XCTAssertTrue(moveDown.waitForExistence(timeout: 5), "The row's menu offers Move Down")
        moveDown.tap()
        Wait.label(app.element(AX.Spaces.manageRow(0)), equals: "Personal")
        Wait.label(app.element(AX.Spaces.manageRow(1)), equals: "Work")
        Wait.value(app.element(AX.Spaces.manageRow(1)), equals: "2 recordings · 3 people")
    }

    // MARK: New Space

    @MainActor func testNewSpaceRefusesATakenNameThenCreatesItLast() {
        let app = launch()
        app.waitFor(AX.Spaces.manageNew).press()
        let field = app.waitFor(AX.Spaces.newName)
        let create = app.waitFor(AX.Spaces.newCreate)
        Wait.enabled(create, false)
        field.press()
        field.typeText("Work")
        Wait.label(app.waitFor(AX.Spaces.newMessage), equals: "A space is already called “Work”.")
        Wait.enabled(create, false)
        field.typeText("shop")
        app.waitForGone(AX.Spaces.newMessage)
        Wait.enabled(create, true)
        create.press()
        app.waitForGone(AX.Spaces.new)
        let row = app.waitFor(AX.Spaces.manageRow(4))
        Wait.label(row, equals: "Workshop")
        Wait.value(row, equals: "No recordings · No people")
    }

    // MARK: A space's page

    @MainActor func testASpacesPageShowsWhatFilesIntoItAndTheExplainerOnce() {
        let app = launch()
        openSpace(app, row: 0)
        XCTAssertTrue(app.element(AX.Space.explainer).exists, "The explainer shows on the first space page")
        Wait.value(app.element(AX.Space.people), equals: "Karan, Mei and Priya")
        Wait.value(app.element(AX.Space.devices), equals: "MacBook Pro")
        let claude = app.waitFor(AX.Space.claude)
        Wait.switchState(claude, on: true)
        claude.flipSwitch()
        Wait.switchState(claude, on: false)

        app.goBack()
        openSpace(app, row: 1)
        XCTAssertFalse(app.element(AX.Space.explainer).exists, "The explainer shows only until a space page was seen")
        Wait.value(app.element(AX.Space.people), equals: "No one yet")
        Wait.value(app.element(AX.Space.devices), equals: "No device")
    }

    @MainActor func testThePeoplePickerAddsAPersonAtOnce() {
        let app = launch()
        openSpace(app, row: 0)
        app.element(AX.Space.people).press()
        app.waitFor(AX.Space.peoplePicker)
        // Saved voices sorted by name, never "You" (Liam).
        let names = ["Karan", "Mei", "Priya", "Sam"]
        for (i, name) in names.enumerated() {
            Wait.label(app.waitFor(AX.Space.peoplePickerRow(i)), equals: name)
        }
        app.assertCount(4, of: AX.Space.peoplePickerRow)
        let sam = app.element(AX.Space.peoplePickerRow(3))
        XCTAssertFalse(sam.isSelected, "Sam is not a Work person yet")
        sam.press()
        Wait.until(sam, "isSelected == true")
        app.goBack()
        Wait.value(app.waitFor(AX.Space.people), equals: "Karan, Mei, Priya and 1 other")
    }

    @MainActor func testDeletingASpaceAsksFirstAndKeepsItsRecordings() {
        let app = launch()
        openSpace(app, row: 3)
        app.scrollTo(AX.Space.delete).press()
        let alert = app.alerts["Delete “Renovation”?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "Delete asks first")
        let message = alert.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "Its 1 recording stays in All, without a space. People stay too.")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), "The message says the recording stays")
        // The button and its label both carry `space.deleteCancel` in the tree: take the first.
        alert.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.element(AX.Space.detail).exists, "Cancel keeps the space")

        app.scrollTo(AX.Space.delete).press()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Delete Space"].firstMatch.tap()
        // The page closes; Manage Spaces lists three spaces and the recording in no space.
        app.waitFor(AX.Spaces.manageRow(0))
        app.assertCount(3, of: AX.Spaces.manageRow)
        Wait.value(app.scrollTo(AX.Spaces.manageNoSpace), equals: "1 recording")
    }

    @MainActor func testShareAllOfASpaceNamesWhoGetsIt() {
        let app = launch(sharing: true)
        openSpace(app, row: 0)
        Wait.value(app.scrollTo(AX.Space.share), equals: "Sam")
        openShareSheetAndClose(app)
        app.goBack()
        openSpace(app, row: 1)
        Wait.value(app.scrollTo(AX.Space.share), equals: "No one")
    }

    /// Opens the share sheet from "Share all of Work with" and closes it again with its Cancel (the redesign's sheet,
    /// `AX.Share`, has Cancel and Share, no Done).
    @MainActor private func openShareSheetAndClose(_ app: XCUIApplication) {
        app.element(AX.Space.share).press()
        app.waitFor(AX.Share.sheet)
        app.waitFor(AX.Share.cancel).press()
        app.waitForGone(AX.Share.sheet)
        app.waitFor(AX.Space.detail)
    }
}
