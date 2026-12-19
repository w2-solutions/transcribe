import XCTest

/// The Mac's home (redesign of 2026-12-16, board A2-Mac; `home-timeline-built.md` "Mac home as built"), the only home
/// since the swap, on the canvas seed at a fixed clock (Wed 16 Dec 2026, 3:30 pm, en_AU) with Sam's shared copy (`TRANSCRIBE_SHARING=
/// canvas`; read only in UI-test runs). Written in tranche 2.12 without a compiler; first run in tranche 3.3.
///
/// The timeline under All: 0 "Physio appointment" (today 2:24 pm, Personal, "Is this Priya?"), 1 "Quote for the
/// deck" (Sam's copy, today 11:05 am), 2 "Site handover with Karan", 3 "Weekly sync" (both Work), 4 "Kitchen tiles with
/// Sam" (Renovation, all yesterday), 5 "Footy club committee" (Thu 10 Dec, Last week). A Mac static text carries its
/// words in `value`, which `Wait.label` reads. Since the glass build of 2026-12-19 (`mac-shell-glass.md`) Recordings,
/// People and Settings are rows of the glass sidebar, the Record capsule and the search are in the top bar, and the
/// Person, Tag, When and From menus show only while searching (updated here without a compiler; not run).
final class MacHomeRedesignTests: FlowTestCase {
    @MainActor private func launch() -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "canvas", "TRANSCRIBE_TOAST_HOLD": "8"])
        app.waitFor(AX.MacHome.screen, timeout: 30)
        app.waitFor(AX.Home.row(0), timeout: 30)
        return app
    }

    /// The header, the column and the pane as the board draws them, and the timeline's first rows.
    @MainActor func testHomeShowsTheHeaderTimelineAndRecordControl() {
        let app = launch()
        for id in [AX.MacHome.recordings, AX.MacHome.people, AX.MacHome.search, AX.MacHome.settings,
                   AX.Spaces.switcher, AX.MacHome.recordControl, AX.MacHome.footer] {
            app.waitFor(id)
        }
        // The four menus are the scope bar's, shown only while searching.
        app.showSearchScopeBar()
        for menu in ["person", "tag", "when", "whose"] {
            app.waitFor(AX.MacHome.menu(menu))
        }
        Wait.value(app.element(AX.Home.section(0)), equals: "Today")
        Wait.label(app.element(AX.Home.rowTitle(0)), equals: "Physio appointment")
        Wait.value(app.macState(AX.Home.row(0)), equals: "recording")
        Wait.value(app.macState(AX.Home.row(1)), equals: "shared")
        Wait.value(app.element(AX.Home.section(1)), equals: "Yesterday")
        // Nothing selected yet: the pane says so.
        app.waitFor(AX.MacHome.detailEmpty)
    }

    /// A click on a row shows its transcript in the pane; a shared copy shows the read-only transcript.
    @MainActor func testClickingARowShowsItsTranscriptInThePane() {
        let app = launch()
        app.waitFor(AX.Home.row(2)).click()
        app.waitFor(AX.Transcript.screen, timeout: 15)
        app.waitFor(AX.Home.row(1)).click()
        app.waitFor(AX.SharedTranscript.screen, timeout: 15)
        // ↓ moves the selection on, back to the user's own recordings.
        app.typeKey(.downArrow, modifierFlags: [])
        app.waitFor(AX.Transcript.screen, timeout: 15)
    }

    /// The switcher's space narrows the timeline to that space's own recordings: no shared copy, no space names.
    @MainActor func testTheSwitchersSpaceScopesTheTimeline() {
        let app = launch()
        app.waitFor(AX.Spaces.switcherItem("work")).click()
        Wait.label(app.element(AX.Home.rowTitle(0)), equals: "Site handover with Karan")
        Wait.value(app.element(AX.Home.section(0)), equals: "Yesterday")
        Wait.label(app.element(AX.Home.rowTitle(1)), equals: "Weekly sync")
        app.waitForGone(AX.Home.row(2))
        XCTAssertFalse(app.element(AX.Home.rowSpace(0)).exists, "a space's own rows do not name it")
        app.element(AX.Spaces.switcherAll).click()
        Wait.value(app.macState(AX.Home.row(1)), equals: "shared")
    }

    /// A row dragged onto a space's name in the switcher is filed there by hand (tranche 3c): "Physio appointment"
    /// (Personal) dropped on Work then leads Work's own timeline.
    @MainActor func testDraggingARowOntoASpaceFilesItThere() {
        let app = launch()
        Wait.label(app.element(AX.Home.rowTitle(0)), equals: "Physio appointment")
        let work = app.waitFor(AX.Spaces.switcherItem("work"))
        // Slowly, with a hold over the name: a quick drag ends before SwiftUI's drop target reports the drag as over it.
        app.waitFor(AX.Home.rowTitle(0)).press(forDuration: 0.8, thenDragTo: work, withVelocity: .slow,
                                               thenHoldForDuration: 0.8)
        work.click()
        Wait.label(app.element(AX.Home.rowTitle(0)), equals: "Physio appointment")
        Wait.value(app.element(AX.Home.section(0)), equals: "Today")
        app.waitFor(AX.Spaces.switcherItem("personal")).click()
        Wait.check(app.element(AX.Home.rowTitle(0)), "Filed in Work, so no longer in Personal") {
            !$0.exists || $0.textValue != "Physio appointment"
        }
    }

    /// The headings are always relative (Group by went on 2026-12-17): the committee of Thu 10 Dec is under
    /// "Last week", after Today and Yesterday, and there is no Group by control.
    @MainActor func testTheHeadingsAreRelative() {
        let app = launch()
        Wait.value(app.element(AX.Home.section(0)), equals: "Today")
        Wait.value(app.element(AX.Home.section(1)), equals: "Yesterday")
        Wait.value(app.waitFor(AX.Home.section(2)), equals: "Last week")
        Wait.label(app.element(AX.Home.rowTitle(5)), equals: "Footy club committee")
        XCTAssertFalse(app.element("home.groupBy").exists, "No Group by control")
    }

    /// From ▾ → Shared with me leaves only Sam's copy; the menu then names the choice.
    @MainActor func testWhoseMenuShowsOnlySharedCopies() {
        let app = launch()
        app.showSearchScopeBar()
        app.waitFor(AX.MacHome.menu("whose")).click()
        app.chooseMenuItem("Shared with me", id: AX.MacHome.menuItem("whose", "shared"))
        Wait.value(app.macState(AX.Home.row(0)), equals: "shared")
        app.waitForGone(AX.Home.row(1))
        Wait.value(app.element(AX.MacHome.menu("whose")), equals: "Shared with me")
        app.waitFor(AX.MacHome.searchClear).click()
        Wait.value(app.macState(AX.Home.row(0)), equals: "recording")
    }

    /// Words that find nothing name what was searched.
    @MainActor func testASearchWithNoResultsSaysSo() {
        let app = launch()
        let field = app.waitFor(AX.MacHome.search)
        field.click()
        field.typeText("zebra crossing")
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "noResults", timeout: 10)
    }

    /// Recordings | People: People shows the Mac's People, Recordings brings the timeline back.
    @MainActor func testSectionsSwitchBetweenRecordingsAndPeople() {
        let app = launch()
        app.waitFor(AX.MacHome.people).click()
        app.waitFor(AX.People.macScreen, timeout: 15)
        app.waitForGone(AX.Home.timeline)
        app.waitFor(AX.MacHome.recordings).click()
        app.waitFor(AX.Home.row(0), timeout: 15)
    }

    /// The inline ask: No rejects the suggestion; the toast says "Not Priya" and the ask goes.
    @MainActor func testInlineAskNoSaysNotPriya() {
        let app = launch()
        app.waitFor(AX.Home.rowAsk(0), timeout: 20)
        app.waitFor(AX.Home.rowAskNo(0)).click()
        Wait.label(app.element(AX.Home.askToast), contains: "Not Priya")
        app.waitForGone(AX.Home.rowAsk(0))
    }
}
