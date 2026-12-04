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
        return label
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

    /// Opens a Library card by its title area (the centre can land on a speaker chip or the name link).
    @MainActor func openCard(_ i: Int, file: StaticString = #filePath, line: UInt = #line) {
        let card = waitFor(AX.Library.card(i), file: file, line: line)
        #if os(macOS)
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.15)).click()
        #else
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.15)).tap()
        #endif
    }

    /// iPhone: taps the navigation bar's back button. Mac: pops the detail column with ⌘[ when it has pushed a
    /// screen, otherwise clicks the sidebar item that is selected now (back to its list).
    @MainActor func goBack() {
        #if os(macOS)
        let selected = outlines.firstMatch.descendants(matching: .any)
            .matching(NSPredicate(format: "isSelected == true")).firstMatch
        if selected.exists {
            selected.click()
        } else {
            typeKey("[", modifierFlags: .command)
        }
        #else
        navigationBars.buttons.element(boundBy: 0).press()
        #endif
    }

    // MARK: Redesign helpers (F0). Some drive UI that later packages build; they compile now and work once it exists.

    /// Opens Settings: the Library's gear on the iPhone, ⌘, on the Mac. Waits for `settings.screen`.
    @MainActor func openSettings(file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        typeKey(",", modifierFlags: .command)
        #else
        waitFor(AX.Library.settingsButton, timeout: 20, file: file, line: line).press()
        #endif
        waitFor(AX.Settings.screen, file: file, line: line)
    }

    /// Opens a Settings page by its `SettingsPage` raw value ("icloud", "alwaysOn", "troubleshooting"). iPhone: from
    /// its row on the Settings root (opening Settings first when the row is not on screen). Mac: the tab that holds
    /// it, as the launch routes map it (iCloud → iCloud, Always-on → Recording, Troubleshooting → About).
    @MainActor func openSettingsPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        let tabs = ["icloud": "icloud", "alwaysOn": "recording", "troubleshooting": "about"]
        openSettings(tab: tabs[page] ?? page, file: file, line: line)
        #else
        let rows = ["icloud": AX.Settings.syncRow, "alwaysOn": AX.Settings.alwaysOnRow,
                    "troubleshooting": AX.Settings.troubleshootingRow]
        guard let row = rows[page] else {
            XCTFail("No Settings page “\(page)” on the iPhone", file: file, line: line)
            return
        }
        if !element(row).exists { openSettings(file: file, line: line) }
        scrollTo(row, file: file, line: line).press()
        waitFor(AX.Settings.screen, file: file, line: line)
        #endif
    }

    /// Opens Voices: the dock button on the iPhone (waits for `voices.screen`), the sidebar item on the Mac (waits
    /// for the voice list).
    @MainActor func openVoices(file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        waitFor(AX.Mac.sidebarVoices, timeout: 20, file: file, line: line).click()
        waitFor(AX.Mac.voiceList, file: file, line: line)
        #else
        waitFor(AX.Library.voicesButton, timeout: 20, file: file, line: line).press()
        waitFor(AX.Voices.screen, file: file, line: line)
        #endif
    }

    /// Expands the collapsed "Unnamed voices · N" section in Voices (it starts collapsed), so `voices.waiting.<i>`
    /// rows exist. Does nothing when it is already open.
    @MainActor func expandUnnamedVoices(file: StaticString = #filePath, line: UInt = #line) {
        let section = waitFor(AX.Voices.waitingSection, file: file, line: line)
        if element(AX.Voices.waiting(0)).exists { return }
        section.press()
        waitFor(AX.Voices.waiting(0), file: file, line: line)
    }

    /// Shows the full setup card with every `library.setup.*` id. With an empty library it is already on screen;
    /// otherwise this opens it from `library.modelsCard` (the iPhone status capsule opens the setup sheet, the Mac
    /// compact row a popover).
    @MainActor func openSetupStatus(file: StaticString = #filePath, line: UInt = #line) {
        let headline = AX.Setup.id(AX.Setup.library, .headline)
        if element(headline).exists { return }
        waitFor(AX.Library.modelsCard, timeout: 20, file: file, line: line).press()
        #if !os(macOS)
        waitFor(AX.Library.setupSheet, file: file, line: line)
        #endif
        waitFor(headline, file: file, line: line)
    }

    /// Waits until a Library row has finished processing: its status reads "new" or "ready" (spec 7.5).
    @MainActor func waitForFinished(card i: Int, timeout: TimeInterval = 45,
                                    file: StaticString = #filePath, line: UInt = #line) {
        Wait.value(element(AX.Library.cardStatus(i)), in: ["new", "ready"], timeout: timeout, file: file, line: line)
    }

    /// Opens a transcript turn's context menu (long press on the iPhone, right-click on the Mac) on the turn's text
    /// and chooses an item. `item` is the item's identifier (`AX.Transcript.TurnMenu.*`) or, when no element has
    /// that identifier, its title ("Copy turn"; macOS menus may not carry identifiers).
    @MainActor func openTurnMenu(_ i: Int, choose item: String, file: StaticString = #filePath, line: UInt = #line) {
        let text = waitFor(AX.Transcript.turnText(i), file: file, line: line)
        #if os(macOS)
        text.rightClick()
        let choice = menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@", item, item)).firstMatch
        #else
        text.press(forDuration: 1.0)
        let byID = element(item)
        let choice = byID.waitForExistence(timeout: 2) ? byID : buttons[item].firstMatch
        #endif
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "No turn menu item “\(item)”", file: file, line: line)
        choice.press()
    }

    /// Filters the Library by a tag, by its name: the chip in the chip bar on the iPhone (scrolling the bar
    /// sideways when needed), the sidebar tag on the Mac.
    @MainActor func selectTagFilter(named name: String, file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        let prefix = "mac.sidebar.tag."
        #else
        let prefix = "library.filter.tag."
        #endif
        let chip = descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND (label == %@ OR value == %@)", prefix, name, name)).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "No tag filter “\(name)”", file: file, line: line)
        #if !os(macOS)
        scrollChipBar(to: chip)
        #endif
        chip.press()
    }

    #if !os(macOS)
    /// iPhone: scrolls the Library's chip bar sideways until the chip can be tapped, towards whichever side it is
    /// on (a chip selected from elsewhere scrolls the bar, so All can end up off its leading edge). Reads frames, not
    /// `isHittable`: a chip scrolled past the leading edge has no activation point, and asking throws. The chips'
    /// visible stretch starts after the group toggle and its fade (when tags exist) and ends at the window's edge.
    @MainActor func scrollChipBar(to chip: XCUIElement) {
        let bar = element(AX.Library.filterBar)
        guard bar.exists else { return }
        let toggle = element(AX.Library.groupToggle)
        func bounds() -> (CGFloat, CGFloat) {
            let b = bar.frame
            // The toggle's frame includes its 44 pt touch area; its 8 pt fade follows the 32 pt circle.
            let left = toggle.exists ? toggle.frame.maxX + 8 : b.minX
            return (max(left, 0), min(b.maxX, windows.firstMatch.frame.maxX))
        }
        var swipes = 0
        while chip.exists && swipes < 6 {
            let (left, right) = bounds()
            let c = chip.frame
            if c.minX >= left - 0.5 && c.maxX <= right + 0.5 { return }
            // Swipe on the chips, right of the toggle.
            let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                .withOffset(CGVector(dx: (left + right) / 2 - bar.frame.minX, dy: 0))
            let distance = min(c.minX < left ? left - c.minX + 24 : c.maxX - right + 24, (right - left) * 0.8)
            let end = start.withOffset(CGVector(dx: c.minX < left ? distance : -distance, dy: 0))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            swipes += 1
        }
    }

    /// iPhone: presses a chip of the Library's chip bar by identifier (`AX.Library.filter("all")`, …), scrolling the
    /// bar to it first.
    @MainActor func pressFilterChip(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let chip = waitFor(id, file: file, line: line)
        scrollChipBar(to: chip)
        chip.press()
    }

    /// iPhone: opens the Library's title menu. The inline title "Recordings" is a button VoiceOver reads as
    /// "Recordings, Actions Menu" (no identifier reaches the tree, so it is found by its label).
    @MainActor func openLibraryTitleMenu(file: StaticString = #filePath, line: UInt = #line) {
        let bar = navigationBars["Recordings"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "No Library navigation bar", file: file, line: line)
        let title = bar.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Recordings")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The Library title is not a menu", file: file, line: line)
        title.press()
    }
    #endif

    /// Opens the tag picker for a Library row: the row's trailing swipe "Tags" on the iPhone; on the Mac, selects
    /// the row and presses ⌘T (File → Tags…). Waits for `tags.sheet`.
    @MainActor func openTagPicker(fromCard i: Int, file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        openCard(i, file: file, line: line)
        typeKey("t", modifierFlags: .command)
        #else
        waitFor(AX.Library.card(i), file: file, line: line).swipeLeft()
        waitFor(AX.Library.cardTags(i), file: file, line: line).press()
        #endif
        waitFor(AX.Tags.sheet, file: file, line: line)
    }
}

/// Predicate waits on element properties (polled by XCTest; no sleeping).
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
        pollText(element, "contains", text, timeout: timeout, file: file, line: line) { $0.contains(text) }
        #else
        until(element, "exists == true AND label CONTAINS %@", text, timeout: timeout, file: file, line: line)
        #endif
    }

    @discardableResult
    static func label(_ element: XCUIElement, equals text: String, timeout: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        #if os(macOS)
        pollText(element, "==", text, timeout: timeout, file: file, line: line) { $0 == text }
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
    private static func pollText(_ element: XCUIElement, _ op: String, _ expected: String, timeout: TimeInterval,
                                 file: StaticString, line: UInt, matches: @escaping (String) -> Bool) -> Bool {
        check(element, "text \(op) “\(expected)”", timeout: timeout, file: file, line: line) { matches($0.textValue) }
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
