import XCTest

/// The redesign's Mac Settings (tranche 2.11, boards S-Mac-*): ⌘, opens the sidebar window
/// (`MacSettingsSidebarWindow`): twelve panes in four groups, the Overview's "where" card and state rows, a click or
/// ⌘[ ⌘] to move between panes, and the pane kept while the window closes and opens again. Since the swap it is the
/// only Settings window. Written without a compiler in tranche 2.11.
final class MacSettingsRedesignTests: FlowTestCase {
    /// Every pane in sidebar order (`SettingsPanes.all`).
    private static let panes = ["overview", "icloud", "sharing", "claude", "recording", "alwaysOn", "shortcuts",
                                "dictation", "models", "summaries", "general", "about"]

    @MainActor private func launch(_ extraEnvironment: [String: String] = [:]) -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: extraEnvironment)
        app.waitFor(AX.MacHome.screen, timeout: 20)
        return app
    }

    /// Opens Settings (⌘,) and waits for the sidebar window.
    @MainActor private func openSettings(_ app: XCUIApplication) {
        app.shortcut(",")
        app.waitFor(AX.Settings.sidebarWindow)
        app.waitFor(AX.MacSettings.sidebar)
    }

    @MainActor private func assertPane(_ app: XCUIApplication, _ title: String,
                                       file: StaticString = #filePath, line: UInt = #line) {
        Wait.label(app.waitFor(AX.MacSettings.paneTitle, file: file, line: line), equals: title, file: file, line: line)
    }

    /// The sidebar lists every pane, and a fresh run opens at the Overview with its where card and state rows.
    @MainActor func testSidebarListsEveryPaneAndOpensAtOverview() {
        let app = launch()
        openSettings(app)
        for pane in Self.panes {
            app.waitFor(AX.Settings.pane(pane))
        }
        assertPane(app, "Overview")
        app.waitFor(AX.MacSettings.overview)
        app.waitFor(AX.Settings.whereCard)
        app.waitFor(AX.MacSettings.overviewStates)
        // Claude is a step of the where card (S-Mac-Overview); the state rows are Speech models, Always-on and About.
        app.waitFor(AX.Settings.whereStep("claude"))
        app.waitFor(AX.Settings.row("speechModels"))
        XCTAssertTrue(app.element(AX.Settings.pane("overview")).isSelected, "Overview is the selected row")
    }

    /// A click on a sidebar row shows that pane, one at a time.
    @MainActor func testClickingARowShowsItsPane() {
        let app = launch()
        openSettings(app)

        app.waitFor(AX.Settings.pane("general")).click()
        assertPane(app, "General")
        app.waitFor(AX.Settings.appearanceRow)

        app.waitFor(AX.Settings.pane("claude")).click()
        assertPane(app, "AI apps")
        app.waitFor(AX.Claude.master)
        XCTAssertFalse(app.element(AX.Settings.appearanceRow).exists, "One pane at a time")

        app.waitFor(AX.Settings.pane("models")).click()
        assertPane(app, "Models")
        app.waitFor(AX.Models.providers)
        app.waitFor(AX.Settings.pane("summaries")).click()
        assertPane(app, "Summaries")
        app.waitFor(AX.Summaries.auto)

        app.waitFor(AX.Settings.pane("about")).click()
        assertPane(app, "About")
        app.waitFor(AX.MacSettings.aboutApp)
        app.waitFor(AX.Settings.acknowledgementsRow)
    }

    /// ⌘] moves to the next pane and ⌘[ back, in sidebar order, stopping at either end.
    @MainActor func testCommandBracketsMoveBetweenPanes() {
        let app = launch()
        openSettings(app)
        assertPane(app, "Overview")

        app.shortcut("]")
        assertPane(app, "iCloud")
        app.shortcut("]")
        assertPane(app, "Sharing")
        app.shortcut("[")
        assertPane(app, "iCloud")
        app.shortcut("[")
        assertPane(app, "Overview")
        app.shortcut("[")
        assertPane(app, "Overview")
    }

    /// A step of the Overview's where card opens its pane.
    @MainActor func testOverviewRowOpensItsPane() {
        let app = launch()
        openSettings(app)
        app.scrollTo(AX.Settings.whereStep("claude")).click()
        assertPane(app, "AI apps")
        XCTAssertTrue(app.waitFor(AX.Settings.pane("claude")).isSelected, "The sidebar follows the Overview")
    }

    /// The pane chosen last is the one Settings opens at next time.
    @MainActor func testSettingsReopensAtTheLastPane() {
        let app = launch()
        openSettings(app)
        app.waitFor(AX.Settings.pane("shortcuts")).click()
        assertPane(app, "Shortcuts")

        let window = app.windows.containing(.any, identifier: AX.Settings.sidebarWindow).firstMatch
        window.click()
        app.shortcut("w")
        XCTAssertTrue(window.waitForNonExistence(timeout: 5), "The Settings window stayed open")

        openSettings(app)
        assertPane(app, "Shortcuts")
    }

    /// Claude pane: "Let Claude read recordings in no space" shows once Claude access is on (the canvas's spaces are
    /// all readable, so there is no "Claude doesn't read" line).
    @MainActor func testClaudePaneShowsTheNoSpaceSwitchWhileOn() {
        let port = UInt16.random(in: 39_000...39_999)
        let app = launch(["TRANSCRIBE_MCP_TEST_PORT": String(port)])
        openSettings(app)
        app.waitFor(AX.Settings.pane("claude")).click()
        assertPane(app, "AI apps")

        let master = app.waitFor(AX.Claude.master)
        XCTAssertFalse(app.element(AX.MacSettings.Claude.noSpace).exists, "Nothing about spaces while off")
        master.flipSwitch()
        Wait.switchState(master, on: true)
        let noSpace = app.waitFor(AX.MacSettings.Claude.noSpace, timeout: 15)
        XCTAssertFalse(app.element(AX.MacSettings.Claude.unreadSpaces).exists, "Every canvas space is readable")
        let before = noSpace.isOn
        noSpace.flipSwitch()
        Wait.switchState(noSpace, on: !before)

        master.flipSwitch()
        Wait.switchState(master, on: false)
        app.waitForGone(AX.MacSettings.Claude.noSpace)
    }
}
