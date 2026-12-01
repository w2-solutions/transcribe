import XCTest

/// Round 3: the list column's search by person, tag, date, time of day and keyword (the `library` seed: A and B on Wed
/// 18 Nov in the afternoon with Liam and Karan, A tagged Work, B Work and Ideas; C on Tue 17 Nov at 09:02 with Liam and
/// an unnamed voice, no tag). Compiled, never run by agents (Mac UI tests take over the screen).
final class MacSearchTests: FlowTestCase {
    @MainActor private func launchLibrary() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.waitFor(AX.Library.card(2))
        return app
    }

    /// ⌘F focuses the field and shows the filter row.
    @MainActor private func focusSearch(_ app: XCUIApplication) -> XCUIElement {
        let field = app.waitFor(AX.Mac.recordingSearch)
        app.shortcut("f")
        Wait.check(field, "the search field to take focus") { $0.hasKeyboardFocusValue }
        app.waitFor(AX.Search.filterRow)
        return field
    }

    /// Person ▸ Karan narrows to A and B; the chip removes him again.
    @MainActor func testPersonFilterFromTheMenu() {
        let app = launchLibrary()
        _ = focusSearch(app)
        app.chooseFromPlainMenu(AX.Search.personButton, item: "Karan", id: AX.Search.personItem(1))
        app.assertCount(2, of: AX.Library.card)
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "Karan")
        app.element(AX.Search.chip(0)).click()
        app.assertCount(3, of: AX.Library.card)
    }

    /// Tag ▸ Ideas inside All Recordings; inside the sidebar's Work the Work item is checked and cannot be turned off.
    @MainActor func testTagFilterAndTheSidebarScope() {
        let app = launchLibrary()
        _ = focusSearch(app)
        app.chooseFromPlainMenu(AX.Search.tagButton, item: "💡 Ideas", id: AX.Search.tagItem(0))
        app.assertCount(1, of: AX.Library.card)
        app.waitFor(AX.Search.clear).click()
        app.assertCount(3, of: AX.Library.card)

        app.selectSidebarTag(named: "Work")
        app.assertCount(2, of: AX.Library.card)
        _ = focusSearch(app)
        app.chooseFromPlainMenu(AX.Search.whenButton, item: "Yesterday", id: AX.Search.dateItem("yesterday"))
        // C is from yesterday but carries no tag: nothing in Work.
        app.waitFor(AX.Library.noResults)
        app.waitFor(AX.Search.clearFilters).click()
        app.assertCount(2, of: AX.Library.card)
    }

    /// Typing "with kar", ↓ highlights Karan, Return makes the chip; Esc clears the text, then leaves the field.
    @MainActor func testSuggestionsWithTheKeyboard() {
        let app = launchLibrary()
        let field = focusSearch(app)
        field.typeText("with kar")
        Wait.label(app.waitFor(AX.Search.suggestion(0)), contains: "Karan")
        field.typeKey(.downArrow, modifierFlags: [])
        Wait.until(app.element(AX.Search.suggestion(0)), "isSelected == true", timeout: 5, "↓ highlights Karan")
        field.typeKey(.return, modifierFlags: [])
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "Karan")
        app.waitForGone(AX.Search.suggestions)

        // Delete in the empty field removes the last chip.
        field.typeKey(.delete, modifierFlags: [])
        app.waitForGone(AX.Search.chip(0))

        field.typeText("zzz")
        app.waitFor(AX.Library.noResults)
        field.typeKey(.escape, modifierFlags: [])
        app.assertCount(3, of: AX.Library.card)
        field.typeKey(.escape, modifierFlags: [])
        Wait.check(field, "the field to let go of the focus") { !$0.hasKeyboardFocusValue }
    }

    /// A keyword shows the excerpt; selecting the row opens its transcript with Find on the keyword.
    @MainActor func testKeywordExcerptOpensFindAtTheMatch() {
        let app = launchLibrary()
        let field = focusSearch(app)
        field.typeText("captions")
        app.assertCount(1, of: AX.Library.card)
        Wait.label(app.waitFor(AX.Library.cardExcerpt(0)), contains: "captions")
        app.openCard(0)
        let find = app.waitFor(AX.Transcript.searchField, timeout: 5)
        Wait.check(find, "Find to show the keyword") { ($0.value as? String) == "captions" }
    }

    /// When ▸ Custom range…: Apply keeps the last seven days (12 to 18 Nov): all three.
    @MainActor func testCustomRange() {
        let app = launchLibrary()
        _ = focusSearch(app)
        app.chooseFromPlainMenu(AX.Search.whenButton, item: "Custom range…", id: AX.Search.customRange)
        app.button(AX.Search.customApply, title: "Apply").click()
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "12 to 18 November")
        app.assertCount(3, of: AX.Library.card)
    }
}

/// Round 3 (A) on the Mac: every turn's colour bar.
final class MacTranscriptColourTests: FlowTestCase {
    @MainActor func testEveryTurnHasItsSpeakersColourBar() {
        let app = UITestApp.launch(seed: "library")
        app.waitFor(AX.Mac.main, timeout: 20)
        app.openCard(2)
        app.waitFor(AX.Transcript.turn(0))
        Wait.check(app.waitFor(AX.Transcript.turnBar(0)), "Liam's bar is cyan") { ($0.value as? String) == "Cyan" }
        Wait.check(app.waitFor(AX.Transcript.turnBar(2)), "Liam's later turn too") { ($0.value as? String) == "Cyan" }
        app.waitFor(AX.Transcript.turnBar(1))
    }
}
