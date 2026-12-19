import XCTest

/// Voice sample groups (§7) on Tom's page (the redesign's person page, `people.md`) with the `voiceGroups` seed,
/// channel `iphone`. Tom's ten samples by `sortedSamples` index: Close {0, 1, 5} (labelled, plays sample 0), Group 2
/// {2, 3, 4}, Group 3 {6, 7} on this iPhone, and {8, 9} on an iPad (its only group, unlabelled, so its header is named
/// by the place, "On your iPad · 2", with no label control). Sample 3's recording is gone, sample 4 has no clip, and the
/// iPad samples' audio stayed on the iPad. On the iPhone only the first header starts expanded; a header's label is its
/// title, then its subtitle ("Close · 3, On this iPhone · from “Kitchen chat”").
final class VoiceGroupsFlowTests: FlowTestCase {
    private let channel = "iphone"

    @MainActor private func launchTom() -> XCUIApplication {
        let app = UITestApp.launch(seed: "voiceGroups", route: "voice:Tom", channel: channel)
        app.waitFor(AX.Person.screen, timeout: 20)
        Wait.label(app.waitFor(AX.Person.name), equals: "Tom")
        // The samples, groups, Auto-label, Add a sample, Merge and Forget are inside Advanced (glass build of 2026-12-19).
        app.openPersonAdvanced()
        return app
    }

    /// Waits for header `i` to be titled `title` (its label is the title, or the title then ", " and the subtitle).
    @MainActor private func expectGroup(_ app: XCUIApplication, _ i: Int, titled title: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        Wait.until(app.waitFor(AX.Person.group(i), file: file, line: line), "label == %@ OR label BEGINSWITH %@",
                   title, title + ", ", file: file, line: line)
    }

    /// The alert's buttons: iOS 27 exposes each one twice under its identifier (the button and its label), so the
    /// button itself is queried by type.
    @MainActor private func alertButton(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let button = app.buttons.matching(identifier: id).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "No alert button \(id)")
        return button
    }

    /// The alert's label field: by its identifier, or the alert's only text field (iOS 27 does not carry the
    /// identifier of a SwiftUI alert's text field into the tree).
    @MainActor private func alertField(_ app: XCUIApplication) -> XCUIElement {
        let byID = app.element(AX.VoiceDetail.GroupLabel.field)
        if byID.waitForExistence(timeout: 2) { return byID }
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No label field in the alert")
        return field
    }

    @MainActor func testGroupsAndSavedLabelShow() {
        let app = launchTom()
        // Where each group was heard is in its subtitle (the old per-channel header "On this iPhone · 8" is gone).
        Wait.label(app.waitFor(AX.Person.group(0)), equals: "Close · 3, On this iPhone · from \u{201C}Kitchen chat\u{201D}")
        for i in 1...2 { Wait.label(app.waitFor(AX.Person.group(i)), contains: ", On this iPhone") }
        expectGroup(app, 1, titled: "Group 2 · 3")
        expectGroup(app, 2, titled: "Group 3 · 2")
        Wait.label(app.waitFor(AX.Person.groupEdit(0)), equals: "Edit label Close")
        Wait.label(app.waitFor(AX.Person.groupEdit(1)), equals: "Label Group 2")

        // The iPad's only group is unlabelled: named by the place, with no label control.
        expectGroup(app, 3, titled: "On your iPad · 2")
        XCTAssertFalse(app.element(AX.Person.groupEdit(3)).exists, "A channel's sole unlabelled group has no label control")
        XCTAssertFalse(app.element(AX.Person.group(4)).exists, "Every sample is grouped: no Not grouped header")
        app.portBExpandAllSampleGroups()
        app.scrollTo(AX.Person.sample(9))
        app.assertCount(10, of: AX.Person.sample)
    }

    @MainActor func testLabelAGroup() {
        let app = launchTom()
        app.scrollTo(AX.Person.groupEdit(1)).press()
        let field = alertField(app)
        XCTAssertFalse(app.buttons.matching(identifier: AX.VoiceDetail.GroupLabel.remove).firstMatch.exists,
                       "Remove Label is only offered for a labelled group")
        field.press()
        field.typeText("Far")
        Wait.until(field, "value == %@", "Far", timeout: 5, "The label field should read Far")
        alertButton(app, AX.VoiceDetail.GroupLabel.save).press()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "The alert closes")

        expectGroup(app, 1, titled: "Far · 3")
        Wait.label(app.element(AX.Person.groupEdit(1)), equals: "Edit label Far")
        expectGroup(app, 0, titled: "Close · 3")
        expectGroup(app, 2, titled: "Group 3 · 2")

        // The label is saved in the library: leaving Tom's page and opening it again still shows it. (A UI-test
        // launch has an in-memory library, so a relaunch cannot check this; the store tests cover the save.)
        app.goBack()
        app.portBOpenPerson("Tom")
        Wait.label(app.waitFor(AX.Person.name), equals: "Tom")
        app.openPersonAdvanced()
        expectGroup(app, 1, titled: "Far · 3")
        expectGroup(app, 0, titled: "Close · 3")
    }

    @MainActor func testRemoveLabel() {
        let app = launchTom()
        app.scrollTo(AX.Person.groupEdit(0)).press()
        let field = alertField(app)
        Wait.until(field, "value == %@", "Close", timeout: 5, "The field is prefilled with the current label")
        alertButton(app, AX.VoiceDetail.GroupLabel.remove).press()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "The alert closes")

        expectGroup(app, 0, titled: "Group 1 · 3")
        Wait.label(app.element(AX.Person.groupEdit(0)), equals: "Label Group 1")
        expectGroup(app, 1, titled: "Group 2 · 3")
    }

    @MainActor func testPlayGroup() {
        let app = launchTom()
        let play = app.scrollTo(AX.Person.groupPlay(0))
        Wait.label(play, equals: "Play Close")
        play.press()
        Wait.label(play, contains: "Pause", timeout: 3)
        // The group plays its first representative, sample 0 (4.45 s from “Kitchen chat”), shown under the first
        // header, which starts expanded.
        Wait.label(app.element(AX.Person.sample(0)), contains: "Pause sample")
        play.press()
        Wait.label(play, equals: "Play Close")
    }

    @MainActor func testHonestStates() {
        let app = launchTom()
        app.portBExpandAllSampleGroups()
        Wait.label(app.waitFor(AX.Person.sample(0)), contains: "Play sample: ")
        Wait.label(app.scrollTo(AX.Person.sample(3)), contains: "Recording deleted")
        Wait.label(app.scrollTo(AX.Person.sample(4)), contains: "No clip saved")
        Wait.label(app.scrollTo(AX.Person.sample(8)), contains: "Audio is on your iPad")
        Wait.label(app.scrollTo(AX.Person.sample(9)), contains: "Audio is on your iPad")
        // A playable sample never reads as unavailable.
        let first = app.element(AX.Person.sample(0)).label
        for caption in ["Recording deleted", "No clip saved", "Audio is on"] {
            XCTAssertFalse(first.contains(caption), "Sample 0 can play: \(first)")
        }
    }
}
