import XCTest

/// In-app updates (Sparkle) are off in UI-test runs, which are Debug builds: the app menu still holds Check for
/// Updates…, disabled, and the Settings window's About pane shows the switch off and disabled, why, and the version.
/// Never starts an update check. The "Update available" reminder (D23) is put up by the launch hook
/// TRANSCRIBE_UPDATE_AVAILABLE, as if a scheduled check had found that version; it starts nothing either. Ported to the
/// redesign of 2026-12-16 (tranche 3.3b): the sidebar's update chip is the home's Now card notice, and Settings →
/// Updates is part of the sidebar window's About pane.
final class MacUpdatesTests: FlowTestCase {
    @MainActor func testUpdatesAreOffInTestRuns() {
        let app = UITestApp.launch(seed: "library")
        app.portBWaitForHome()
        // The column has drawn down to its footer, under the Now card, so the reminder's absence means something.
        app.waitFor(AX.MacHome.footer)
        app.waitFor(AX.Home.row(0), timeout: 15)
        app.portBAssertNoNotice("update", "No update reminder without an update")

        // The app menu, right after About Transcribe Debug.
        app.appMenu.click()
        let check = app.menuBars.menuItems["Check for Updates…"]
        XCTAssertTrue(check.waitForExistence(timeout: 5), "No Check for Updates… in the app menu")
        Wait.enabled(check, false)
        XCTAssertFalse(app.menuBars.menuItems["Update Available…"].exists)
        app.typeKey(.escape, modifierFlags: [])

        app.portBOpenSettings(.about)
        let automatic = app.scrollTo(AX.Updates.automatic)
        Wait.switchState(automatic, on: false)
        XCTAssertFalse(automatic.toggleControl.isEnabled, "The switch is disabled while updates are off")
        let checkNow = app.element(AX.Updates.checkNow)
        Wait.enabled(checkNow, false)
        Wait.check(checkNow, "label “Check for Updates…”") { $0.label == "Check for Updates…" }
        Wait.label(app.scrollTo(AX.Updates.note), equals: "Updates are off in Debug builds.")
        // On the Mac the version sits beside the check button: "Transcribe" over "Version …".
        let about = app.scrollTo(AX.MacSettings.aboutApp)
        Wait.check(about, "the app's name and version") {
            let words = $0.label + " " + $0.textValue   // a Mac static text keeps its words in the value
            return words.contains("Transcribe") && words.contains("Version ")
        }
    }

    /// A waiting update shows only as the Now card's notice, "Update Available…" in the app menu and on Settings →
    /// About; no window of its own.
    @MainActor func testUpdateAvailableReminder() {
        let app = UITestApp.launch(seed: "library", extraEnvironment: ["TRANSCRIBE_UPDATE_AVAILABLE": "9.9.9"])
        app.portBWaitForHome()

        let reminder = app.portBWaitForNotice("update")
        Wait.check(reminder, "label “Update available: Transcribe 9.9.9”") { $0.label == "Update available: Transcribe 9.9.9" }
        XCTAssertTrue(reminder.isEnabled)
        let shot = XCTAttachment(screenshot: reminder.screenshot())
        shot.name = "now-card-update-reminder"
        shot.lifetime = .keepAlways
        add(shot)
        let main = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        main.name = "main-window-update-reminder"
        main.lifetime = .keepAlways
        add(main)
        XCTAssertEqual(app.windows.count, 1, "Only the main window: no update window of its own")

        app.appMenu.click()
        XCTAssertTrue(app.menuBars.menuItems["Update Available…"].waitForExistence(timeout: 5),
                      "The app menu reads Update Available…")
        XCTAssertFalse(app.menuBars.menuItems["Check for Updates…"].exists)
        app.typeKey(.escape, modifierFlags: [])

        app.portBOpenSettings(.about)
        let checkNow = app.scrollTo(AX.Updates.checkNow)
        Wait.check(checkNow, "label “Update Available…”") { $0.label == "Update Available…" }
        Wait.value(checkNow, equals: "9.9.9")
    }
}
