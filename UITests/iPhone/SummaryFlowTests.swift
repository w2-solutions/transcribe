import XCTest

/// The transcript's Summary section (`summaries-ui.md`), with the `summaries` seed (home's order, newest first: E a
/// summary from a newer build, D declined, A ready with lists, B none, C a typed title and a stale summary; every
/// summary made on the Mac) and the fake language model (`TRANSCRIBE_LLM`; by default it is available and makes
/// "Conversation summary"). UI-test stores are in memory, so each launch starts from the seed.
final class SummaryFlowTests: FlowTestCase {
    /// Home's row indexes of the `summaries` seed (and `transcript:<n>` routes), newest first.
    enum Card {
        static let e = 0, d = 1, a = 2, b = 3, c = 4
    }

    static let aTitle = "Testing the transcription app"
    static let aOverview = "Liam and Karan checked whether the app remembers who is speaking."
    /// The fake model's title (`ScriptedTextGenerator.defaultReply`).
    static let fakeTitle = "Conversation summary"

    @MainActor private func launch(card: Int, llm: String? = nil, summaries: String? = nil, seed: String = "summaries",
                                   sync: String? = nil, toastHold: Int? = nil) -> XCUIApplication {
        var environment: [String: String] = [:]
        if let llm { environment["TRANSCRIBE_LLM"] = llm }
        if let summaries { environment["TRANSCRIBE_SUMMARIES"] = summaries }
        if let toastHold { environment["TRANSCRIBE_TOAST_HOLD"] = String(toastHold) }
        let app = UITestApp.launch(seed: seed, route: "transcript:\(card)", sync: sync, extraEnvironment: environment)
        app.waitFor(AX.Transcript.screen, timeout: 20)
        return app
    }

    @MainActor private func section(_ app: XCUIApplication, file: StaticString = #filePath,
                                    line: UInt = #line) -> XCUIElement {
        app.waitFor(AX.Transcript.Summary.section, timeout: 15, file: file, line: line)
    }

    /// A ready summary opens collapsed (the overview, Show more, and the provenance line, which shows collapsed too);
    /// Show more expands it to the lists, the owner and "Check important details…", and Show less collapses it again
    /// (the redesign of 2026-12-11).
    @MainActor func testSummaryCollapsedThenExpanded() {
        let app = launch(card: Card.a)
        Wait.value(section(app), equals: "ready")
        Wait.label(app.waitFor(AX.Transcript.Summary.overview), equals: Self.aOverview)
        let toggle = app.waitFor(AX.Transcript.Summary.toggle)
        Wait.value(toggle, equals: "Collapsed")
        Wait.label(toggle, equals: "Show more")
        XCTAssertFalse(app.element(AX.Transcript.Summary.point(0)).exists, "Collapsed: no key points")
        // The exact model and where, collapsed too; the reminder to check only with the whole summary.
        Wait.label(app.waitFor(AX.Transcript.Summary.madeOn), equals: "Made by Apple’s model on your Mac.")
        XCTAssertFalse(app.element(AX.Transcript.Summary.checkDetails).exists, "Collapsed: no reminder yet")
        // The section sits after the tags line, above the turns.
        let card = app.element(AX.Transcript.Summary.section)
        XCTAssertGreaterThan(card.frame.minY, app.element(AX.Transcript.tags).frame.minY)
        XCTAssertLessThan(card.frame.maxY, app.element(AX.Transcript.turn(0)).frame.minY + 1)
        // Show more sits under the overview.
        XCTAssertGreaterThan(toggle.frame.minY, app.element(AX.Transcript.Summary.overview).frame.minY)

        toggle.press()
        Wait.value(toggle, equals: "Expanded")
        Wait.label(toggle, equals: "Show less")
        Wait.label(app.waitFor(AX.Transcript.Summary.point(0)), contains: "The app labelled both voices by itself.")
        app.waitFor(AX.Transcript.Summary.point(2))
        XCTAssertFalse(app.element(AX.Transcript.Summary.point(3)).exists, "Three key points")
        Wait.label(app.waitFor(AX.Transcript.Summary.decision(0)), contains: "Keep testing with longer conversations.")
        let owned = app.waitFor(AX.Transcript.Summary.actionItem(0))
        Wait.label(owned, contains: "Try a longer recording — Karan")
        Wait.label(app.waitFor(AX.Transcript.Summary.actionItem(1)), contains: "Check the speaker labels")
        XCTAssertFalse(app.element(AX.Transcript.Summary.actionItem(1)).label.contains("—"), "No owner, no dash")
        // Show less comes at the end of the content, after the last action item.
        XCTAssertGreaterThan(toggle.frame.minY, app.element(AX.Transcript.Summary.actionItem(1)).frame.minY)
        Wait.label(app.scrollTo(AX.Transcript.Summary.checkDetails), equals: "Check important details in the transcript.")
        Wait.label(app.element(AX.Transcript.Summary.madeOn), equals: "Made by Apple’s model on your Mac.")
        XCTAssertFalse(app.element(AX.Transcript.Summary.partial).exists, "A whole summary has no partial note")

        // The open lists reach under the player and the ask field, which would take the tap: scroll Show less clear of them.
        app.swipeUp(velocity: .slow)
        app.scrollTo(AX.Transcript.Summary.toggle, up: false).press()
        Wait.value(toggle, equals: "Collapsed")
        app.waitForGone(AX.Transcript.Summary.point(0))
        app.waitForGone(AX.Transcript.Summary.checkDetails)

        // The header's chevron opens it too. (A's overview fits in two lines, so it is whole, selectable text that a
        // tap does not toggle; only an overview cut at three lines expands on a tap: `SummarySection.overviewText`.)
        app.scrollTo(AX.Transcript.Summary.header, up: false).press()
        Wait.value(toggle, equals: "Expanded")
        app.waitFor(AX.Transcript.Summary.point(0))
    }

    /// The provenance line is the "Summarise again with" menu: this iPhone's ready models (the fake's Apple row), none
    /// checked for a summary made on the Mac; choosing one makes the summary again with it, and the line then names
    /// this iPhone with the model checked.
    @MainActor func testSummariseAgainWithFromTheProvenanceLine() {
        let app = launch(card: Card.a, llm: "lingering")
        let section = self.section(app)
        Wait.value(section, equals: "ready")
        let line = app.waitFor(AX.Transcript.Summary.madeOn)
        Wait.label(line, equals: "Made by Apple’s model on your Mac.")
        line.press()
        // Inside an iOS menu an item's identifier does not reach the accessibility tree (its label does; G3b).
        let byID = app.element(AX.Transcript.Summary.model(0))
        let model = byID.waitForExistence(timeout: 2) ? byID : app.buttons["Apple’s model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 5), "the provenance menu lists this iPhone's ready model")
        XCTAssertTrue(model.label.contains("Apple’s model"), model.label)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'model' AND NOT (label BEGINSWITH 'Made by')")).count, 1,
                       "Only this iPhone's ready model")
        model.press()
        Wait.value(section, equals: "updating", timeout: 5)
        XCTAssertTrue(app.element(AX.Transcript.Summary.overview).exists, "The summary stays while it updates")
        // While it is made again the line is plain text: no menu to open.
        Wait.value(section, equals: "ready", timeout: 60)
        Wait.label(app.waitFor(AX.Transcript.Summary.madeOn), equals: "Made by Apple’s model on this iPhone.")
    }

    /// A recording without a summary is summarised while its transcript is open: "Summarising…", then the summary,
    /// whose automatic title the headline shows.
    @MainActor func testSummarisingThenReady() {
        let app = launch(card: Card.b, llm: "slow")
        let status = app.waitFor(AX.Transcript.Summary.status, timeout: 15)
        Wait.value(status, equals: "summarising", timeout: 30)
        Wait.label(status, contains: "Summarising…")
        Wait.value(section(app), equals: "ready", timeout: 60)
        app.waitFor(AX.Transcript.Summary.overview)
        XCTAssertFalse(app.element(AX.Transcript.Summary.status).exists, "No status once it is ready")
        Wait.label(app.waitFor(AX.Transcript.title), equals: Self.fakeTitle)
    }

    /// No Summary section while the recording processes, nor during the completing hold, even with automatic summaries
    /// off (whose line every ready recording shows): the processing card is the one status place.
    @MainActor func testNoSectionWhileProcessing() {
        // Held at separating: no section. The recording is not ready, so its status is `.none` and nothing would show
        // wherever the section sat; this half checks the status, not the view's gate (the second half does).
        let held = UITestApp.launch(seed: "processingHeld", script: "holdAtSeparating", route: "transcript:latest",
                                    extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"])
        held.waitFor(AX.Transcript.screen, timeout: 20)
        held.waitFor(AX.Processing.card)
        XCTAssertFalse(held.element(AX.Transcript.Summary.section).waitForExistence(timeout: 3),
                       "No Summary section while processing")
        held.terminate()

        // A new recording, with the completing hold stretched to 8 s (`TRANSCRIBE_COMPLETING_HOLD`; 0.8 s otherwise,
        // shorter than one query on a simulator). The card goes exactly when the hold ends, so the samples taken in
        // the card's last 6 s fall inside the hold (a query takes about a second, hence the margin), when the
        // recording is ready and its status known (`off`): the section must be absent in every sample, and at least
        // one must fall in that window. Then the off line shows.
        let app = UITestApp.launch(seed: "empty", script: "newVoices",
                                   extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_COMPLETING_HOLD": "8"])
        app.waitFor(AX.Home.recordKey, timeout: 20).press()
        app.waitFor(AX.Recording.screen)
        Wait.label(app.element(AX.Recording.liveText), contains: "Karan", timeout: 5)
        app.element(AX.Recording.stopButton).press()
        app.waitFor(AX.Transcript.screen)
        let panel = app.waitFor(AX.Processing.card, timeout: 10)
        let section = app.element(AX.Transcript.Summary.section)
        var samples: [Date] = []
        let deadline = Date().addingTimeInterval(90)
        while panel.exists, Date() < deadline {
            let shown = section.exists
            let stillPanel = panel.exists
            guard stillPanel else { break }
            XCTAssertFalse(shown, "No Summary section while the processing card shows")
            samples.append(Date())
        }
        XCTAssertFalse(panel.exists, "The processing card went")
        let gone = Date()
        XCTAssertTrue(samples.contains { gone.timeIntervalSince($0) <= 6 },
                      "A sample fell inside the completing hold (samples: \(samples.map { gone.timeIntervalSince($0) }))")
        app.waitFor(AX.Transcript.speakers, timeout: 15)
        Wait.value(self.section(app), equals: "off")
        let status = app.waitFor(AX.Transcript.Summary.status)
        Wait.label(status, equals: "Automatic summaries are off.")
        Wait.label(app.waitFor(AX.Transcript.Summary.action), equals: "Summarise")
    }

    /// An iPhone that can't run Apple’s model, with sync on and the Mac's device record known: a recording without a
    /// summary waits for the Mac, saying when it was last active, from the first frame.
    @MainActor func testWaitingForMacOnAnIneligiblePhone() {
        let app = launch(card: Card.b, llm: "ineligible", sync: "summaryWaitingForMac")
        Wait.value(section(app), equals: "waiting")
        let status = app.waitFor(AX.Transcript.Summary.status)
        Wait.value(status, equals: "waiting")
        Wait.label(status, equals: "Apple’s model on your Mac will make this summary when Transcribe is open there; last active 2 hours ago.")
        XCTAssertFalse(app.element(AX.Transcript.Summary.action).exists, "Nothing to press: the Mac makes it")
        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.rename, timeout: 5)
        XCTAssertFalse(app.element(AX.Transcript.Menu.summariseAgain).exists, "This iPhone can't summarise")
    }

    /// A summary the Mac made arrives with the library: B shows it and its title; A, still without one, says the Mac
    /// (active 5 minutes ago) will make it soon.
    @MainActor func testSummaryArrivesFromMac() {
        let app = UITestApp.launch(seed: "empty", sync: "summaryFromMac", extraEnvironment: ["TRANSCRIBE_LLM": "ineligible"])
        app.portBWaitForHome()
        app.waitFor(AX.Home.row(2), timeout: 30)
        Wait.label(app.waitFor(AX.Home.rowTitle(1)), equals: "Trying out the transcription app", timeout: 30)
        app.portBOpenRow(1)
        Wait.value(section(app), equals: "ready")
        Wait.label(app.waitFor(AX.Transcript.Summary.overview),
                   equals: "Liam checked with Karan that the transcription app works.")
        Wait.label(app.waitFor(AX.Transcript.title), equals: "Trying out the transcription app")

        app.goBack()
        app.waitFor(AX.Home.screen)
        app.portBOpenRow(0)
        let status = app.waitFor(AX.Transcript.Summary.status, timeout: 15)
        Wait.value(status, equals: "making")
        Wait.label(status, equals: "Apple’s model on your Mac will make this summary soon.")
    }

    /// The model refuses: the declined line, with Try again (this iPhone can run the model). Pressing it leaves the same
    /// screen (a second decline is not written, and a declined status shows no progress), so this test cannot see the
    /// retry run: `SummaryJobsTests.tryAgainOnADeclineMadeHereRunsTheModelAgain` shows that `summariseNow` runs the
    /// model again for a decline made here, and `testOffOffersSummarise` that the section's button calls it.
    @MainActor func testRefusedOffersTryAgain() {
        let app = launch(card: Card.b, llm: "refuse")
        Wait.value(section(app), equals: "declined", timeout: 20)
        let status = app.waitFor(AX.Transcript.Summary.status)
        Wait.label(status, equals: "The model wouldn’t summarise this conversation.")
        let tryAgain = app.waitFor(AX.Transcript.Summary.action)
        Wait.label(tryAgain, equals: "Try again")
        tryAgain.press()
        // It refuses again: the same line and button stay.
        Wait.value(section(app), equals: "declined", timeout: 20)
        Wait.label(app.waitFor(AX.Transcript.Summary.action), equals: "Try again")
        XCTAssertFalse(app.element(AX.Transcript.Summary.overview).exists, "A declined summary has no text")
        // Copy summary needs a ready summary.
        app.waitFor(AX.Transcript.copyButton).press(forDuration: 1.0)
        app.waitFor(AX.Transcript.CopyMenu.textOnly, timeout: 5)
        XCTAssertFalse(app.element(AX.Transcript.CopyMenu.summary).exists, "No Copy summary without a summary")
    }

    /// Automatic summaries off: the line says so and Summarise makes this one.
    @MainActor func testOffOffersSummarise() {
        let app = launch(card: Card.b, summaries: "off")
        Wait.value(section(app), equals: "off")
        Wait.label(app.waitFor(AX.Transcript.Summary.status), equals: "Automatic summaries are off.")
        let summarise = app.waitFor(AX.Transcript.Summary.action)
        Wait.label(summarise, equals: "Summarise")
        summarise.press()
        Wait.value(section(app), equals: "ready", timeout: 30)
        app.waitFor(AX.Transcript.Summary.overview)
        Wait.label(app.waitFor(AX.Transcript.title), equals: Self.fakeTitle)
        expectMadeOnThisIPhone(app)
    }

    /// ⋯ Summarise again remakes a ready summary on this iPhone: "Updating…" in the header while the old one stays, then
    /// the new summary, its automatic title, and "Made on this iPhone" (the view's own device id). While it is being
    /// made the menu does not offer it; once it has ended the menu offers it again. (`TRANSCRIBE_LLM=lingering` keeps
    /// the remake running about 8 s, long enough to open the menu during it; a model that never answers would keep
    /// its spinner turning and XCUITest waiting for the app to settle.)
    @MainActor func testSummariseAgainFromTheMenu() {
        let app = launch(card: Card.a, llm: "lingering")
        let section = self.section(app)
        Wait.value(section, equals: "ready")
        Wait.label(app.waitFor(AX.Transcript.title), equals: Self.aTitle)
        app.waitFor(AX.Transcript.moreButton).press()
        // Inside ⋯'s "AI" submenu since the glass build of 2026-12-19 (`transcript.menu.ai`).
        app.waitFor(AX.Transcript.Menu.ai, timeout: 5).press()
        let again = app.waitFor(AX.Transcript.Menu.summariseAgain, timeout: 5)
        Wait.label(again, equals: "Summarise again")
        again.press()
        Wait.value(section, equals: "updating", timeout: 5)
        Wait.label(app.waitFor(AX.Transcript.Summary.status), equals: "Updating…")
        XCTAssertTrue(app.element(AX.Transcript.Summary.overview).exists, "The summary stays while it updates")

        // Not offered while it is being made.
        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.rename, timeout: 5)
        XCTAssertEqual(section.value as? String, "updating", "Still being made while the menu is open")
        XCTAssertFalse(app.element(AX.Transcript.Menu.summariseAgain).exists, "Not offered while it is being made")
        closeMoreMenu(app)

        Wait.value(section, equals: "ready", timeout: 60)
        Wait.check(app.waitFor(AX.Transcript.Summary.overview), "the overview is the new one") {
            $0.label != Self.aOverview
        }
        Wait.label(app.waitFor(AX.Transcript.title), equals: Self.fakeTitle, timeout: 10)
        // Offered again once it has ended.
        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.rename, timeout: 5)
        app.waitFor(AX.Transcript.Menu.ai, timeout: 5).press()
        XCTAssertTrue(app.element(AX.Transcript.Menu.summariseAgain).waitForExistence(timeout: 5),
                      "Offered again once the remake has ended")
        closeMoreMenu(app)
        // Made here: the provenance names this iPhone.
        expectMadeOnThisIPhone(app)
    }

    /// Closes the ⋯ menu: Rename… then Return on the empty field changes nothing (the title stays automatic).
    @MainActor private func closeMoreMenu(_ app: XCUIApplication) {
        app.element(AX.Transcript.Menu.rename).press()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "The title field took the focus")
        app.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "The edit ended")
    }

    /// Reads where a ready summary made on this iPhone was made: the provenance line shows collapsed too.
    @MainActor private func expectMadeOnThisIPhone(_ app: XCUIApplication, file: StaticString = #filePath,
                                                   line: UInt = #line) {
        Wait.label(app.scrollTo(AX.Transcript.Summary.madeOn), equals: "Made by Apple’s model on this iPhone.",
                   file: file, line: line)
    }

    /// A summary declined on another device, which this iPhone can't retry, and one from a newer version.
    @MainActor func testDeclinedAndNewerFromAnotherDevice() {
        let app = launch(card: Card.d, llm: "ineligible")
        Wait.value(section(app), equals: "declined")
        Wait.label(app.waitFor(AX.Transcript.Summary.status),
                   equals: "The model wouldn’t summarise this conversation.")
        XCTAssertFalse(app.element(AX.Transcript.Summary.action).exists, "This iPhone can't try again")

        app.goBack()
        app.waitFor(AX.Home.screen)
        app.portBOpenRow(Card.e)
        Wait.value(section(app), equals: "newer")
        Wait.label(app.waitFor(AX.Transcript.Summary.status), equals: "Update Transcribe to read this summary.")
        XCTAssertFalse(app.element(AX.Transcript.Summary.overview).exists)
        app.waitFor(AX.Transcript.copyButton).press(forDuration: 1.0)
        app.waitFor(AX.Transcript.CopyMenu.textOnly, timeout: 5)
        XCTAssertFalse(app.element(AX.Transcript.CopyMenu.summary).exists, "A summary this build can't read isn't copied")
    }

    /// The Copy menu's Copy summary: the toast, and the title then the summary on the clipboard (read by pasting into
    /// the Search tab's field).
    @MainActor func testCopySummaryFromTheCopyMenu() {
        // The toast shows for 2 s, and the tap's idle wait plus the first look took 1.6 to 2 s on a simulator clone
        // (F1, 2026-12-04: the read sometimes began after the toast had gone and failed with "Failed to get matching
        // snapshot"), so this launch holds toasts 10 s (`TRANSCRIBE_TOAST_HOLD`, UI tests only).
        let app = launch(card: Card.a, toastHold: 10)
        Wait.value(section(app), equals: "ready")
        app.waitFor(AX.Transcript.copyButton).press(forDuration: 1.0)
        let copy = app.waitFor(AX.Transcript.CopyMenu.summary, timeout: 5)
        Wait.label(copy, equals: "Copy summary")
        copy.press()
        Wait.label(app.element(AX.Transcript.copiedToast), equals: "Summary copied", timeout: 5)

        app.goBack()
        app.waitFor(AX.Home.screen)
        app.portBOpenSearch()
        let pasted = app.pastedText(into: app.element(AX.Search.bottomField))
        // A search field holds one line: the blocks run together, title first.
        XCTAssertTrue(pasted.hasPrefix(Self.aTitle), "The title comes first: \(pasted)")
        XCTAssertTrue(pasted.contains("Liam and Karan checked"), "Then the overview: \(pasted)")
    }

    /// O1 (2026-12-03, at Liam's request): a home row's line 2 is the summary's overview when a ready summary exists
    /// (A, and C's stale one), else the transcript's start (B none, D declined, E newer: no overview element); in
    /// Search a keyword excerpt still wins. Then, with summaries on and the `lingering` model, B's row first shows the
    /// transcript's start and redraws with the new overview once its summary is made.
    @MainActor func testLibraryRowsShowTheOverview() {
        let app = UITestApp.launch(seed: "summaries", extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"])
        app.portBWaitForHome()
        Wait.label(app.waitFor(AX.Home.rowPreview(Card.a), timeout: 20), equals: "Summary: " + Self.aOverview)
        Wait.label(app.scrollTo(AX.Home.rowPreview(Card.c)), equals: "Summary: Liam went through last week's list.")
        for card in [Card.b, Card.d, Card.e] {
            app.waitFor(AX.Home.row(card))
            XCTAssertFalse(app.element(AX.Home.rowPreview(card)).exists, "Row \(card) shows the transcript's start")
        }

        app.portBOpenSearch()
        let field = app.element(AX.Search.bottomField)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The search field shows")
        field.press()
        field.typeText("remembers")
        app.assertCount(1, of: AX.Search.result)
        Wait.label(app.waitFor(AX.Search.resultExcerpt(0)), contains: "remembers")
        XCTAssertFalse(app.element(AX.Search.resultPreview(0)).exists, "The keyword excerpt wins over the overview")
        app.terminate()

        // Summaries on: B (no summary) is summarised by the fake model while its row is on screen, and the row redraws
        // with the new overview. `lingering` (8 s a call, and a summary takes at least two: the notes and the draft)
        // keeps the summary from arriving before home first draws B, so the row starts with the transcript's start and
        // the test covers a summary that arrives while the row shows (made here, or synced from the Mac).
        let on = UITestApp.launch(seed: "summaries", extraEnvironment: ["TRANSCRIBE_LLM": "lingering"])
        on.portBWaitForHome()
        on.waitFor(AX.Home.row(Card.b), timeout: 20)
        XCTAssertFalse(on.element(AX.Home.rowPreview(Card.b)).exists, "B's row starts without an overview")
        Wait.label(on.waitFor(AX.Home.rowPreview(Card.b), timeout: 90), contains: "Summary: ")
        Wait.label(on.element(AX.Home.rowPreview(Card.a)), equals: "Summary: " + Self.aOverview)
    }
}
