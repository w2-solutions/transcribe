import XCTest

// Mac-only helpers: keyboard shortcuts, context menus, and buttons and fields whose identifier macOS does not
// always carry into the tree (confirmation dialogs and alert fields).

extension XCUIApplication {
    /// The state probe of an element whose value macOS does not publish (a role-less container: a home row, the
    /// empty timeline): `<id>.state`, a 1 pt static text carrying the value (`macStateProbe`, Mac Debug only).
    @MainActor func macState(_ id: String) -> XCUIElement {
        element(id + ".state")
    }

    /// Presses a menu shortcut, such as ⌘N.
    @MainActor func shortcut(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags = .command) {
        typeKey(key, modifierFlags: modifiers)
    }

    /// The app menu. UI tests run the Debug build, which `project.yml` names Transcribe Debug.
    @MainActor var appMenu: XCUIElement { menuBars.menuBarItems["Transcribe Debug"] }

    /// A button by its identifier, falling back to its title. SwiftUI on macOS does not always pass an identifier
    /// from a button inside a confirmation dialog or an alert to the accessibility tree.
    @MainActor func button(_ id: String?, title: String, timeout: TimeInterval = 5,
                           file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if let id {
            let byID = element(id)
            if byID.waitForExistence(timeout: 1) { return byID }
        }
        // Inside a window (dialogs and sheets included), never the Touch Bar's copy of the same button.
        let byTitle = windows.buttons.matching(NSPredicate(format: "label == %@ OR title == %@", title, title)).firstMatch
        XCTAssertTrue(byTitle.waitForExistence(timeout: timeout), "No button \(id ?? "") or “\(title)”", file: file, line: line)
        return byTitle
    }

    /// Opens Settings (⌘,) at a pane of the sidebar window (the glass build of 2026-12-19, `settings-glass.md`). The
    /// old tab names still work and land on the pane that holds what the tab held: `general`, `recording`,
    /// `summaries`, `icloud`, `sharing`, `claude`, `updates` (→ About, where Check for Updates and the automatic checks
    /// moved) and `about`; `shortcuts` is General (the recorders and Reset to Defaults are there; the permissions are
    /// in Dictation) and `models` is Summaries & Models at its Models segment; any other name is a pane's raw value
    /// (`overview`, `calls`, `alwaysOn`, `dictation`). Clicks the sidebar row `settings.pane.<raw>` and waits for that
    /// pane's `settings.screen`.
    @MainActor func openSettings(tab name: String, file: StaticString = #filePath, line: UInt = #line) {
        let panes = ["updates": "about", "troubleshooting": "about", "shortcuts": "general", "models": "summaries"]
        let pane = panes[name] ?? name
        typeKey(",", modifierFlags: .command)
        waitFor(AX.Settings.sidebarWindow, file: file, line: line)
        waitFor(AX.Settings.pane(pane), file: file, line: line).click()
        waitFor(AX.Settings.screen, file: file, line: line)
        let titles = ["overview": "Overview", "icloud": "iCloud", "sharing": "Sharing", "claude": "AI app access",
                      "recording": "Recording", "calls": "Calls", "alwaysOn": "Always-on", "dictation": "Dictation",
                      "summaries": "Summaries & Models", "general": "General", "about": "About"]
        if let title = titles[pane] {
            Wait.value(element(AX.MacSettings.paneTitle), equals: title, file: file, line: line)
        }
        // Summaries & Models keeps the half it last showed while it stays the pane on screen: choose it.
        if pane == "summaries" {
            chooseSummariesSegment(name == "models" ? "models" : "summaries", file: file, line: line)
        }
    }

    /// Settings → Summaries & Models: chooses a half with the header's Summaries | Models control
    /// (`settings.summaries.segment.<raw>`). It clicks the segment whether or not it is the chosen one, and reads
    /// nothing back: the control is a container, whose value macOS may not publish, so the caller waits for what that
    /// half shows (`AX.Summaries.models` on Models).
    @MainActor func chooseSummariesSegment(_ raw: String, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.MacSettings.summariesSegmentOption(raw), file: file, line: line).click()
    }

    /// The text field of the frontmost alert or sheet (its identifier, or the first field in a dialog or sheet).
    @MainActor func dialogTextField(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let byID = element(id)
        if byID.waitForExistence(timeout: 2) { return byID }
        // Alerts first, and never the tag picker's own search field behind an alert (G4: Rename… over Manage Tags).
        let notPicker = NSPredicate(format: "identifier != %@", "tags.field")
        for candidate in [alerts.textFields.firstMatch, sheets.textFields.matching(notPicker).firstMatch,
                          dialogs.textFields.matching(notPicker).firstMatch] {
            if candidate.waitForExistence(timeout: 1) { return candidate }
        }
        XCTFail("No text field \(id) in a dialog", file: file, line: line)
        return byID
    }

    /// Right-clicks an element and chooses a context-menu item; a path opens submenus on the way
    /// (["Move to folder", "Work"]).
    @MainActor func contextMenu(on target: XCUIElement, choose path: [String],
                                file: StaticString = #filePath, line: UInt = #line) {
        target.rightClick()
        for (i, title) in path.enumerated() {
            let item = openMenuItem(matching: NSPredicate(format: "identifier == %@ OR title == %@ OR label == %@",
                                                          title, title, title))
            XCTAssertTrue(item.exists, "No menu item “\(title)”", file: file, line: line)
            if i < path.count - 1 { item.hover() }
            item.click()
        }
    }

    /// The first menu item matching `predicate` in a menu that is open (a context menu, a button's menu), waiting up
    /// to `timeout` for one. The menu bar's menus keep their items in the tree while closed, and some share a title
    /// with a context menu's or a button menu's item (File → Tags…, Edit → Copy Transcript): `firstMatch` took the
    /// closed menu bar's item, which was disabled or acted on another recording, so a row's Tags… and Copy Transcript
    /// and the recording window's ⋯ Tags… seemed to do nothing (T5). So the menu bar's own matches are left out (by
    /// frame), and a hittable item is preferred; failing both, the first match, as before.
    @MainActor func openMenuItem(matching predicate: NSPredicate, timeout: TimeInterval = 5) -> XCUIElement {
        let query = menuItems.matching(predicate)
        let first = query.firstMatch
        guard first.waitForExistence(timeout: timeout) else { return first }
        let deadline = Date().addingTimeInterval(2)
        var outsideBar: XCUIElement?
        repeat {
            let barFrames = menuBars.menuItems.matching(predicate).allElementsBoundByIndex.map { $0.frame }
            for item in query.allElementsBoundByIndex where item.exists && !barFrames.contains(item.frame) {
                if item.isHittable { return item }
                if outsideBar == nil { outsideBar = item }
            }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return outsideBar ?? first
    }
}

// MARK: Redesign (F1, Mac, ported to the home of 2026-12-16): tags, unnamed voices, menus with a primary action.

extension XCUIApplication {
    /// Filters the timeline by the tag with this name: the header's Tag ▾ menu (`mac.home.menu.tag`), the tag's item
    /// toggled on (the sidebar's tag rows went with the sidebar in the redesign of 2026-12-16). Choosing a tag that
    /// is already on turns it off, as the menu's checkmark toggle does.
    @MainActor func selectSidebarTag(named name: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = sidebarTag(named: name, file: file, line: line)
        item.click()
    }

    /// Opens the header's Tag ▾ menu and returns its item for the tag with this name (the item reads the tag's name,
    /// its title "💼  Work" with the emoji before it); fails the test when there is none. The menu stays open: click
    /// the item, or press Esc.
    @MainActor @discardableResult
    func sidebarTag(named name: String, timeout: TimeInterval = 10,
                    file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        showSearchScopeBar(file: file, line: line)
        waitFor(AX.MacHome.menu("tag"), timeout: timeout, file: file, line: line).click()
        let item = menuItems.matching(NSPredicate(
            format: "label == %@ OR title == %@ OR title ENDSWITH %@", name, name, "  " + name)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Tag ▾ has no “\(name)”", file: file, line: line)
        return item
    }

    /// The tag names the header's Tag ▾ menu lists, in order (without their emoji), read by opening it and closing
    /// it again with Esc.
    @MainActor func sidebarTagNames() -> [String] {
        showSearchScopeBar()
        let menu = element(AX.MacHome.menu("tag"))
        guard menu.waitForExistence(timeout: 10) else { return [] }
        menu.click()
        _ = menuItems.matching(NSPredicate(format: "title == %@", "Manage Tags…")).firstMatch.waitForExistence(timeout: 5)
        var names: [String] = []
        for item in menu.descendants(matching: .menuItem).allElementsBoundByIndex {
            let title = item.title
            if title.isEmpty || title == "Manage Tags…" || title == "No tags yet" { continue }
            if let range = title.range(of: "  ") {
                names.append(String(title[range.upperBound...]))
            } else {
                names.append(title)
            }
        }
        typeKey(.escape, modifierFlags: [])
        return names
    }

    /// Mac People: shows People (the header's Recordings | People control) and waits for the first unnamed voice row
    /// (`people.unnamed.row.0`, under "Needs a name · N", which the Mac never folds away).
    @MainActor func openUnnamedVoices(file: StaticString = #filePath, line: UInt = #line) {
        openMacPeople(file: file, line: line)
        waitFor(AX.People.unnamedRow(0), file: file, line: line)
    }

    /// Opens the menu of a `Menu(primaryAction:)` (the transcript's Copy), then chooses the item by identifier or, as
    /// macOS menus may not carry identifiers, by title. The record key's menu is not one of these since round 2: use
    /// `openRecordMenu()`.
    @MainActor func chooseFromMenu(_ menuID: String, item title: String, id itemID: String? = nil,
                                   file: StaticString = #filePath, line: UInt = #line) {
        openPrimaryActionMenu(menuID, file: file, line: line)
        chooseMenuItem(title, id: itemID, file: file, line: line)
    }

    /// Opens the menu of a `Menu(primaryAction:)` by its arrow. On the Mac it is a split button (`PopUpButton`): a
    /// `Button` child runs the primary action and a `MenuButton` child, the arrow, opens the menu. A press and hold
    /// on the button never opened it under XCUITest (first Mac run, 2026-12-04), and the Copy control hid its arrow
    /// until F2.
    /// The body of a `Menu(primaryAction:)` split button (its `Button` child), which runs the primary action. Its
    /// arrow, the `MenuButton` beside it, opens the menu, and the split button's centre is the line between the two.
    /// Since the glass build of 2026-12-19 the transcript's Copy is a pair in the toolbar group: `transcript.copyButton`
    /// is the button itself and `transcript.copyButton.menu` its arrow (`CopyControl(glass:)`); where `<id>.menu`
    /// exists the element with `menuID` is returned as the body.
    @MainActor func primaryActionButton(_ menuID: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let whole = waitFor(menuID, file: file, line: line)
        if element(menuID + ".menu").exists { return whole }
        let body = whole.buttons.firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5), "\(menuID) has no button", file: file, line: line)
        return body
    }

    @MainActor func openPrimaryActionMenu(_ menuID: String, file: StaticString = #filePath, line: UInt = #line) {
        // The glass toolbar's split pair: the arrow is an element of its own (`<id>.menu`).
        waitFor(menuID, file: file, line: line)
        let pairArrow = element(menuID + ".menu")
        if pairArrow.exists {
            pairArrow.click()
            return
        }
        let arrow = element(menuID).menuButtons.firstMatch
        XCTAssertTrue(arrow.waitForExistence(timeout: 5), "\(menuID) has no menu arrow", file: file, line: line)
        arrow.click()
    }

    /// Opens the record menu (with Mac audio the three verbs "Record Mic and Mac Audio", "Record Microphone Only" and
    /// "Record Mac Audio Only", `mac.toolbar.record.source.<raw>`; then Import Audio… and Always-On Listening…): a
    /// click on the Record capsule's chevron in the top bar (`mac.home.source`, label "Record From", value the source;
    /// glass build of 2026-12-19). The capsule has no right-click menu any more. A click on "Record" itself
    /// (`mac.home.recordControl`) records.
    @MainActor func openRecordMenu(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.MacHome.source, file: file, line: line).click()
    }

    /// Opens the record key's menu (`openRecordMenu()`) and chooses an item by identifier or title.
    @MainActor func chooseFromRecordMenu(_ title: String, id itemID: String? = nil,
                                         file: StaticString = #filePath, line: UInt = #line) {
        openRecordMenu(file: file, line: line)
        chooseMenuItem(title, id: itemID, file: file, line: line)
    }

    /// Opens a plain `Menu` (the transcript's ⋯, a person chip, a header menu, the Recording window's ⋯) with a click
    /// and chooses an item.
    @MainActor func chooseFromPlainMenu(_ menuID: String, item title: String, id itemID: String? = nil,
                                        file: StaticString = #filePath, line: UInt = #line) {
        waitFor(menuID, file: file, line: line).click()
        chooseMenuItem(title, id: itemID, file: file, line: line)
    }

    /// The open menu's item with this identifier or title.
    @MainActor func chooseMenuItem(_ title: String, id itemID: String? = nil,
                                   file: StaticString = #filePath, line: UInt = #line) {
        // Never a closed menu bar menu's item of the same title (`openMenuItem`).
        let item = openMenuItem(matching: NSPredicate(format: "identifier == %@ OR title == %@", itemID ?? title, title))
        XCTAssertTrue(item.exists, "No menu item “\(title)”", file: file, line: line)
        item.click()
    }

    /// Chooses File (or another menu bar menu) → item, hovering through submenus on the way (["Record From", "Mac
    /// audio only"]).
    @MainActor func chooseMenuBar(_ menu: String, _ path: [String], file: StaticString = #filePath, line: UInt = #line) {
        menuBars.menuBarItems[menu].click()
        for (i, title) in path.enumerated() {
            let item = menuBars.menuItems[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "\(menu) has no “\(title)”", file: file, line: line)
            if i < path.count - 1 { item.hover() } else { item.click() }
        }
    }

    /// Closes the Settings window (⌘W while it is in front), so the next opening shows the pane a link chose.
    @MainActor func closeSettingsWindow(file: StaticString = #filePath, line: UInt = #line) {
        let window = windows.containing(.any, identifier: AX.Settings.screen).firstMatch
        guard window.exists else { return }
        window.click()
        typeKey("w", modifierFlags: .command)
        XCTAssertTrue(window.waitForNonExistence(timeout: 5), "The Settings window stayed open", file: file, line: line)
    }

    /// A text (static text, or any element whose label or value is `text`) inside `container`.
    @MainActor func text(_ text: String, in container: XCUIElement) -> XCUIElement {
        container.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR value == %@", text, text)).firstMatch
    }

    /// Waits until the element is gone or cannot be clicked (a collapsed sidebar may keep its rows, hidden).
    @MainActor func waitUntilHidden(_ id: String, timeout: TimeInterval = 5,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let e = element(id)
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { !e.exists || !e.isHittable }
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [hidden], timeout: timeout), .completed, "\(id) is still showing",
                       file: file, line: line)
    }
}

// MARK: The home of 2026-12-16 (tranche 3.3a): the timeline, its header menus, People.

extension XCUIApplication {
    /// Opens a timeline row (`home.row.<i>`) with a click on its title: the row's centre can land on its inline ask
    /// ("Is this Karan?") or its people line.
    @MainActor func openHomeRow(_ i: Int, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.Home.row(i), timeout: 20, file: file, line: line)
        waitFor(AX.Home.rowTitle(i), file: file, line: line).click()
    }

    /// The index of the timeline row whose title reads `title` (`home.row.<i>.title`, a Mac static text with its
    /// words in `value`), in display order; fails the test when no row has it within `timeout`.
    @MainActor func homeRowIndex(titled title: String, timeout: TimeInterval = 10,
                                 file: StaticString = #filePath, line: UInt = #line) -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for i in 0..<60 {
                let row = element(AX.Home.rowTitle(i))
                guard row.exists else { break }
                if row.textValue == title { return i }
            }
            _ = element(AX.Home.timeline).waitForExistence(timeout: 0.5)
        } while Date() < deadline
        XCTFail("No timeline row titled “\(title)”", file: file, line: line)
        return 0
    }

    /// The timeline row whose VoiceOver label begins with `prefix`: a shared copy reads "From Sam, Planning the site
    /// visit, …" (`HomeRow.accessibilitySummary`).
    @MainActor func homeRow(labelBeginning prefix: String, timeout: TimeInterval = 15,
                            file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = descendants(matching: .any).matching(NSPredicate(
            format: "identifier MATCHES %@ AND label BEGINSWITH %@", "home\\.row\\.[0-9]+", prefix)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "No timeline row “\(prefix)…”", file: file, line: line)
        return row
    }

    /// The index of a row element found by `homeRow(labelBeginning:)` (`home.row.<i>` → i), for its child ids.
    @MainActor func homeRowIndex(of row: XCUIElement) -> Int {
        Int(row.identifier.replacingOccurrences(of: "home.row.", with: "")) ?? 0
    }

    /// Waits until a timeline row is processed: its status probe (`home.row.<i>.status`) reads new or ready (the old
    /// `waitForFinished(card:)`).
    @MainActor func waitForHomeRowFinished(_ i: Int, timeout: TimeInterval = 45,
                                           file: StaticString = #filePath, line: UInt = #line) {
        Wait.value(element(AX.Home.rowStatus(i)), in: ["new", "ready"], timeout: timeout, file: file, line: line)
    }

    /// Shows People (the header's Recordings | People control) and waits for it.
    @MainActor func openMacPeople(file: StaticString = #filePath, line: UInt = #line) {
        if !element(AX.People.macScreen).exists {
            waitFor(AX.MacHome.people, timeout: 20, file: file, line: line).click()
        }
        waitFor(AX.People.macScreen, timeout: 15, file: file, line: line)
    }

    /// Shows Recordings again (the header's control) and waits for the timeline's column.
    @MainActor func openMacRecordings(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.MacHome.recordings, file: file, line: line).click()
        waitFor(AX.MacHome.column, timeout: 15, file: file, line: line)
    }

    /// People's saved voice row with this name (`people.voice.<i>`, value the name, "You" first); fails the test when
    /// there is none within `timeout`.
    @MainActor @discardableResult
    func peopleVoice(named name: String, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for i in 0..<60 {
                let row = element(AX.People.voice(i))
                guard row.exists else { break }
                if (row.value as? String) == name { return row }
            }
            _ = element(AX.People.macList).waitForExistence(timeout: 0.5)
        } while Date() < deadline
        XCTFail("People has no voice “\(name)”", file: file, line: line)
        return element(AX.People.voice(0))
    }

    /// Whether People lists a saved voice with this name now (no waiting).
    @MainActor func peopleHasVoice(named name: String) -> Bool {
        for i in 0..<60 {
            let row = element(AX.People.voice(i))
            guard row.exists else { return false }
            if (row.value as? String) == name { return true }
        }
        return false
    }

    /// Opens a header menu (`person`, `tag`, `when`, `whose`: `mac.home.menu.<name>`) and chooses an item by its
    /// identifier (`mac.home.menu.<name>.<item>`) or title.
    @MainActor func chooseFromHeaderMenu(_ menu: String, item title: String, id itemID: String? = nil,
                                         file: StaticString = #filePath, line: UInt = #line) {
        showSearchScopeBar(file: file, line: line)
        waitFor(AX.MacHome.menu(menu), file: file, line: line).click()
        chooseMenuItem(title, id: itemID, file: file, line: line)
    }

    /// Opens Manage Tags (the header's Tag menu → Manage Tags…; the ⋯ menu held it until 2026-12-18) and waits for its
    /// sheet (`tags.sheet`).
    @MainActor func openManageTags(file: StaticString = #filePath, line: UInt = #line) {
        chooseFromHeaderMenu("tag", item: "Manage Tags…", id: AX.MacHome.menuItem("tag", "manage"), file: file, line: line)
        waitFor(AX.Tags.sheet, file: file, line: line)
    }
}

// MARK: The glass build of 2026-12-19 (`mac-shell-glass.md`, `recording-in-place.md`, `transcript-redesign.md` "Glass
// build"). Written without a compiler; never run.

extension XCUIApplication {
    /// Shows the scope bar under the top bar (`mac.shell.scopeBar`: the Person, Tag, When and From menus,
    /// `mac.home.menu.<slug>`), which is drawn only while searching: a click in the search field (`mac.home.search`)
    /// gives it the focus. Does nothing when a menu already shows (the search holds words or a choice).
    @MainActor func showSearchScopeBar(file: StaticString = #filePath, line: UInt = #line) {
        if element(AX.MacHome.menu("tag")).exists { return }
        waitFor(AX.MacHome.search, timeout: 15, file: file, line: line).click()
        waitFor(AX.MacHome.menu("tag"), file: file, line: line)
    }

    /// Shows the transcript inspector's Info tab (`inspector.tab.info`), where the people chips
    /// (`transcript.chip.<i>`), the space, the tags and "Shared with" are while the inspector is drawn (it is open by
    /// default). Does nothing when there is no Info tab: the inspector is closed or does not fit, and the transcript's
    /// own column then holds them as before; a shared copy's inspector has no Info tab either.
    @MainActor func showTranscriptInfo(timeout: TimeInterval = 5) {
        let tab = element(AX.Inspector.tab("info"))
        if tab.waitForExistence(timeout: timeout), tab.isHittable { tab.click() }
    }

    /// Shows the transcript inspector's Summary tab (`inspector.tab.summary`), where the Summary card is while the
    /// inspector is drawn. Does nothing when there is no such tab (the column then holds the card).
    @MainActor func showTranscriptSummary(timeout: TimeInterval = 5) {
        let tab = element(AX.Inspector.tab("summary"))
        if tab.waitForExistence(timeout: timeout), tab.isHittable { tab.click() }
    }

    /// Opens a plain `Menu` with a click and walks a path through its submenus (the transcript's ⋯ → "AI" →
    /// "Summarise Again"), as `contextMenu(on:choose:)` does for a context menu.
    @MainActor func chooseFromPlainMenu(_ menuID: String, path: [String],
                                        file: StaticString = #filePath, line: UInt = #line) {
        waitFor(menuID, file: file, line: line).click()
        for (i, title) in path.enumerated() {
            let item = openMenuItem(matching: NSPredicate(format: "identifier == %@ OR title == %@ OR label == %@",
                                                          title, title, title))
            XCTAssertTrue(item.exists, "No menu item “\(title)”", file: file, line: line)
            if i < path.count - 1 { item.hover() }
            item.click()
        }
    }

    /// Waits for the running recording in the main window's detail pane (`recording.screen`; a start from inside the
    /// app: ⌘N, the Record capsule, its menu, the Record menu). A start from a shortcut, the menu bar item or a call
    /// prompt still opens the Recording window (`mac.recordingWindow`).
    @MainActor @discardableResult
    func waitForRecordingPane(timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        waitFor(AX.Recording.screen, timeout: timeout, file: file, line: line)
    }

    /// The pane's "Pop Out": the recording moves to the small Recording window (`mac.recordingWindow`), which has the
    /// Hide button (`recording.minimiseButton`) the pane has not.
    @MainActor func popOutRecording(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.RecordingPane.popOut, file: file, line: line).click()
        waitFor(AX.Mac.recordingWindow, file: file, line: line)
    }
}

extension XCUIElement {
    /// Whether this element has keyboard focus (macOS exposes it as the `hasKeyboardFocus` attribute).
    @MainActor var hasKeyboardFocusValue: Bool {
        (value(forKey: "hasKeyboardFocus") as? Bool) ?? false
    }
}
