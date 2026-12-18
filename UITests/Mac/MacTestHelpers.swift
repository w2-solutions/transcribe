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

    /// Opens Settings (⌘,) at a pane of the sidebar window (redesign of 2026-12-16, `settings-redesign.md` "Mac"). The
    /// old tab names still work and land on the pane that holds what the tab held: `general`, `recording`,
    /// `summaries`, `icloud`, `sharing`, `shortcuts`, `claude`, `updates` (→ About, where Check for Updates and the
    /// automatic checks moved) and `about`; any other name is a pane's raw value (`overview`, `alwaysOn`, `dictation`).
    /// Clicks the sidebar row `settings.pane.<raw>` and waits for that pane's `settings.screen`.
    @MainActor func openSettings(tab name: String, file: StaticString = #filePath, line: UInt = #line) {
        let panes = ["updates": "about", "troubleshooting": "about"]
        let pane = panes[name] ?? name
        typeKey(",", modifierFlags: .command)
        waitFor(AX.Settings.sidebarWindow, file: file, line: line)
        waitFor(AX.Settings.pane(pane), file: file, line: line).click()
        waitFor(AX.Settings.screen, file: file, line: line)
        let titles = ["overview": "Overview", "icloud": "iCloud", "sharing": "Sharing", "claude": "AI apps",
                      "recording": "Recording", "alwaysOn": "Always-on", "shortcuts": "Shortcuts",
                      "dictation": "Dictation", "models": "Models", "summaries": "Summaries", "general": "General", "about": "About"]
        if let title = titles[pane] {
            Wait.value(element(AX.MacSettings.paneTitle), equals: title, file: file, line: line)
        }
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
        waitFor(AX.MacHome.menu("tag"), timeout: timeout, file: file, line: line).click()
        let item = menuItems.matching(NSPredicate(
            format: "label == %@ OR title == %@ OR title ENDSWITH %@", name, name, "  " + name)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Tag ▾ has no “\(name)”", file: file, line: line)
        return item
    }

    /// The tag names the header's Tag ▾ menu lists, in order (without their emoji), read by opening it and closing
    /// it again with Esc.
    @MainActor func sidebarTagNames() -> [String] {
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
    /// (`people.unnamed.row.0`, under "Unnamed voices · N", which the Mac never folds away).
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
    @MainActor func primaryActionButton(_ menuID: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let body = waitFor(menuID, file: file, line: line).buttons.firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5), "\(menuID) has no button", file: file, line: line)
        return body
    }

    @MainActor func openPrimaryActionMenu(_ menuID: String, file: StaticString = #filePath, line: UInt = #line) {
        let arrow = waitFor(menuID, file: file, line: line).menuButtons.firstMatch
        XCTAssertTrue(arrow.waitForExistence(timeout: 5), "\(menuID) has no menu arrow", file: file, line: line)
        arrow.click()
    }

    /// Opens the record menu (pick a source, Import Audio…, Always-On Listening…): the record key's right-click menu
    /// (`mac.home.recordControl`, the home of 2026-12-16). The capsule's source words (`mac.home.source`) open the same
    /// menu with a click when Mac audio is offered. A click on the key itself records.
    @MainActor func openRecordMenu(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(AX.MacHome.recordControl, file: file, line: line).rightClick()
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

extension XCUIElement {
    /// Whether this element has keyboard focus (macOS exposes it as the `hasKeyboardFocus` attribute).
    @MainActor var hasKeyboardFocusValue: Bool {
        (value(forKey: "hasKeyboardFocus") as? Bool) ?? false
    }
}
