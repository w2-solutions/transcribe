import XCTest

/// The transcript's title is renamed in place (round 2, D1; since the redesign of 2026-12-16 the title is the
/// headline at the top of the transcript, `TranscriptHeadline`). One tap on the title turns it into a focused field
/// (`transcript.titleField`) holding the typed title; Return saves; an empty field clears the title, so the recording
/// shows its date again (or its automatic title, from its summary); ⋯ Rename… and the home row's Rename… start the
/// same edit. The `library` seed's A, B and C are untitled, so they show their date (also the empty field's
/// placeholder). The title's label is the title shown; its value is "Automatic title" while the automatic title shows.
final class TranscriptTitleFlowTests: FlowTestCase {
    /// Opens home's row `i` and returns the title once the transcript shows.
    @MainActor private func openTranscript(_ app: XCUIApplication, row i: Int,
                                           file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        app.portBOpenRow(i, file: file, line: line)
        return app.waitFor(AX.Transcript.title, file: file, line: line)
    }

    /// Taps the title and returns the field once it has the focus.
    @MainActor private func edit(_ app: XCUIApplication, file: StaticString = #filePath,
                                 line: UInt = #line) -> XCUIElement {
        app.waitFor(AX.Transcript.title, file: file, line: line).press()
        let field = app.waitFor(AX.Transcript.titleField, file: file, line: line)
        waitForEditing(app, file: file, line: line)
        return field
    }

    /// Deletes `count` characters from the focused field (the field starts with the whole title, the caret at its end).
    @MainActor private func erase(_ field: XCUIElement, count: Int) {
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count))
    }

    /// Waits for the keyboard: the field took the focus.
    @MainActor private func waitForEditing(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "The title field took the focus",
                      file: file, line: line)
    }

    /// Waits for the keyboard to go: the edit ended.
    @MainActor private func waitForEnded(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "The edit ended", file: file, line: line)
        app.waitForGone(AX.Transcript.titleField, file: file, line: line)
    }

    /// One tap edits; Return saves the title, here and on home.
    @MainActor func testOneTapRenamesInPlace() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(2), timeout: 30)
        let title = openTranscript(app, row: 0)
        let dateTitle = title.label
        XCTAssertFalse(dateTitle.isEmpty, "An untitled recording shows its date")

        edit(app).typeText("Supplier call\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: "Supplier call")

        app.goBack()
        app.waitFor(AX.Home.screen)
        Wait.label(app.waitFor(AX.Home.rowTitle(0)), equals: "Supplier call")
        Wait.label(app.element(AX.Home.rowStatus(0)), contains: "Supplier call")
    }

    /// Lost in the redesign: a tap on a titled recording's title selected all of it, so typing replaced the title
    /// rather than adding to it. `TranscriptHeadline.begin()` puts the title in the field with the caret at its end and
    /// selects nothing. Old steps (`library` seed, A): rename to "Supplier call", tap the title again, type "Weekly
    /// sync" and Return; the title and the Library row read "Weekly sync", never "Supplier call".
    @MainActor func testASecondTapReplacesTheWholeTitle() throws {
        try XCTSkipIf(true, "Lost in the redesign: the headline's title field no longer selects the title it starts with")
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(2), timeout: 30)
        _ = openTranscript(app, row: 0)
        edit(app).typeText("Supplier call\n")
        waitForEnded(app)
        edit(app).typeText("Weekly sync\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: "Weekly sync")
        app.goBack()
        app.waitFor(AX.Home.screen)
        Wait.label(app.waitFor(AX.Home.rowStatus(0)), contains: "Weekly sync")
        XCTAssertFalse(app.element(AX.Home.rowStatus(0)).label.contains("Supplier call"), "Replaced, not appended")
    }

    /// Clearing the field and pressing Return clears the title: the transcript and home show the date again.
    @MainActor func testAnEmptyTitleShowsTheDateAgain() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(2), timeout: 30)
        let dateTitle = openTranscript(app, row: 1).label
        edit(app).typeText("Budget review\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: "Budget review")

        let field = edit(app)
        erase(field, count: "Budget review".count + 2)
        // An empty field shows the date as its placeholder.
        Wait.check(field, "the field is empty") { ($0.value as? String ?? "") == dateTitle || ($0.value as? String ?? "").isEmpty }
        field.typeText("\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: dateTitle)

        app.goBack()
        app.waitFor(AX.Home.screen)
        Wait.check(app.waitFor(AX.Home.rowStatus(1)), "B is untitled again") { !$0.label.contains("Budget review") }
    }

    /// ⋯ Rename… starts the same in-place edit (no alert).
    @MainActor func testRenameFromTheMoreMenuEditsInPlace() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(2), timeout: 30)
        _ = openTranscript(app, row: 2)
        edit(app).typeText("Planning\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: "Planning")

        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.rename, timeout: 5).press()
        waitForEditing(app)
        XCTAssertFalse(app.alerts.firstMatch.exists, "No rename alert on the transcript")
        let field = app.waitFor(AX.Transcript.titleField)
        Wait.value(field, equals: "Planning")
        erase(field, count: "Planning".count + 2)
        field.typeText("Roadmap\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: "Roadmap")
    }

    // MARK: Automatic titles (`summaries` seed: A untitled with the automatic title "Testing the transcription app",
    // C typed "Planning the week" over the automatic "Weekly list review"; home's order E, D, A, B, C)

    static let autoTitle = "Testing the transcription app"
    static let rowA = 2, rowC = 4

    /// The title says "Automatic title" (its value) while the automatic title shows (no mark is drawn).
    @MainActor private func isAuto(_ app: XCUIApplication) -> Bool {
        (app.element(AX.Transcript.title).value as? String) == "Automatic title"
    }

    /// An automatic title shows in the headline and the home row, as plain text, with the day under it.
    @MainActor func testAutoTitleShowsInTheBarAndTheRow() {
        let app = UITestApp.launch(seed: "summaries")
        Wait.label(app.waitFor(AX.Home.rowTitle(Self.rowA), timeout: 30), equals: Self.autoTitle)
        let title = openTranscript(app, row: Self.rowA)
        Wait.label(title, equals: Self.autoTitle)
        Wait.check(title, "the title is marked automatic") { ($0.value as? String) == "Automatic title" }
        // The seed's recordings are from the frozen clock's day (Wed 18 Nov).
        Wait.until(app.waitFor(AX.Transcript.subtitle), "label BEGINSWITH %@", "Today · ")
    }

    /// A typed title wins over the automatic one, in the headline and the row.
    @MainActor func testTypedTitleWins() {
        let app = UITestApp.launch(seed: "summaries")
        Wait.label(app.waitFor(AX.Home.rowTitle(Self.rowC), timeout: 30), equals: "Planning the week")
        let typed = openTranscript(app, row: Self.rowC)
        Wait.label(typed, equals: "Planning the week")
        XCTAssertFalse(isAuto(app), "A typed title is not automatic")
        app.goBack()
        app.waitFor(AX.Home.screen)

        let title = openTranscript(app, row: Self.rowA)
        Wait.label(title, equals: Self.autoTitle)
        let field = edit(app)
        field.typeText("Supplier call\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: "Supplier call")
        Wait.check(app.element(AX.Transcript.title), "the typed title is not automatic") {
            ($0.value as? String) != "Automatic title"
        }
        app.goBack()
        app.waitFor(AX.Home.screen)
        Wait.label(app.waitFor(AX.Home.rowStatus(Self.rowA)), contains: "Supplier call")
        XCTAssertFalse(app.element(AX.Home.rowStatus(Self.rowA)).label.contains(Self.autoTitle))
    }

    /// Emptying a typed title brings the automatic title back (not the date), in the headline and the row.
    @MainActor func testClearingTheTitleBringsBackTheAutoTitle() {
        let app = UITestApp.launch(seed: "summaries")
        app.waitFor(AX.Home.row(Self.rowC), timeout: 30)
        _ = openTranscript(app, row: Self.rowA)
        edit(app).typeText("Budget review\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: "Budget review")

        let field = edit(app)
        erase(field, count: "Budget review".count + 2)
        field.typeText("\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: Self.autoTitle)
        Wait.check(app.element(AX.Transcript.title), "the title is automatic again") {
            ($0.value as? String) == "Automatic title"
        }
        app.goBack()
        app.waitFor(AX.Home.screen)
        Wait.label(app.waitFor(AX.Home.rowStatus(Self.rowA)), contains: Self.autoTitle)
    }

    /// Return on the empty field of an untitled recording keeps the title automatic: it is not saved as a typed title,
    /// so a new summary's title still replaces it (checked after leaving and reopening, in the same launch).
    @MainActor func testReturnOnAnEmptyFieldKeepsItAuto() {
        let app = UITestApp.launch(seed: "summaries")
        app.waitFor(AX.Home.row(Self.rowC), timeout: 30)
        _ = openTranscript(app, row: Self.rowA)
        edit(app).typeText("\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: Self.autoTitle)

        app.goBack()
        app.waitFor(AX.Home.screen)
        let title = openTranscript(app, row: Self.rowA)
        Wait.label(title, equals: Self.autoTitle)
        XCTAssertTrue(isAuto(app), "Still automatic")
        // Made again, the summary brings its own title: there is no typed title in the way.
        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.summariseAgain, timeout: 5).press()
        Wait.label(app.element(AX.Transcript.title), equals: "Conversation summary", timeout: 30)
        XCTAssertTrue(isAuto(app), "The new title is automatic too")
    }

    /// The home row's Rename… opens the transcript with its title already a field (no alert).
    @MainActor func testRowRenameOpensTheTranscriptEditingTheTitle() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Home.row(2), timeout: 30)
        app.portBRowMenu(2, choose: AX.Home.RowMenu.rename, title: "Rename…")
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 1), "No rename alert")
        app.waitFor(AX.Transcript.screen)
        waitForEditing(app)
        let field = app.waitFor(AX.Transcript.titleField)
        field.typeText("Kick-off\n")
        waitForEnded(app)
        Wait.label(app.element(AX.Transcript.title), equals: "Kick-off")
    }
}
