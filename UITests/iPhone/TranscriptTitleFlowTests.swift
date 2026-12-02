import XCTest

/// Round 2 (D1): the transcript's title is renamed in place. One tap on the title (the navigation bar's centre) turns
/// it into a focused field with all its text selected, so typing replaces it; Return saves; an empty field clears the
/// title, so the recording shows its date again; ⋯ Rename… starts the same edit. The `library` seed's A, B and C are
/// untitled, so they show their date (also the empty field's placeholder).
final class TranscriptTitleFlowTests: FlowTestCase {
    /// Opens card `i` and returns the title field once the transcript shows.
    @MainActor private func openTranscript(_ app: XCUIApplication, card i: Int,
                                           file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        app.openCard(i, file: file, line: line)
        app.waitFor(AX.Transcript.screen, file: file, line: line)
        app.waitFor(AX.Transcript.title, file: file, line: line)
        return app.waitFor(AX.Transcript.titleField, file: file, line: line)
    }

    /// The field's text (an empty field reads as its placeholder, the date title).
    @MainActor private func text(_ field: XCUIElement) -> String { field.value as? String ?? "" }

    /// Waits for the keyboard: the field took the focus.
    @MainActor private func waitForEditing(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "The title field took the focus",
                      file: file, line: line)
    }

    /// Waits for the keyboard to go: the edit ended.
    @MainActor private func waitForEnded(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "The edit ended", file: file, line: line)
    }

    /// One tap edits; typing replaces the whole title; Return saves it, here and in the Library.
    @MainActor func testOneTapRenamesInPlace() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(2), timeout: 20)
        let field = openTranscript(app, card: 0)
        let dateTitle = text(field)
        XCTAssertFalse(dateTitle.isEmpty, "An untitled recording shows its date")

        field.press()
        waitForEditing(app)
        field.typeText("Supplier call\n")
        waitForEnded(app)
        Wait.value(field, equals: "Supplier call")

        // A second tap selects all of it: typing replaces it rather than adding to it.
        field.press()
        waitForEditing(app)
        field.typeText("Weekly sync\n")
        waitForEnded(app)
        Wait.value(field, equals: "Weekly sync")

        app.goBack()
        app.waitFor(AX.Library.screen)
        Wait.label(app.waitFor(AX.Library.cardStatus(0)), contains: "Weekly sync")
        XCTAssertFalse(app.element(AX.Library.cardStatus(0)).label.contains("Supplier call"), "Replaced, not appended")
    }

    /// Clearing the field and pressing Return clears the title: the transcript and the Library show the date again.
    @MainActor func testAnEmptyTitleShowsTheDateAgain() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(2), timeout: 20)
        let field = openTranscript(app, card: 1)
        let dateTitle = text(field)
        field.press()
        waitForEditing(app)
        field.typeText("Budget review\n")
        Wait.value(field, equals: "Budget review")

        field.press()
        waitForEditing(app)
        // All of it is selected, so one delete empties the field (which then shows the date as its placeholder).
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        Wait.check(field, "the field is empty") { ($0.value as? String ?? "") == dateTitle || ($0.value as? String ?? "").isEmpty }
        field.typeText("\n")
        waitForEnded(app)
        Wait.value(field, equals: dateTitle)

        app.goBack()
        app.waitFor(AX.Library.screen)
        Wait.check(app.waitFor(AX.Library.cardStatus(1)), "B is untitled again") { !$0.label.contains("Budget review") }
    }

    /// ⋯ Rename… starts the same in-place edit (no alert), with the title selected.
    @MainActor func testRenameFromTheMoreMenuEditsInPlace() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Library.card(2), timeout: 20)
        let field = openTranscript(app, card: 2)
        field.press()
        waitForEditing(app)
        field.typeText("Planning\n")
        Wait.value(field, equals: "Planning")
        waitForEnded(app)

        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.rename, timeout: 5).press()
        waitForEditing(app)
        XCTAssertFalse(app.alerts.firstMatch.exists, "No rename alert on the transcript")
        field.typeText("Roadmap\n")
        waitForEnded(app)
        Wait.value(field, equals: "Roadmap")
    }

    /// The Library row's Rename… opens the transcript with its title already a field, all selected (no alert).
    @MainActor func testRowRenameOpensTheTranscriptEditingTheTitle() {
        let app = UITestApp.launch(seed: "library")
        let card = app.waitFor(AX.Library.card(2), timeout: 20)
        card.press(forDuration: 1.2)
        let rename = app.buttons["Rename…"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "The row's menu opens")
        rename.tap()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 1), "No rename alert")
        waitForEditing(app)
        let field = app.waitFor(AX.Transcript.titleField)
        field.typeText("Kick-off\n")
        waitForEnded(app)
        Wait.value(field, equals: "Kick-off")
    }
}
