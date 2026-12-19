import XCTest

// Helpers for the Mac UI tests ported to the redesign in tranche 3.3b (the swap of 2026-12-16): the app opens
// straight into the new home (`MacHomeView`: the timeline column with its Now card and record control, the transcript
// pane, People), and ⌘, opens the Settings window with a sidebar (`MacSettingsSidebarWindow`). Every name starts with
// `portB` so it never clashes with another workstream's helpers (`MacTestHelpers.swift` is not this file's).
//
// What took the old screens' places (`home-timeline.md`, `settings-redesign.md`):
// - the recording list's cards (`library.card.<i>`) are the timeline's rows (`home.row.<i>`, newest first, counted
//   across sections), their status probe `home.row.<i>.status` (new | ready | processing | waiting | failed |
//   recording), and the empty list's message `mac.home.timelineEmpty` (value `empty`);
// - the sidebar's privacy line is the home's footer (`mac.home.footer`), and the sidebar's always-on chip, update
//   chip, "Mac audio needs a one-time OK" and "Shortcuts need permission" are the Now card (`home.nowCard`) and its
//   notice line (`home.nowCard.notice`, value syncQuestion | syncPaused | audioSyncIntro | update | macAudioOK |
//   shortcuts);
// - the toolbar's record control is the record key at the foot of the column (`mac.home.recordControl`) with the
//   source under "New Recording" (`mac.home.source`, its value the source); a right-click on the key opens its menu;
// - Voices is People (`mac.home.people`), a voice's page the person page (`person.screen`);
// - the Settings tabs are panes (`settings.pane.<raw>`).
//
// The glass build of 2026-12-19 moved these again, ids kept (`mac-shell-glass.md`): the Now card and the footer are in
// the sidebar's Now area (`mac.shell.now`); the record control is the red "Record" capsule in the top bar
// (`mac.home.recordControl`), whose chevron (`mac.home.source`, value the source) opens its menu with a click; the
// header's Person, Tag, When and From menus show only while searching (`showSearchScopeBar()`); a recording started
// in the app shows in the detail pane (`recording.screen`), not in the Recording window; Settings has no Shortcuts or
// Models row (`PortBPane`).

/// The Settings panes' raw values and titles (`MacSettingsPane`; the UI-test target does not link TranscribeKit).
/// Since the glass build of 2026-12-19 (`settings-glass.md`) the sidebar has no Shortcuts or Models row: Shortcuts is
/// part of General and Models a segment of Summaries & Models, so those two cases open the pane that holds them.
enum PortBPane: String {
    case overview, icloud, sharing, claude, recording, calls, alwaysOn, shortcuts, dictation, models, summaries, general, about

    /// The sidebar row that shows this pane (`settings.pane.<raw>`).
    var sidebarRaw: String {
        switch self {
        case .shortcuts: "general"
        case .models: "summaries"
        default: rawValue
        }
    }

    /// The Summaries | Models half this pane is, when it is one.
    var summariesSegment: String? {
        switch self {
        case .models: "models"
        case .summaries: "summaries"
        default: nil
        }
    }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .icloud: "iCloud"
        case .sharing: "Sharing"
        case .claude: "AI app access"
        case .recording: "Recording"
        case .calls: "Calls"
        case .alwaysOn: "Always-on"
        case .dictation: "Dictation"
        case .models, .summaries: "Summaries & Models"
        case .general, .shortcuts: "General"
        case .about: "About"
        }
    }
}

extension XCUIApplication {
    // MARK: The home

    /// Waits for the new home after a launch.
    @MainActor @discardableResult
    func portBWaitForHome(timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        waitFor(AX.MacHome.screen, timeout: timeout, file: file, line: line)
    }

    /// Waits for an empty library: the first-launch pane has the whole width (glass build), with no list beside it.
    @MainActor func portBWaitForEmptyTimeline(timeout: TimeInterval = 15, file: StaticString = #filePath,
                                              line: UInt = #line) {
        waitFor(AX.MacShell.firstLaunch, timeout: timeout, file: file, line: line)
        XCTAssertFalse(element(AX.MacHome.column).exists, "No empty list beside it", file: file, line: line)
    }

    /// Selects a timeline row, so the pane shows its transcript: a click on its title (the whole row takes the click;
    /// its middle can land on the inline ask or a tag).
    @MainActor func portBOpenRow(_ i: Int, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.Home.rowTitle(i), timeout: 15, file: file, line: line).click()
    }

    /// Waits until a timeline row has finished processing: its status reads "new" or "ready".
    @MainActor func portBWaitForFinished(row i: Int, timeout: TimeInterval = 45, file: StaticString = #filePath,
                                         line: UInt = #line) {
        Wait.value(element(AX.Home.rowStatus(i)), in: ["new", "ready"], timeout: timeout, file: file, line: line)
    }

    /// Narrows the timeline to one tag through the header's "Tag ▾" menu (a menu item's title is the tag's name, after
    /// its emoji when it has one).
    @MainActor func portBFilterByTag(named name: String, file: StaticString = #filePath, line: UInt = #line) {
        showSearchScopeBar(file: file, line: line)
        waitFor(AX.MacHome.menu("tag"), file: file, line: line).click()
        let item = menuItems.matching(NSPredicate(format: "title == %@ OR title ENDSWITH %@", name, " \(name)")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Tag ▾ has no “\(name)”", file: file, line: line)
        item.click()
    }

    /// Opens the Record capsule's menu with a click on its chevron (`mac.home.source`; glass build of 2026-12-19):
    /// with Mac audio the three "Record …" verbs, then Import Audio… and, while always-on can be turned on, Always-On
    /// Listening….
    @MainActor func portBOpenRecordMenu(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.MacHome.source, file: file, line: line).click()
    }

    /// Opens the record key's menu and chooses an item by identifier or title.
    @MainActor func portBChooseFromRecordMenu(_ title: String, id itemID: String? = nil,
                                              file: StaticString = #filePath, line: UInt = #line) {
        portBOpenRecordMenu(file: file, line: line)
        let item = menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@", itemID ?? title, title))
            .firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No record menu item “\(title)”", file: file, line: line)
        item.click()
    }

    /// The record control names this source: the Record capsule's chevron (`mac.home.source`, label "Record From")
    /// carries it as its value.
    @MainActor func portBAssertRecordSource(_ source: String, file: StaticString = #filePath, line: UInt = #line) {
        let words = waitFor(AX.MacHome.source, file: file, line: line)
        Wait.check(words, "the record control to read “\(source)”", file: file, line: line) {
            ($0.value as? String) == source
        }
    }

    // MARK: The Now card

    /// The Now card shows always-on listening: its two lines read "Always-on is listening. Last … kept on this Mac."
    @MainActor func portBWaitForListening(timeout: TimeInterval = 15, file: StaticString = #filePath,
                                          line: UInt = #line) {
        let heading = waitFor(AX.NowCard.heading, timeout: timeout, file: file, line: line)
        Wait.check(heading, "the Now card to say always-on is listening", timeout: timeout, file: file, line: line) {
            $0.textValue.hasPrefix("Always-on is listening")
        }
        waitFor(AX.NowCard.options, file: file, line: line)
    }

    /// The Now card shows Keep going: its heading (a button that opens the panel) reads "Keep going is on. … kept."
    @MainActor func portBWaitForKeepGoing(timeout: TimeInterval = 15, file: StaticString = #filePath,
                                          line: UInt = #line) {
        let open = waitFor(AX.NowCard.open, timeout: timeout, file: file, line: line)
        Wait.check(open, "the Now card to say Keep going is on", timeout: timeout, file: file, line: line) {
            $0.label.hasPrefix("Keep going is on.")
        }
        waitFor(AX.NowCard.stopAndSave, file: file, line: line)
    }

    /// The Now card's grey always-on card (paused, starting or unavailable) reads this status: "Always-on. Paused while
    /// recording", or the status alone when it already starts with "Always-on".
    @MainActor func portBWaitForAlwaysOnPaused(_ status: String, timeout: TimeInterval = 15,
                                               file: StaticString = #filePath, line: UInt = #line) {
        let expected = status.hasPrefix("Always-on") ? status : "Always-on. \(status)"
        let open = waitFor(AX.NowCard.open, timeout: timeout, file: file, line: line)
        Wait.check(open, "the Now card to read “\(expected)”", timeout: timeout, file: file, line: line) {
            $0.label == expected
        }
    }

    /// Waits for the listening card, then opens the always-on panel (a popover) from its options button.
    @MainActor func portBOpenAlwaysOnPanel(file: StaticString = #filePath, line: UInt = #line) {
        portBWaitForListening(file: file, line: line)
        element(AX.NowCard.options).click()
        waitFor(AX.AlwaysOn.panel, file: file, line: line)
    }

    /// The Now card's notice line, once it reads this one (`home.nowCard.notice`'s value).
    @MainActor @discardableResult
    func portBWaitForNotice(_ value: String, timeout: TimeInterval = 15, file: StaticString = #filePath,
                            line: UInt = #line) -> XCUIElement {
        let notice = waitFor(AX.NowCard.notice, timeout: timeout, file: file, line: line)
        Wait.value(notice, equals: value, timeout: timeout, file: file, line: line)
        return notice
    }

    /// No notice line with this value is showing (the card may show another one, or none).
    @MainActor func portBAssertNoNotice(_ value: String, _ message: String, file: StaticString = #filePath,
                                        line: UInt = #line) {
        let notice = element(AX.NowCard.notice)
        XCTAssertFalse(notice.exists && (notice.value as? String) == value, message, file: file, line: line)
    }

    /// Waits until no notice line with this value shows (it went, or another took its place).
    @MainActor func portBWaitForNoNotice(_ value: String, timeout: TimeInterval = 10, file: StaticString = #filePath,
                                         line: UInt = #line) {
        let notice = element(AX.NowCard.notice)
        let predicate = NSPredicate { _, _ in
            MainActor.assumeIsolated { !notice.exists || (notice.value as? String) != value }
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        let ok = XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
        XCTAssertTrue(ok, "The Now card still shows the “\(value)” notice", file: file, line: line)
    }

    // MARK: People

    /// Switches the home to People and opens a saved voice's page by its name.
    @MainActor func portBOpenPerson(named name: String, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.MacHome.people, file: file, line: line).click()
        waitFor(AX.People.macScreen, timeout: 15, file: file, line: line)
        let row = descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND value == %@", "people.voice.", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "People lists no “\(name)”", file: file, line: line)
        row.click()
        waitFor(AX.Person.screen, timeout: 15, file: file, line: line)
    }

    /// The person page's sample group header (`person.group.<i>`) whose words contain `text` ("On your iPhone · 2").
    /// The groups are inside Advanced since the glass build of 2026-12-19, which this opens first.
    @MainActor func portBPersonGroup(containing text: String, file: StaticString = #filePath,
                                     line: UInt = #line) -> XCUIElement {
        openPersonAdvanced(file: file, line: line)
        let header = descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND (label CONTAINS %@ OR value CONTAINS %@)", "person.group.", text, text))
            .firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 15), "No sample group “\(text)”", file: file, line: line)
        return header
    }

    // MARK: Settings

    /// Opens Settings (⌘,) at a pane: a click on its sidebar row, then its title.
    @MainActor func portBOpenSettings(_ pane: PortBPane, file: StaticString = #filePath, line: UInt = #line) {
        typeKey(",", modifierFlags: .command)
        waitFor(AX.Settings.sidebarWindow, file: file, line: line)
        waitFor(AX.Settings.pane(pane.sidebarRaw), file: file, line: line).click()
        Wait.label(waitFor(AX.MacSettings.paneTitle, file: file, line: line), equals: pane.title, file: file, line: line)
        waitFor(AX.Settings.screen, file: file, line: line)
        if let segment = pane.summariesSegment { chooseSummariesSegment(segment, file: file, line: line) }
    }

    /// The pane Settings shows now reads this title.
    @MainActor func portBAssertSettingsPane(_ pane: PortBPane, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.Settings.sidebarWindow, file: file, line: line)
        Wait.label(waitFor(AX.MacSettings.paneTitle, file: file, line: line), equals: pane.title, file: file, line: line)
    }

    /// Closes the Settings window (⌘W with it in front; a click on the pane's title brings it there, never on a
    /// control).
    @MainActor func portBCloseSettings(file: StaticString = #filePath, line: UInt = #line) {
        let window = windows.containing(.any, identifier: AX.Settings.sidebarWindow).firstMatch
        guard window.exists else { return }
        waitFor(AX.MacSettings.paneTitle, file: file, line: line).click()
        typeKey("w", modifierFlags: .command)
        XCTAssertTrue(window.waitForNonExistence(timeout: 5), "The Settings window stayed open", file: file, line: line)
    }
}
