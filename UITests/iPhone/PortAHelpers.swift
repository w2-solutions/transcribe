import XCTest

// Helpers for the iPhone flow tests ported to the redesign's root (tranche 3.2a): the tab bar (`TabShell`), Recordings
// (`HomeView`), the transcript's people chips, People, Search and Settings as tabs. The shared helpers in
// `UITests/Shared` that drive the old Library (`openCard`, `openSettings`, `openVoices`, `waitForFinished`, …) are left
// to the swap; these are named `portA…` so they never clash with what replaces them.

extension XCUIApplication {
    // MARK: Tabs

    /// Chooses a tab (`AX.Tabs.*`) and waits for its root screen. Choosing the selected tab pops it to its root, so a
    /// second press is made when the root does not show at once (the tab was already selected with a screen pushed).
    @MainActor @discardableResult
    func portAOpenTab(_ tab: String, root: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let button = waitFor(tab, timeout: timeout, file: file, line: line)
        button.press()
        let screen = element(root)
        if !screen.waitForExistence(timeout: 3) { button.press() }
        return waitFor(root, file: file, line: line)
    }

    /// Recordings (the home), from any tab.
    @MainActor @discardableResult
    func portAOpenHome(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        portAOpenTab(AX.Tabs.recordings, root: AX.Home.screen, file: file, line: line)
    }

    /// People, from any tab.
    @MainActor @discardableResult
    func portAOpenPeople(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        portAOpenTab(AX.Tabs.people, root: AX.People.screen, file: file, line: line)
    }

    /// The Settings tab's root (`SettingsHome`).
    @MainActor @discardableResult
    func portAOpenSettings(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        portAOpenTab(AX.Tabs.settings, root: AX.Settings.root, file: file, line: line)
    }

    /// The Search tab, before anything is chosen.
    @MainActor @discardableResult
    func portAOpenSearch(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        portAOpenTab(AX.Tabs.search, root: AX.Search.tab, file: file, line: line)
    }

    // MARK: Recordings

    /// Waits for the home after launch.
    @MainActor @discardableResult
    func portAWaitForHome(timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        waitFor(AX.Home.screen, timeout: timeout, file: file, line: line)
    }

    /// Opens a home row: its summary element over the title line (as `HomeRedesignTests`; the middle of the card can
    /// land on the inline ask).
    @MainActor func portAOpenRow(_ i: Int, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.Home.rowStatus(i), timeout: timeout, file: file, line: line).press()
    }

    /// Waits until a home row has finished processing: its status reads "new" or "ready".
    @MainActor func portAWaitForFinished(row i: Int, timeout: TimeInterval = 45,
                                         file: StaticString = #filePath, line: UInt = #line) {
        Wait.value(element(AX.Home.rowStatus(i)), in: ["new", "ready"], timeout: timeout, file: file, line: line)
    }

    /// Presses the record key in the middle of the tab bar and waits for the recording screen.
    @MainActor func portAStartRecording(timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        let key = waitFor(AX.Home.recordKey, timeout: timeout, file: file, line: line)
        Wait.label(key, equals: "Start recording", file: file, line: line)
        key.press()
        waitFor(AX.Recording.screen, file: file, line: line)
    }

    // MARK: Settings

    /// Opens a Settings page from the tab's root, by its area (`SettingsArea.rawValue`): `alwaysOn`, `recording`,
    /// `summaries`, `general`, `about` are rows; `device`, `icloud`, `sharing` are steps of "Where your recordings are".
    @MainActor func portAOpenSettingsPage(_ area: String, file: StaticString = #filePath, line: UInt = #line) {
        portAOpenSettings(file: file, line: line)
        // Glass build (2026-12-19): the root has no Models row; Models opens from Summaries & Models' "Models" row.
        if area == "models" {
            scrollTo(AX.Settings.row("summaries"), file: file, line: line).press()
            waitFor(AX.Settings.screen, file: file, line: line)
            scrollTo(AX.Summaries.uses, file: file, line: line).press()
            waitFor(AX.Models.section, file: file, line: line)
            return
        }
        let id = ["device", "icloud", "sharing", "claude"].contains(area) ? AX.Settings.whereStep(area) : AX.Settings.row(area)
        scrollTo(id, file: file, line: line).press()
        waitFor(AX.Settings.screen, file: file, line: line)
    }

    // MARK: People

    /// The People list's row for a saved voice, by name (the row's value is the name).
    @MainActor func portAPersonRow(named name: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'people.voice.' AND value == %@", name)).firstMatch
    }

    // MARK: Transcript people chips

    /// Waits for people chip `i` to name a saved person, named by hand or recognised automatically.
    @MainActor func portAWaitChip(_ i: Int, person name: String, timeout: TimeInterval = 15,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let chip = waitFor(AX.Transcript.chip(i), timeout: timeout, file: file, line: line)
        Wait.until(chip, "(value == 'named' AND label == %@) OR (value == 'autoLabelled' AND label == %@)",
                   name, "\(name), recognised automatically", timeout: timeout, file: file, line: line)
    }

    /// Waits for people chip `i` to be recognised automatically as `name`.
    @MainActor func portAWaitChip(_ i: Int, recognised name: String, timeout: TimeInterval = 15,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let chip = waitFor(AX.Transcript.chip(i), timeout: timeout, file: file, line: line)
        Wait.until(chip, "value == 'autoLabelled' AND label == %@", "\(name), recognised automatically",
                   timeout: timeout, file: file, line: line)
    }

    /// Waits for people chip `i` to be the unnamed voice `name` ("Speaker 2").
    @MainActor func portAWaitChip(_ i: Int, unnamed name: String, timeout: TimeInterval = 15,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let chip = waitFor(AX.Transcript.chip(i), timeout: timeout, file: file, line: line)
        Wait.until(chip, "value == 'unnamed' AND label == %@", "\(name), not named",
                   timeout: timeout, file: file, line: line)
    }

    /// Waits for people chip `i` to suggest `name` ("Karan?").
    @MainActor func portAWaitChip(_ i: Int, suggesting name: String, timeout: TimeInterval = 15,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let chip = waitFor(AX.Transcript.chip(i), timeout: timeout, file: file, line: line)
        Wait.until(chip, "value == 'suggested' AND label == %@", "\(name)?, suggested",
                   timeout: timeout, file: file, line: line)
    }

    /// Any people chip that names `name` (named, recognised, discarded; not a suggestion, whose label is "Karan?").
    @MainActor func portAChip(naming name: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'transcript.chip.' AND (label == %@ OR label BEGINSWITH %@)",
            name, "\(name), ")).firstMatch
    }

    /// Presses people chip `i` and chooses an item of its menu, by its id (`AX.Transcript.chipMenu(i, slug)`) or, when
    /// the id does not reach the tree, its title.
    @MainActor func portAChooseChipMenu(_ i: Int, _ slug: String, title: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.Transcript.chip(i), file: file, line: line).press()
        let byID = element(AX.Transcript.chipMenu(i, slug))
        let item = byID.waitForExistence(timeout: 3) ? byID : buttons[title].firstMatch
        portATapWhenSteady(item, file: file, line: line)
    }

    /// Taps a menu item once it has stopped moving (a menu still opening drops the tap; iOS 27 may also report its
    /// items as not hittable), in its middle.
    @MainActor func portATapWhenSteady(_ item: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No menu item \(item)", file: file, line: line)
        var last = CGRect.null
        var steady = 0
        Wait.check(item, "the menu item to stop moving", timeout: 5, file: file, line: line) {
            let frame = $0.frame
            steady = frame == last ? steady + 1 : 0
            last = frame
            return steady >= 2
        }
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    // MARK: Search tab

    /// The Search tab's field at the bottom, focused.
    @MainActor func portASearchField(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let field = waitFor(AX.Search.bottomField, file: file, line: line)
        field.press()
        return field
    }

    /// Scrolls the Search tab until `id` is clear of the filter line and the field at the bottom (XCUITest calls a pill
    /// under them hittable, and a tap then lands on the line or the field; G3, 2026-12-16; the filter line since
    /// 2026-12-17, `search-tab.md`). Returns the element.
    @MainActor @discardableResult
    func portASearchShowAboveFilterLine(_ id: String, file: StaticString = #filePath,
                                        line: UInt = #line) -> XCUIElement {
        let e = scrollTo(id, file: file, line: line)
        let bar = element(AX.Search.chipLine)
        let field = element(AX.Search.bottomField)
        let top: () -> CGFloat? = {
            if bar.exists { return bar.frame.minY }
            return field.exists ? field.frame.minY : nil
        }
        for _ in 0..<4 {
            guard let limit = top(), e.frame.maxY > limit - 8 else { break }
            let start = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -150)))
        }
        return e
    }

    /// A pill of the Search tab's offers whose id starts with `prefix` (`search.person.`, `search.tag.`), by its label
    /// ("Person, Karan", "Tag, Ideas").
    @MainActor func portASearchPill(_ prefix: String, label: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label == %@", prefix, label)).firstMatch
    }

    /// Adds a filter once the offers have given way to the results (only the field adds one then): types `text` and
    /// chooses the first suggestion, which must read `suggestion`.
    @MainActor func portAAddFilterByTyping(_ text: String, suggestion: String,
                                           file: StaticString = #filePath, line: UInt = #line) {
        portASearchField(file: file, line: line).typeText(text)
        let first = waitFor(AX.Search.suggestion(0), file: file, line: line)
        Wait.label(first, contains: suggestion, file: file, line: line)
        first.press()
    }
}
