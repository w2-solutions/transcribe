import XCTest

// Helpers for the iPhone flow tests ported to the redesign by tranche 3.2b (the app opens on the tab shell: Recordings,
// People, Search and Settings, with the record key in the middle of the bar). Prefixed `portB` so they cannot clash
// with the shared helpers (`UITestHelpers.swift`) or with another tranche's. They use only the redesign's ids
// (`AX.Tabs`, `AX.Home`, `AX.People`, `AX.Person`, `AX.Settings`, `AX.Search`).

extension XCUIApplication {
    // MARK: Tabs

    /// Waits for the tab shell and home (Recordings), as the app opens.
    @MainActor @discardableResult
    func portBWaitForHome(timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        waitFor(AX.Tabs.bar, timeout: timeout, file: file, line: line)
        return waitFor(AX.Home.screen, timeout: timeout, file: file, line: line)
    }

    /// Presses a tab of the bar (`AX.Tabs.recordings`, `.people`, `.search`, `.settings`).
    @MainActor func portBTab(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(id, timeout: 20, file: file, line: line).press()
    }

    /// The Home tab (labelled "Recordings" until 2026-12-17), at home.
    @MainActor func portBOpenRecordings(file: StaticString = #filePath, line: UInt = #line) {
        portBTab(AX.Tabs.recordings, file: file, line: line)
        waitFor(AX.Home.screen, file: file, line: line)
    }

    /// The People tab.
    @MainActor func portBOpenPeople(file: StaticString = #filePath, line: UInt = #line) {
        portBTab(AX.Tabs.people, file: file, line: line)
        waitFor(AX.People.screen, file: file, line: line)
    }

    /// The Search tab, before anything is chosen.
    @MainActor func portBOpenSearch(file: StaticString = #filePath, line: UInt = #line) {
        portBTab(AX.Tabs.search, file: file, line: line)
        waitFor(AX.Search.offers, file: file, line: line)
    }

    // MARK: Settings

    /// The Settings tab, at its root (the where card, then the rows).
    @MainActor func portBOpenSettings(file: StaticString = #filePath, line: UInt = #line) {
        portBTab(AX.Tabs.settings, file: file, line: line)
        waitFor(AX.Settings.root, file: file, line: line)
    }

    /// From the Settings root, a row's page: `alwaysOn`, `recording`, `summaries`, `general` or `about`
    /// (`settings.row.<name>`). Waits for the page (`settings.screen`).
    @MainActor func portBOpenSettingsRow(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        scrollTo(AX.Settings.row(name), file: file, line: line).press()
        waitFor(AX.Settings.screen, file: file, line: line)
    }

    /// From the Settings root, a step of the where card: `device`, `icloud` or `sharing` (`settings.where.<name>`).
    @MainActor func portBOpenSettingsStep(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        scrollTo(AX.Settings.whereStep(name), up: false, file: file, line: line).press()
    }

    /// The Settings tab, then a row's page (see `portBOpenSettingsRow`).
    @MainActor func portBOpenSettingsPage(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        portBOpenSettings(file: file, line: line)
        portBOpenSettingsRow(name, file: file, line: line)
    }

    /// Back from a pushed Settings page to the Settings root.
    @MainActor func portBBackToSettingsRoot(file: StaticString = #filePath, line: UInt = #line) {
        goBack()
        waitFor(AX.Settings.root, file: file, line: line)
    }

    // MARK: Home rows

    /// Opens home's row `i` (newest first, counted across the day sections) by its summary element.
    /// A timeline row's element, scrolled into view: the list is lazy, so a row below the screen does not exist until
    /// it is scrolled to (home waits for its first row first).
    @discardableResult
    @MainActor func portBShowRow(_ id: String, timeout: TimeInterval = 30, file: StaticString = #filePath,
                                 line: UInt = #line) -> XCUIElement {
        waitFor(AX.Home.row(0), timeout: timeout, file: file, line: line)
        let e = element(id)
        if e.waitForExistence(timeout: 2), e.isHittable { return e }
        return scrollTo(id, file: file, line: line)
    }

    @MainActor func portBOpenRow(_ i: Int, file: StaticString = #filePath, line: UInt = #line) {
        portBShowRow(AX.Home.rowStatus(i), file: file, line: line).press()
        waitFor(AX.Transcript.screen, file: file, line: line)
    }

    /// Waits until home's row `i` has finished processing (its status value `new` or `ready`).
    @MainActor func portBWaitForReadyRow(_ i: Int, timeout: TimeInterval = 45, file: StaticString = #filePath,
                                         line: UInt = #line) {
        Wait.value(element(AX.Home.rowStatus(i)), in: ["new", "ready"], timeout: timeout, file: file, line: line)
    }

    /// The index of the first home row whose title reads `title`, among the first `limit` rows; nil when none does.
    @MainActor func portBRow(titled title: String, limit: Int = 12) -> Int? {
        for i in 0..<limit {
            let t = element(AX.Home.rowTitle(i))
            guard t.waitForExistence(timeout: i == 0 ? 15 : 2) else { return nil }
            if t.label == title { return i }
        }
        return nil
    }

    /// Opens home row `i`'s context menu (a long press) and chooses an item by its identifier
    /// (`AX.Home.RowMenu.*`), or by its title when iOS leaves the menu item without one.
    @MainActor func portBRowMenu(_ i: Int, choose id: String, title: String, file: StaticString = #filePath,
                                 line: UInt = #line) {
        waitFor(AX.Home.rowTitle(i), timeout: 20, file: file, line: line).press(forDuration: 1.2)
        let byID = element(id)
        let item = byID.waitForExistence(timeout: 3) ? byID : buttons[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No \(title) in row \(i)'s menu", file: file, line: line)
        item.press()
    }

    /// Opens the tag picker for home row `i`: its leading swipe "Tags". Waits for `tags.sheet`.
    @MainActor func portBOpenTagPicker(row i: Int, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.Home.row(i), timeout: 20, file: file, line: line).swipeRight()
        // A swipe action's identifier does not always reach XCUITest; its label does.
        let byID = element(AX.Home.rowSwipeTags(i))
        (byID.waitForExistence(timeout: 3) ? byID : buttons["Tags"].firstMatch).press()
        waitFor(AX.Tags.sheet, file: file, line: line)
    }

    /// Deletes home row `i` with its trailing swipe, without confirming: the dialog is left for the caller.
    @MainActor func portBSwipeDelete(row i: Int, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.Home.row(i), timeout: 20, file: file, line: line).swipeLeft()
        let byID = element(AX.Home.rowSwipeDelete(i))
        (byID.waitForExistence(timeout: 3) ? byID : buttons["Delete"].firstMatch).press()
    }

    /// The tag picker in manage mode, from the Search tab's Tag menu → "Manage tags…" (home's ⋯ menu held it until
    /// 2026-12-18; the menu is on the filter line whether or not a search is running). Waits for `tags.sheet`; the
    /// Search tab stays behind it, so a test that goes on at home opens Recordings again.
    @MainActor func portBManageTags(file: StaticString = #filePath, line: UInt = #line) {
        portBTab(AX.Tabs.search, file: file, line: line)
        waitFor(AX.Search.kindButton("tag"), timeout: 10, file: file, line: line).press()
        let byID = element(AX.Search.filterMenuItem("tag", "manage"))
        (byID.waitForExistence(timeout: 3) ? byID : buttons["Manage tags…"].firstMatch).press()
        waitFor(AX.Tags.sheet, file: file, line: line)
    }

    // MARK: Search

    /// In the Search tab, presses the tag pill named `name` ("Tag, Work"), scrolling to it; fails when none is.
    @MainActor func portBSearchTag(_ name: String, limit: Int = 12, file: StaticString = #filePath, line: UInt = #line) {
        for i in 0..<limit {
            let pill = element(AX.Search.tagItem(i))
            guard pill.waitForExistence(timeout: i == 0 ? 10 : 2) else { break }
            if pill.label == "Tag, \(name)" {
                scrollTo(AX.Search.tagItem(i), file: file, line: line).press()
                return
            }
        }
        XCTFail("No tag pill named \(name) in Search", file: file, line: line)
    }

    /// The first Search result whose title reads `title`, among the first `limit`; nil when none does.
    @MainActor func portBSearchResult(titled title: String, limit: Int = 12) -> Int? {
        for i in 0..<limit {
            let t = element(AX.Search.resultTitle(i))
            guard t.waitForExistence(timeout: i == 0 ? 10 : 2) else { return nil }
            if t.label == title { return i }
        }
        return nil
    }

    // MARK: People and a person's page

    /// The People tab, then the voice whose row's value is `name` (the voices list is You first, then by name).
    @MainActor func portBOpenPerson(_ name: String, limit: Int = 12, file: StaticString = #filePath, line: UInt = #line) {
        portBOpenPeople(file: file, line: line)
        for i in 0..<limit {
            let row = element(AX.People.voice(i))
            guard row.waitForExistence(timeout: i == 0 ? 10 : 2) else { break }
            if (row.value as? String) == name {
                scrollTo(AX.People.voice(i), file: file, line: line).press()
                waitFor(AX.Person.screen, file: file, line: line)
                return
            }
        }
        XCTFail("No voice named \(name) on People", file: file, line: line)
    }

    /// On a person's page, expands every sample group (only the first opens by itself), so every sample row exists.
    /// The groups are inside Advanced since the glass build of 2026-12-19, which this opens first.
    @MainActor func portBExpandAllSampleGroups(limit: Int = 8, file: StaticString = #filePath, line: UInt = #line) {
        openPersonAdvanced(file: file, line: line)
        for i in 0..<limit {
            let header = element(AX.Person.group(i))
            guard header.waitForExistence(timeout: i == 0 ? 5 : 2) else { return }
            if (header.value as? String) == "collapsed" {
                scrollTo(AX.Person.group(i), file: file, line: line).press()
                Wait.value(element(AX.Person.group(i)), equals: "expanded", file: file, line: line)
            }
        }
    }

    /// On a person's page, the number of sample rows (`person.sample.<i>`) once every group is expanded.
    @MainActor func portBSampleCount(limit: Int = 40) -> Int {
        portBExpandAllSampleGroups()
        var n = 0
        while n < limit, element(AX.Person.sample(n)).exists { n += 1 }
        return n
    }
}
