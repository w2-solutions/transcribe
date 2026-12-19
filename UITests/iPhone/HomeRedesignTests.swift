import XCTest

/// The iPhone's new home (redesign of 2026-12-16; board Main; `home-timeline.md`), on the canvas seed
/// at 2026-12-16 3:30 pm (a Wednesday). Rows, newest first: 0 "Physio appointment" (today, Personal, asks "Is this
/// Priya?"), 1 "Site handover with Karan", 2 "Weekly sync" (both Work, yesterday), 3 "Kitchen tiles with Sam"
/// (Renovation, yesterday), 4 "Footy club committee" (six days ago, last week). With `TRANSCRIBE_SHARING=canvas`
/// Sam's "Quote for the deck" (today 11:05 am) is row 1 and the others move down one.
final class HomeRedesignTests: FlowTestCase {
    @MainActor private func launch(sharing: Bool = false) -> XCUIApplication {
        var environment = ["TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_TOAST_HOLD": "8"]
        if sharing { environment["TRANSCRIBE_SHARING"] = "canvas" }
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00", extraEnvironment: environment)
        app.waitFor(AX.Home.screen, timeout: 60)
        return app
    }

    /// The shell: four tabs and the record key; home's first rows under "Today" and "Yesterday".
    @MainActor func testTheShellAndTheTimeline() {
        let app = launch()
        for id in [AX.Tabs.bar, AX.Tabs.recordings, AX.Tabs.people, AX.Tabs.search, AX.Tabs.settings,
                   AX.Home.recordKey, AX.Home.more] {
            app.waitFor(id)
        }
        Wait.label(app.waitFor(AX.Home.rowTitle(0), timeout: 30), contains: "Physio appointment")
        Wait.value(app.element(AX.Home.row(0)), equals: "recording")
        Wait.value(app.waitFor(AX.Home.section(0)), equals: "Today")
        Wait.value(app.waitFor(AX.Home.section(1)), equals: "Yesterday")
        Wait.label(app.waitFor(AX.Home.rowTitle(1)), contains: "Site handover with Karan")
    }

    /// The headings are always relative (Group by went on 2026-12-17): "Today", "Yesterday", then "Last week" for the
    /// committee six days ago (Thu 10 Dec), each with its count.
    @MainActor func testRelativeHeadings() {
        let app = launch()
        Wait.value(app.waitFor(AX.Home.section(0), timeout: 30), equals: "Today")
        Wait.value(app.waitFor(AX.Home.section(1)), equals: "Yesterday")
        Wait.value(app.scrollTo(AX.Home.section(2)), equals: "Last week")
        XCTAssertFalse(app.element("home.groupBy").exists, "No Group by control")
    }

    /// The inline ask: Yes names the voice, shows the naming payoff toast ("Priya · … turns labelled. …", which
    /// replaced "Saved as Priya" in the glass build of 2026-12-19), and the ask goes.
    @MainActor func testAskYesSavesTheName() {
        let app = launch()
        app.waitFor(AX.Home.rowAsk(0), timeout: 30)
        app.waitFor(AX.Home.rowAskYes(0)).press()
        Wait.until(app.waitFor(AX.NamingCoach.payoffToast), "value CONTAINS %@ OR label CONTAINS %@", "Priya", "Priya")
        XCTAssertFalse(app.element(AX.Home.askToast).exists, "The payoff toast replaces “Saved as Priya”")
        app.waitForGone(AX.Home.rowAsk(0))
        XCTAssertFalse(app.element(AX.Home.askUndo).exists, "No Undo after Yes or No")
    }

    /// Choosing Work in the switcher shows Work's two recordings only, with no space names in the gutter.
    @MainActor func testASpaceShowsItsOwnRecordings() {
        let app = launch()
        app.waitFor(AX.Spaces.switcherItem("work"), timeout: 30).press()
        Wait.label(app.waitFor(AX.Home.rowTitle(0)), contains: "Site handover with Karan")
        Wait.label(app.waitFor(AX.Home.rowTitle(1)), contains: "Weekly sync")
        app.assertCount(2, of: AX.Home.row)
        XCTAssertFalse(app.element(AX.Home.rowSpace(0)).exists, "A space's own list names no space")
        app.waitFor(AX.Spaces.switcherAll).press()
        Wait.label(app.waitFor(AX.Home.rowTitle(0)), contains: "Physio appointment")
    }

    /// A shared copy is in the timeline under All, outlined, from Sam; Show → Mine leaves it out.
    @MainActor func testASharedCopyAndShowMine() {
        let app = launch(sharing: true)
        Wait.value(app.waitFor(AX.Home.row(1), timeout: 30), equals: "shared")
        Wait.label(app.waitFor(AX.Home.rowTitle(1)), contains: "Quote for the deck")
        Wait.label(app.element(AX.Home.rowStatus(1)), contains: "From Sam")
        app.waitFor(AX.Home.more).press()
        app.buttons["Show"].firstMatch.press()
        app.buttons["Mine"].firstMatch.press()
        Wait.label(app.waitFor(AX.Home.rowTitle(1)), contains: "Site handover with Karan")
        Wait.value(app.element(AX.Home.row(1)), equals: "recording")
    }

    /// Opening a row pushes its transcript without the tab bar; back brings the bar; another tab keeps its own stack
    /// and choosing Recordings again shows home.
    @MainActor func testTabsAndTheTranscript() {
        let app = launch()
        app.waitFor(AX.Home.rowStatus(1), timeout: 30).press()
        app.waitForGone(AX.Tabs.bar)
        app.goBack()
        app.waitFor(AX.Tabs.bar)
        app.waitFor(AX.Tabs.people).press()
        app.waitFor(AX.People.screen)
        app.waitFor(AX.Tabs.recordings).press()
        XCTAssertTrue(app.element(AX.Home.screen).waitForExistence(timeout: 10))
        Wait.label(app.waitFor(AX.Home.rowTitle(0)), contains: "Physio appointment")
    }
}
