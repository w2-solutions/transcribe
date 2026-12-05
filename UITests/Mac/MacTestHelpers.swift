import XCTest

// Mac-only helpers: keyboard shortcuts, context menus, and buttons and fields whose identifier macOS does not
// always carry into the tree (confirmation dialogs and alert fields).

extension XCUIApplication {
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

    /// Opens Settings (⌘,) at a tab: `general`, `recording`, `icloud`, `shortcuts`, `claude`, `updates` or `about`.
    /// Clicks the tab by `settings.tab.<name>`, falling back to its title, because a `TabView` tab item's identifier
    /// may not reach XCUITest. Waits for that tab's `settings.screen`.
    @MainActor func openSettings(tab name: String, file: StaticString = #filePath, line: UInt = #line) {
        let titles = ["general": "General", "recording": "Recording", "summaries": "Summaries", "icloud": "iCloud",
                      "shortcuts": "Shortcuts", "claude": "Claude", "updates": "Updates", "about": "About"]
        typeKey(",", modifierFlags: .command)
        let byID = element(AX.Settings.tab(name))
        if byID.waitForExistence(timeout: 3) {
            byID.click()
        } else {
            let title = titles[name] ?? name
            let byTitle = windows.toolbars.buttons.matching(
                NSPredicate(format: "label == %@ OR title == %@", title, title)).firstMatch
            let tab = byTitle.waitForExistence(timeout: 2) ? byTitle : button(nil, title: title, file: file, line: line)
            tab.click()
        }
        waitFor(AX.Settings.screen, file: file, line: line)
    }

    /// The text field of the frontmost alert or sheet (its identifier, or the first field in a dialog or sheet).
    @MainActor func dialogTextField(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let byID = element(id)
        if byID.waitForExistence(timeout: 2) { return byID }
        for candidate in [dialogs.textFields.firstMatch, sheets.textFields.firstMatch, alerts.textFields.firstMatch] {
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
            let item = menuItems[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "No menu item “\(title)”", file: file, line: line)
            if i < path.count - 1 { item.hover() }
            item.click()
        }
    }
}

// MARK: Redesign (F1, Mac): the sidebar's tags, the unnamed voices group, menus with a primary action, Settings.

extension XCUIApplication {
    /// Selects a sidebar tag by its name. The rows are `mac.sidebar.tag.<i>` in name order, and each reads
    /// "Tag, Work" to VoiceOver (`TagCopy.chipLabel`), so the row is found by its label, its value or the name's text
    /// inside it. (The shared `selectTagFilter(named:)` matches the bare name only.)
    @MainActor func selectSidebarTag(named name: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = sidebarTag(named: name, file: file, line: line)
        row.click()
    }

    /// The sidebar row of the tag with this name; fails the test when there is none.
    @MainActor @discardableResult
    func sidebarTag(named name: String, timeout: TimeInterval = 10,
                    file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for i in 0..<40 {
                let row = element(AX.Mac.sidebarTag(i))
                guard row.exists else { break }
                if Self.names(row, name) { return row }
            }
            _ = element(AX.Mac.sidebarTags).waitForExistence(timeout: 0.5)
        } while Date() < deadline
        XCTFail("No sidebar tag “\(name)”", file: file, line: line)
        return element(AX.Mac.sidebarTag(0))
    }

    /// The tag names the sidebar lists, in order (`mac.sidebar.tag.0`, `.1`, …).
    @MainActor func sidebarTagNames() -> [String] {
        var names: [String] = []
        for i in 0..<40 {
            let row = element(AX.Mac.sidebarTag(i))
            guard row.exists else { break }
            let label = row.label.hasPrefix("Tag, ") ? String(row.label.dropFirst(5)) : row.label
            if !label.isEmpty {
                names.append(label)
            } else {
                names.append(row.staticTexts.firstMatch.exists ? row.staticTexts.firstMatch.textValue : "")
            }
        }
        return names
    }

    @MainActor private static func names(_ row: XCUIElement, _ name: String) -> Bool {
        if row.label == name || row.label == "Tag, \(name)" || (row.value as? String) == name { return true }
        return row.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", name, name)).firstMatch.exists
    }

    /// Mac Voices: opens the collapsed "Unnamed voices · N" group (`voices.waitingSection`, the disclosure's title)
    /// so `voices.waiting.<i>` rows exist. A click on the title may not toggle a `DisclosureGroup` on the Mac, so its
    /// triangle is clicked when the rows do not appear.
    @MainActor func openUnnamedVoices(file: StaticString = #filePath, line: UInt = #line) {
        let title = waitFor(AX.Voices.waitingSection, file: file, line: line)
        if element(AX.Voices.waiting(0)).exists { return }
        title.click()
        if !element(AX.Voices.waiting(0)).waitForExistence(timeout: 2) {
            let triangle = element(AX.Mac.voiceList).disclosureTriangles.firstMatch
            if triangle.exists { triangle.click() }
        }
        waitFor(AX.Voices.waiting(0), file: file, line: line)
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

    /// Opens the record key's menu (round 2, D6: the key floats at the foot of the list column): its chevron
    /// (`mac.toolbar.record.menu`) when Mac audio is offered, else a right-click on the key. A click on the key itself
    /// records; holding it down no longer opens the menu.
    @MainActor func openRecordMenu(file: StaticString = #filePath, line: UInt = #line) {
        let chevron = element(AX.Mac.toolbarRecordMenu)
        if chevron.waitForExistence(timeout: 3) {
            chevron.click()
        } else {
            let key = element(AX.Mac.toolbarRecordSourceMenu).exists ? element(AX.Mac.toolbarRecordSourceMenu)
                : waitFor(AX.Mac.toolbarRecord, file: file, line: line)
            key.rightClick()
        }
    }

    /// Opens the record key's menu (`openRecordMenu()`) and chooses an item by identifier or title.
    @MainActor func chooseFromRecordMenu(_ title: String, id itemID: String? = nil,
                                         file: StaticString = #filePath, line: UInt = #line) {
        openRecordMenu(file: file, line: line)
        chooseMenuItem(title, id: itemID, file: file, line: line)
    }

    /// Opens a plain toolbar `Menu` (the transcript's ⋯, the Recording window's ⋯) with a click and chooses an item.
    @MainActor func chooseFromPlainMenu(_ menuID: String, item title: String, id itemID: String? = nil,
                                        file: StaticString = #filePath, line: UInt = #line) {
        waitFor(menuID, file: file, line: line).click()
        chooseMenuItem(title, id: itemID, file: file, line: line)
    }

    /// The open menu's item with this identifier or title.
    @MainActor func chooseMenuItem(_ title: String, id itemID: String? = nil,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let item = menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@", itemID ?? title, title))
            .firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No menu item “\(title)”", file: file, line: line)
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

    /// Closes the Settings window (⌘W while it is in front), so the next opening shows the tab a link chose.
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

extension XCUIElement {
    /// Whether this element has keyboard focus (macOS exposes it as the `hasKeyboardFocus` attribute).
    @MainActor var hasKeyboardFocusValue: Bool {
        (value(forKey: "hasKeyboardFocus") as? Bool) ?? false
    }
}
