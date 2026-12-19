import XCTest

// Per-platform helpers shared by every UI test, on the iPhone and the Mac (`#if os(macOS)` branches).
// Created by the skeleton and handed over to WP8. Tests wait only with `waitForExistence` and predicate
// expectations; there is no `sleep` anywhere in the UI tests.

extension XCUIElement {
    /// Tap on iOS, click on macOS.
    @MainActor func press() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }

    /// The visible text of an element: `label` on iOS, `value` on macOS (a button's text stays in `label`).
    @MainActor var textValue: String {
        #if os(macOS)
        if let text = value as? String, !text.isEmpty { return text }
        // A menu button (a SwiftUI `Menu`) carries its accessibility label in `title`, not `label` (G3b).
        return label.isEmpty ? title : label
        #else
        label
        #endif
    }

    /// The on/off state of a switch (SwiftUI `Toggle`): its value is "1" or "0" (a number on macOS).
    @MainActor var isOn: Bool {
        let value = toggleControl.value
        if let number = value as? NSNumber { return number.boolValue }
        return (value as? String) == "1"
    }

    /// The switch itself: this element, or the switch (Mac: a switch or a checkbox) inside it.
    @MainActor var toggleControl: XCUIElement {
        if elementType == .switch || elementType == .checkBox { return self }
        #if os(macOS)
        let inner = switches.firstMatch
        return inner.exists ? inner : checkBoxes.firstMatch
        #else
        return switches.firstMatch
        #endif
    }

    /// Flips a SwiftUI `Toggle`. The identifier can land on the row or on the switch; either way the switch
    /// itself is tapped, because tapping the centre of a full-width row misses the control.
    @MainActor func flipSwitch() {
        let target = toggleControl
        #if os(macOS)
        target.click()
        #else
        // The thumb sits at the trailing edge of the switch element.
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        #endif
    }
}

extension XCUIApplication {
    /// Any element with this accessibility identifier, whatever its type. iOS 27 sometimes exposes the same
    /// identifier twice (a confirmation-dialog button nested in a button), so this takes the first match.
    @MainActor func element(_ id: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Waits for the element with this identifier; fails the test if it never appears.
    @MainActor @discardableResult
    func waitFor(_ id: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = element(id)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "Timed out waiting for \(id)", file: file, line: line)
        return e
    }

    /// Waits for the element with this identifier to go away; fails the test if it stays.
    @MainActor func waitForGone(_ id: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let e = element(id)
        XCTAssertTrue(e.waitForNonExistence(timeout: timeout), "\(id) is still on screen", file: file, line: line)
    }

    /// Asserts that a numbered list (`id(0)`, `id(1)`, …) shows exactly `count` rows.
    @MainActor func assertCount(_ count: Int, of id: (Int) -> String, timeout: TimeInterval = 10,
                                file: StaticString = #filePath, line: UInt = #line) {
        if count > 0 {
            XCTAssertTrue(element(id(count - 1)).waitForExistence(timeout: timeout),
                          "Expected \(id(count - 1)) to exist", file: file, line: line)
        }
        XCTAssertTrue(element(id(count)).waitForNonExistence(timeout: timeout),
                      "Expected no \(id(count)) (more than \(count) rows)", file: file, line: line)
    }

    /// Scrolls the frontmost scroll view until the element is hittable (or gives up after `maxSwipes`).
    /// On the Mac it scrolls with the wheel over the scroll view that holds the element (or the window).
    @MainActor @discardableResult
    func scrollTo(_ id: String, maxSwipes: Int = 8, up: Bool = true, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = element(id)
        var swipes = 0
        while !(e.exists && e.isHittable) && swipes < maxSwipes {
            #if os(macOS)
            let scrollView = scrollViews.containing(.any, identifier: id).firstMatch
            let target = scrollView.exists ? scrollView : windows.firstMatch
            target.scroll(byDeltaX: 0, deltaY: up ? -300 : 300)
            #else
            if up { swipeUp(velocity: .slow) } else { swipeDown(velocity: .slow) }
            #endif
            swipes += 1
        }
        XCTAssertTrue(e.exists && e.isHittable, "Could not scroll to \(id)", file: file, line: line)
        return e
    }

    /// Opens a timeline row (Recordings on the iPhone, the Mac home's left column) by its title area (the centre can
    /// land on a speaker name or a tag). Rows count from 0 across the day sections: `AX.Home.row(i)`. Since the swap of
    /// 2026-12-16 the old Library's `library.card.<i>` is gone.
    @MainActor func openCard(_ i: Int, file: StaticString = #filePath, line: UInt = #line) {
        let row = waitFor(AX.Home.row(i), file: file, line: line)
        #if os(macOS)
        // The row's title (`home.row.<i>.title`): the card starts after the 62 pt gutter, and a shared copy's first
        // line is its sender.
        _ = row
        waitFor(AX.Home.rowTitle(i), file: file, line: line).click()
        #else
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.15)).tap()
        #endif
    }

    /// iPhone: taps the navigation bar's back button. Mac: ⌘[, which only the Settings window's pushed pages answer
    /// (Sharing's person page): the main window has no stack since the swap of 2026-12-16 (a transcript or a person
    /// is a selection; go back to the list with `openMacRecordings()` or `openMacPeople()`).
    @MainActor func goBack() {
        #if os(macOS)
        typeKey("[", modifierFlags: .command)
        #else
        navigationBars.buttons.element(boundBy: 0).press()
        #endif
    }

    // MARK: Helpers for the new root (retargeted at the swap of 2026-12-16)

    /// Opens Settings: the Settings tab on the iPhone (waits for its root, `settings.root`), ⌘, on the Mac (waits for
    /// `settings.screen`).
    @MainActor func openSettings(file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        typeKey(",", modifierFlags: .command)
        waitFor(AX.Settings.screen, file: file, line: line)
        #else
        waitFor(AX.Tabs.settings, timeout: 20, file: file, line: line).press()
        waitFor(AX.Settings.root, file: file, line: line)
        #endif
    }

    /// Opens a Settings page by its `SettingsPage` raw value ("icloud", "alwaysOn", "troubleshooting"). iPhone: from
    /// the Settings tab's root (iCloud is a step of "Where your recordings are", Always-on a row, Troubleshooting a row
    /// of About). Mac: the sidebar window's pane of that name (Always-on has its own pane; Troubleshooting is in
    /// About), through `openSettings(tab:)` in `MacTestHelpers.swift`.
    @MainActor func openSettingsPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        let panes = ["icloud": "icloud", "alwaysOn": "alwaysOn", "troubleshooting": "about"]
        openSettings(tab: panes[page] ?? page, file: file, line: line)
        #else
        let rows = ["icloud": AX.Settings.whereStep("icloud"), "alwaysOn": AX.Settings.row("alwaysOn"),
                    "troubleshooting": AX.Settings.row("about")]
        guard let row = rows[page] else {
            XCTFail("No Settings page “\(page)” on the iPhone", file: file, line: line)
            return
        }
        if !element(row).exists { openSettings(file: file, line: line) }
        scrollTo(row, file: file, line: line).press()
        waitFor(AX.Settings.screen, file: file, line: line)
        if page == "troubleshooting" {
            scrollTo(AX.Settings.troubleshootingRow, file: file, line: line).press()
            waitFor(AX.Settings.screen, file: file, line: line)
        }
        #endif
    }

    /// Opens People (the old Voices): the People tab on the iPhone (waits for `people.screen`), the home's People
    /// section on the Mac (waits for `mac.people`).
    @MainActor func openVoices(file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        waitFor(AX.MacHome.people, timeout: 20, file: file, line: line).click()
        waitFor(AX.People.macScreen, file: file, line: line)
        #else
        waitFor(AX.Tabs.people, timeout: 20, file: file, line: line).press()
        waitFor(AX.People.screen, file: file, line: line)
        #endif
    }

    /// Waits until a timeline row has finished processing: its status reads "new" or "ready" (spec 7.5).
    @MainActor func waitForFinished(card i: Int, timeout: TimeInterval = 45,
                                    file: StaticString = #filePath, line: UInt = #line) {
        Wait.value(element(AX.Home.rowStatus(i)), in: ["new", "ready"], timeout: timeout, file: file, line: line)
    }

    /// Opens a transcript turn's context menu (long press on the iPhone, right-click on the Mac) on the turn's text
    /// and chooses an item. `item` is the item's identifier (`AX.Transcript.TurnMenu.*`) or, when no element has
    /// that identifier, its title ("Copy turn"; macOS menus may not carry identifiers).
    /// iPhone: scrolls the transcript until turn `i`'s text sits clear of the player and the ask field at the bottom
    /// (and below the top bar), so a tap reaches the turn and not the bar over it: the redesign's header pushes the
    /// turns down to the bottom of the screen (G3, 2026-12-16). Returns the turn's text. The Mac needs nothing.
    @discardableResult
    @MainActor func showTurn(_ i: Int, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let text = waitFor(AX.Transcript.turnText(i), file: file, line: line)
        #if os(iOS)
        let window = windows.firstMatch.frame
        let bottomBar = element(AX.Transcript.player).exists ? element(AX.Transcript.player).frame.minY : window.maxY - 150
        for _ in 0..<6 {
            let f = text.frame
            let start = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            if f.maxY > bottomBar - 8 {
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -min(f.maxY - bottomBar + 60, 300))))
            } else if f.minY < window.minY + 140 {
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: min(window.minY + 200 - f.minY, 300))))
            } else {
                break
            }
        }
        #endif
        return text
    }

    @MainActor func openTurnMenu(_ i: Int, choose item: String, file: StaticString = #filePath, line: UInt = #line) {
        let text = waitFor(AX.Transcript.turnText(i), file: file, line: line)
        #if os(macOS)
        text.rightClick()
        let choice = menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@", item, item)).firstMatch
        #else
        showTurn(i, file: file, line: line)
        text.press(forDuration: 1.0)
        let byID = element(item)
        let choice = byID.waitForExistence(timeout: 2) ? byID : buttons[item].firstMatch
        #endif
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "No turn menu item “\(item)”", file: file, line: line)
        choice.press()
    }

    /// Filters recordings by a tag, by its name (the old Library's chip bar and the Mac sidebar's tags went at the swap
    /// of 2026-12-16). iPhone: the Search tab's tag pill (`search.tag.<i>`). Mac: the home header's Tag menu
    /// (`mac.home.menu.tag`), then the item with that name.
    @MainActor func selectTagFilter(named name: String, file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        waitFor(AX.MacHome.menu("tag"), file: file, line: line).click()
        // macOS menus may not carry identifiers, so the item is found by its title ("💼 Work").
        let item = menuItems.matching(NSPredicate(format: "title CONTAINS %@ OR label CONTAINS %@", name, name)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "No tag “\(name)” in the Tag menu", file: file, line: line)
        item.click()
        #else
        if !element(AX.Search.offers).exists {
            waitFor(AX.Tabs.search, timeout: 20, file: file, line: line).press()
        }
        let pill = descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND (label CONTAINS %@ OR value CONTAINS %@)", "search.tag.", name, name))
            .firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "No tag pill “\(name)”", file: file, line: line)
        pill.press()
        #endif
    }

    /// Opens the tag picker for a timeline row: the row's trailing swipe "Tags" on the iPhone
    /// (`home.row.<i>.swipe.tags`); on the Mac, selects the row and presses ⌘T (File → Tags…). Waits for `tags.sheet`.
    @MainActor func openTagPicker(fromCard i: Int, file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        openCard(i, file: file, line: line)
        typeKey("t", modifierFlags: .command)
        #else
        waitFor(AX.Home.row(i), file: file, line: line).swipeLeft()
        waitFor(AX.Home.rowSwipeTags(i), file: file, line: line).press()
        #endif
        waitFor(AX.Tags.sheet, file: file, line: line)
    }
}

/// Predicate waits on element properties (polled by XCTest; no sleeping).
extension XCUIApplication {
    /// A person's page (glass build of 2026-12-19, `iphone-glass.md` "A person"): opens "Advanced: how Transcribe
    /// knows this voice" (`person.advanced`, value collapsed | expanded), which holds Auto-label, the samples and their
    /// groups, Add a sample, Merge and Forget, and is closed unless the voice needs a new sample. The page's other
    /// parts (the tiles, Recent recordings, Said recently, the contact card, sharing) are above it.
    /// The iPhone's Name sheet (glass build of 2026-12-19, `naming-coach.md`): opens "More options"
    /// (`nameSpeaker.moreOptions`, value Open | Closed), which holds Saved people, From Contacts…, the scope control,
    /// Remember this voice and Discard Voice. It starts closed for a plain unnamed voice (open for a suggestion being
    /// asked about, "Who said this?" and a voice heard on both streams). Does nothing where there is no such control:
    /// the Mac's sheet shows everything.
    @MainActor func openNameSheetMoreOptions(file: StaticString = #filePath, line: UInt = #line) {
        let more = element(AX.NameSpeaker.moreOptions)
        guard more.waitForExistence(timeout: 5) else { return }
        if (more.value as? String) != "Open" {
            scrollTo(AX.NameSpeaker.moreOptions, file: file, line: line).press()
            Wait.value(element(AX.NameSpeaker.moreOptions), equals: "Open", file: file, line: line)
        }
    }

    @MainActor func openPersonAdvanced(file: StaticString = #filePath, line: UInt = #line) {
        let advanced = scrollTo(AX.Person.advanced, file: file, line: line)
        if (advanced.value as? String) != "expanded" { advanced.press() }
        Wait.value(element(AX.Person.advanced), equals: "expanded", file: file, line: line)
    }
}

@MainActor enum Wait {
    @discardableResult
    static func until(_ element: XCUIElement, _ format: String, _ args: any CVarArg..., timeout: TimeInterval = 10,
                      _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let predicate = NSPredicate(format: format, argumentArray: args)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let ok = XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
        // Read the element again only to explain a failure: once the wait has passed, the element may already be
        // going (a withdrawal right after), and reading its label then fails the test.
        guard !ok else { return true }
        let detail = element.exists ? "label “\(element.label)”, value “\(String(describing: element.value))”" : "element missing"
        XCTFail("\(message()) — waited for \(format) \(args) on \(element.identifier); \(detail)", file: file, line: line)
        return false
    }

    // The `label` waits read the visible text: `label` on iOS, `textValue` on macOS (a Mac static text carries
    // its string in `value`; a button keeps it in `label`, which `textValue` falls back to).

    @discardableResult
    static func label(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        #if os(macOS)
        pollText(element, "contains", text, timeout: timeout, file: file, line: line, anyText: true) { $0.contains(text) }
        #else
        until(element, "exists == true AND label CONTAINS %@", text, timeout: timeout, file: file, line: line)
        #endif
    }

    @discardableResult
    static func label(_ element: XCUIElement, equals text: String, timeout: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        #if os(macOS)
        pollText(element, "==", text, timeout: timeout, file: file, line: line, anyText: true) { $0 == text }
        #else
        until(element, "exists == true AND label == %@", text, timeout: timeout, file: file, line: line)
        #endif
    }

    @discardableResult
    static func label(_ element: XCUIElement, changesFrom text: String, timeout: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        #if os(macOS)
        pollText(element, "!=", text, timeout: timeout, file: file, line: line) { $0 != text }
        #else
        until(element, "exists == true AND label != %@", text, timeout: timeout, file: file, line: line)
        #endif
    }

    #if os(macOS)
    /// `anyText`: the visible text, the spoken label or a menu button's title may hold it (a chip's or a row's value
    /// is its kind, and its words are its label; a `Menu` puts its label in `title`).
    private static func pollText(_ element: XCUIElement, _ op: String, _ expected: String, timeout: TimeInterval,
                                 file: StaticString, line: UInt, anyText: Bool = false,
                                 matches: @escaping (String) -> Bool) -> Bool {
        check(element, "text \(op) “\(expected)”", timeout: timeout, file: file, line: line) {
            matches($0.textValue) || (anyText && (matches($0.label) || matches($0.title)))
        }
    }
    #endif

    /// Polls until `condition` holds for the element (a block predicate, for properties a format string cannot
    /// compare, such as a Mac switch's numeric `value`). Fails the test on timeout.
    @discardableResult
    static func check(_ element: XCUIElement, _ description: String, timeout: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line,
                      _ condition: @escaping @MainActor (XCUIElement) -> Bool) -> Bool {
        let predicate = NSPredicate { _, _ in
            MainActor.assumeIsolated { element.exists && condition(element) }
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        let ok = XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
        let detail = element.exists ? "text “\(element.textValue)”, value “\(String(describing: element.value))”" : "element missing"
        XCTAssertTrue(ok, "Waited for \(description) on \(element.identifier); \(detail)", file: file, line: line)
        return ok
    }

    /// Waits for a switch (SwiftUI `Toggle`) to read on or off, whatever type its value has.
    @discardableResult
    static func switchState(_ element: XCUIElement, on: Bool, timeout: TimeInterval = 10,
                            file: StaticString = #filePath, line: UInt = #line) -> Bool {
        check(element, on ? "switch on" : "switch off", timeout: timeout, file: file, line: line) { $0.isOn == on }
    }

    @discardableResult
    static func value(_ element: XCUIElement, equals text: String, timeout: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        until(element, "exists == true AND value == %@", text, timeout: timeout, file: file, line: line)
    }

    /// Waits for an element's value to be one of `values` (a status that can land on either, such as "new" or
    /// "ready").
    @discardableResult
    static func value(_ element: XCUIElement, in values: [String], timeout: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        until(element, "exists == true AND value IN %@", values as NSArray, timeout: timeout, file: file, line: line)
    }

    @discardableResult
    static func enabled(_ element: XCUIElement, _ enabled: Bool, timeout: TimeInterval = 10,
                        file: StaticString = #filePath, line: UInt = #line) -> Bool {
        until(element, "exists == true AND enabled == %@", NSNumber(value: enabled), timeout: timeout, file: file, line: line)
    }
}

#if os(iOS)
extension XCUIApplication {
    /// The general pasteboard's text, read the way a person would (iPhone): pasted into `field` (on screen, empty) with
    /// its edit menu's Paste. The test runner cannot read the pasteboard itself: iOS gives a background app nothing.
    /// A one-line field turns each line break into a space, so "Liam · 0:01\nHey" reads "Liam · 0:01 Hey".
    @MainActor func pastedText(into field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> String {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "No field to paste into", file: file, line: line)
        let before = field.value as? String ?? ""
        field.press(forDuration: 1.2)
        let paste = descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Paste' AND elementType != %d", XCUIElement.ElementType.staticText.rawValue)).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "No Paste in the field's edit menu", file: file, line: line)
        paste.tap()
        Wait.check(field, "text pasted into \(field.identifier)", file: file, line: line) {
            ($0.value as? String ?? before) != before
        }
        return field.value as? String ?? ""
    }
}
#endif

/// Every flow test stops at its first failure (XCTest attaches a screenshot of that moment).
class FlowTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }
}

/// Identifiers the redesign removed from `AX` (2026-11-30, and favourites in round 2): the tests use them only to check
/// that the old nagging, folder and favourites UI never comes back.
enum RetiredAX {
    static func cardNameLink(_ i: Int) -> String { "library.card.\(i).nameLink" }
    static let recordingTitle = "recording.title"
    static let recordingDate = "recording.date"
    static let newVoicesBanner = "transcript.newVoicesBanner"
    static let recognisedBanner = "transcript.recognisedBanner"
    static func changeSpeaker(_ i: Int) -> String { "transcript.turn.\(i).changeSpeaker" }
    static let sidebarUnnamed = "mac.sidebar.unnamed"
    static let sidebarVoicesBadge = "mac.sidebar.voicesBadge"
    static let sidebarNewRecording = "mac.sidebar.newRecording"
    static let sidebarNewRecordingSource = "mac.sidebar.newRecording.source"
    // Favourites, removed in round 2 (D7).
    static let filterFavourites = "library.filter.favourites"
    static func cardFavourite(_ i: Int) -> String { "library.card.\(i).favourite" }
    static let menuFavourite = "transcript.menu.favourite"
}
