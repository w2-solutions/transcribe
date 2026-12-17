import XCTest

/// The iPhone Search tab of the redesign (tranche 2.3; board A2-iPhone-Search; `home-timeline.md` "Search tab as
/// built"), on the canvas seed with the clock at Wed 16 Dec 2026 3:30 pm: spaces Work, Personal, Footy club,
/// Renovation; tags Clients, Health, Home, Ideas; "Physio appointment" (today, Personal, Health), "Site handover with
/// Karan" (yesterday, Work, Clients; its transcript says "surveyor"), "Weekly sync", "Kitchen tiles with Sam", "Footy club
/// committee"; and Sam's shared copy "Quote for the deck" (today 11:05 am; "hardwood or composite").
final class SearchTabRedesignTests: FlowTestCase {
    @MainActor private func openSearch(file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "canvas"])
        // TabShell draws its own bar (no system tab bar): the tab by its id.
        app.waitFor(AX.Tabs.search, timeout: 20, file: file, line: line).press()
        app.waitFor(AX.Search.offers, timeout: 10, file: file, line: line)
        return app
    }

    /// The field at the bottom, focused.
    @MainActor private func field(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let field = app.element(AX.Search.bottomField)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The search field shows", file: file, line: line)
        field.press()
        return field
    }

    /// The first result whose title reads `title`, looked for among the first `limit` results.
    @MainActor private func result(_ app: XCUIApplication, titled title: String, limit: Int = 8) -> Int? {
        for i in 0..<limit {
            let t = app.element(AX.Search.resultTitle(i))
            guard t.waitForExistence(timeout: i == 0 ? 10 : 1) else { return nil }
            if t.label.contains(title) { return i }
        }
        return nil
    }

    /// Before typing: the board's five sections, with their pills.
    @MainActor func testTheSectionsShowBeforeTyping() {
        let app = openSearch()
        for kind in ["spaces", "people", "tags", "when", "whose"] {
            app.waitFor(AX.Search.heading(kind))
        }
        Wait.label(app.waitFor(AX.Search.space(0)), contains: "Work")
        Wait.label(app.waitFor(AX.Search.space(3)), contains: "Renovation")
        app.waitFor(AX.Search.personItem(0))
        app.waitFor(AX.Search.tagItem(0))
        app.scrollTo(AX.Search.dateItem("today"))
        app.waitFor(AX.Search.monthMenu)
        app.waitFor(AX.Search.timeMenu)
        app.waitFor(AX.Search.customRange)
        app.scrollTo(AX.Search.whoseMine)
        app.waitFor(AX.Search.whoseShared)
        XCTAssertFalse(app.element(AX.Search.result(0)).exists, "No results before anything is chosen")
    }

    /// A space pill adds a chip and shows that space's recordings, never the shared copy; removing the chip brings the
    /// sections back.
    @MainActor func testASpacePillShowsItsRecordingsAndTheChipTakesItOff() {
        let app = openSearch()
        app.waitFor(AX.Search.space(0)).press()                     // Work
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "Work")
        app.waitFor(AX.Search.results)
        XCTAssertNotNil(result(app, titled: "Site handover with Karan"), "Work holds the site handover")
        XCTAssertNil(result(app, titled: "Physio appointment"), "Personal's recording is left out")
        XCTAssertNil(result(app, titled: "Quote for the deck"), "A shared copy is in no space")
        app.element(AX.Search.chip(0)).press()
        app.waitFor(AX.Search.offers)
        app.waitForGone(AX.Search.chip(0))
    }

    /// Typing a word in a transcript finds the recording, with the match in an excerpt; opening it opens its
    /// transcript.
    @MainActor func testAWordFindsTheRecordingWithItsExcerpt() {
        let app = openSearch()
        field(app).typeText("surveyor")
        guard let i = result(app, titled: "Site handover with Karan") else {
            return XCTFail("The site handover is found")
        }
        Wait.label(app.waitFor(AX.Search.resultExcerpt(i)), contains: "surveyor")
        app.element(AX.Search.resultTitle(i)).press()
        app.waitFor(AX.Transcript.screen, timeout: 10)
    }

    /// A word in Sam's shared copy finds it, marked "From Sam"; opening it opens the shared transcript.
    @MainActor func testAWordFindsTheSharedCopy() {
        let app = openSearch()
        field(app).typeText("composite")
        guard let i = result(app, titled: "Quote for the deck") else {
            return XCTFail("Sam's shared copy is found")
        }
        Wait.label(app.waitFor(AX.Search.resultSender(i)), contains: "From Sam")
        app.element(AX.Search.resultTitle(i)).press()
        app.waitFor(AX.SharedTranscript.screen, timeout: 10)
    }

    /// Whose → Mine leaves the shared copy out; Shared with me shows only it.
    /// Scrolls `id` up until it is clear of the search field at the bottom: XCUITest calls a pill under the field
    /// hittable, and the tap then lands on the field (G3, 2026-12-16).
    @MainActor private func showAboveField(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let e = app.scrollTo(id)
        let field = app.element(AX.Search.bottomField)
        for _ in 0..<4 where field.exists && e.frame.maxY > field.frame.minY - 8 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -150)))
        }
        return e
    }

    @MainActor func testWhoseChoosesMineOrShared() {
        let app = openSearch()
        showAboveField(app, AX.Search.whoseShared).press()
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "Shared with me")
        XCTAssertNotNil(result(app, titled: "Quote for the deck"))
        app.assertCount(1, of: AX.Search.result)
        app.waitFor(AX.Search.clear).press()
        app.waitFor(AX.Search.offers)
        showAboveField(app, AX.Search.whoseMine).press()
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "Mine")
        XCTAssertNotNil(result(app, titled: "Physio appointment"))
        XCTAssertNil(result(app, titled: "Quote for the deck"), "Mine leaves the shared copy out")
    }

    /// A typed suggestion turns its words into a chip; "Manage tags…" opens the tag picker.
    @MainActor func testASuggestionBecomesAChipAndManageTagsOpensThePicker() {
        let app = openSearch()
        field(app).typeText("Clien")
        let suggestion = app.waitFor(AX.Search.suggestion(0))
        XCTAssertTrue(suggestion.label.contains("Clients"), "The Clients tag is suggested (\(suggestion.label))")
        suggestion.press()
        Wait.label(app.waitFor(AX.Search.chip(0)), contains: "Clients")
        XCTAssertNotNil(result(app, titled: "Site handover with Karan"), "Clients holds the site handover")
        app.waitFor(AX.Search.clear).press()
        app.waitFor(AX.Search.offers)
        app.scrollTo(AX.Search.manageTags).press()
        app.waitFor(AX.Tags.sheet)
    }
}
