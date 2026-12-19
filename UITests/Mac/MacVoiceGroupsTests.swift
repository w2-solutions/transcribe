import XCTest

/// Voice sample groups (§7) on the Mac: Tom's page (`PersonView`, in the People pane since the redesign of 2026-12-16)
/// with the `voiceGroups` seed, channel `mac`. Tom's ten samples by `sortedSamples` index: Close {0, 1, 5} (labelled,
/// plays sample 0), Group 2 {2, 3, 4}, Group 3 {6, 7} on this Mac, and {8, 9} on an iPad (its only group, unlabelled).
/// Sample 3's recording is gone, sample 4 has no clip, and the iPad samples' audio stayed on the iPad.
///
/// The page has no channel headers any more: one header per sound group (`person.group.<i>`, value its title, "Close ·
/// 3"), whose second line says where it was heard ("On this Mac · from “Kitchen chat”"); a channel's only unlabelled
/// group is titled by the place ("On your iPad · 2") and has no label control. Every header's controls carry its
/// name without the count ("Edit label Close", "Play Close"; product pick of 2026-12-16).
final class MacVoiceGroupsTests: FlowTestCase {
    private let channel = "mac"

    @MainActor private func launchTom() -> XCUIApplication {
        let app = UITestApp.launch(seed: "voiceGroups", route: "voice:Tom", channel: channel)
        app.waitFor(AX.Person.screen, timeout: 20)
        Wait.label(app.waitFor(AX.Person.name), equals: "Tom")
        // The samples, groups, Auto-label, Add a sample, Merge and Forget are inside Advanced (glass build of 2026-12-19).
        app.openPersonAdvanced()
        return app
    }

    /// The header's whole text (title, then where it was heard), as its combined label.
    @MainActor private func header(_ app: XCUIApplication, _ i: Int, contains text: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        Wait.until(app.waitFor(AX.Person.group(i), file: file, line: line), "label CONTAINS %@", text, timeout: 10,
                   "group header \(i)", file: file, line: line)
    }

    @MainActor func testGroupsAndSavedLabelShow() {
        let app = launchTom()
        Wait.label(app.waitFor(AX.Person.samplesNote), contains: "Samples that sound alike are grouped")
        Wait.label(app.waitFor(AX.Person.group(0)), equals: "Close · 3")
        Wait.label(app.waitFor(AX.Person.group(1)), equals: "Group 2 · 3")
        Wait.label(app.waitFor(AX.Person.group(2)), equals: "Group 3 · 2")
        header(app, 0, contains: "On this Mac · from \u{201C}Kitchen chat\u{201D}")
        header(app, 1, contains: "On this Mac")
        header(app, 2, contains: "On this Mac")
        Wait.until(app.waitFor(AX.Person.groupEdit(0)), "label == %@", "Edit label Close", timeout: 10, "Close is labelled")
        Wait.until(app.waitFor(AX.Person.groupEdit(1)), "label == %@", "Label Group 2", timeout: 10, "Group 2 is not")

        // The iPad's only group is unlabelled: titled by the place, with no label control.
        Wait.label(app.waitFor(AX.Person.group(3)), equals: "On your iPad · 2")
        XCTAssertFalse(app.element(AX.Person.groupEdit(3)).exists, "A channel's sole unlabelled group has no label control")
        XCTAssertFalse(app.element(AX.Person.group(4)).exists, "Three groups on this Mac, one on the iPad")
        app.scrollTo(AX.Person.sample(9))
        for i in 0..<4 {
            XCTAssertFalse(app.element(AX.Person.group(i)).textValue.hasPrefix("Not grouped"), "Every sample is grouped")
        }
        app.assertCount(10, of: AX.Person.sample)
    }

    @MainActor func testLabelAGroup() {
        let app = launchTom()
        app.scrollTo(AX.Person.groupEdit(1)).click()
        let field = app.dialogTextField(AX.VoiceDetail.GroupLabel.field)
        field.click()
        field.typeText("Far")
        Wait.check(field, "the label field to read Far") { ($0.value as? String) == "Far" }
        app.button(AX.VoiceDetail.GroupLabel.save, title: "Save").click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "The alert closes")

        Wait.label(app.element(AX.Person.group(1)), equals: "Far · 3")
        Wait.until(app.element(AX.Person.groupEdit(1)), "label == %@", "Edit label Far", timeout: 10, "Far is labelled")
        Wait.label(app.element(AX.Person.group(0)), equals: "Close · 3")
        Wait.label(app.element(AX.Person.group(2)), equals: "Group 3 · 2")

        // The label is saved in the library: leaving Tom's page and opening it again still shows it. (A UI-test
        // launch has an in-memory library, so a relaunch cannot check this; the store tests cover the save.)
        app.peopleVoice(named: "Liam").click()
        Wait.label(app.element(AX.Person.name), equals: "Liam")
        app.peopleVoice(named: "Tom").click()
        Wait.label(app.waitFor(AX.Person.name), equals: "Tom")
        app.openPersonAdvanced()
        Wait.label(app.waitFor(AX.Person.group(1)), equals: "Far · 3")
        Wait.label(app.waitFor(AX.Person.group(0)), equals: "Close · 3")
    }

    @MainActor func testRemoveLabel() {
        let app = launchTom()
        app.scrollTo(AX.Person.groupEdit(0)).click()
        let field = app.dialogTextField(AX.VoiceDetail.GroupLabel.field)
        Wait.check(field, "the field to be prefilled with Close") { ($0.value as? String) == "Close" }
        app.button(AX.VoiceDetail.GroupLabel.remove, title: "Remove Label").click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "The alert closes")

        Wait.label(app.element(AX.Person.group(0)), equals: "Group 1 · 3")
        Wait.until(app.element(AX.Person.groupEdit(0)), "label == %@", "Label Group 1", timeout: 10, "Group 1 is not labelled")
        Wait.label(app.element(AX.Person.group(1)), equals: "Group 2 · 3")
    }

    @MainActor func testPlayGroup() {
        let app = launchTom()
        let play = app.scrollTo(AX.Person.groupPlay(0))
        Wait.until(play, "label == %@", "Play Close", timeout: 10, "Close's play button")
        play.click()
        Wait.until(play, "label BEGINSWITH %@", "Pause", timeout: 3, "Close plays")
        // The group plays its first representative, sample 0 (4.45 s from “Kitchen chat”).
        Wait.until(app.element(AX.Person.sample(0)), "label BEGINSWITH %@", "Pause sample", timeout: 10, "sample 0 plays")
        play.click()
        Wait.until(play, "label == %@", "Play Close", timeout: 10, "Close stops")
    }

    /// Mac audio (decision D2): Tom's call samples stay on this Mac's channel and form sound groups of their own
    /// (seed `voiceGroupsCalls`: Tom's microphone groups plus two groups heard through Mac audio, one labelled
    /// "Teams"). A group heard mostly through Mac audio says so on its second line; the others do not.
    @MainActor func testMacAudioGroupsAreMarked() {
        let app = UITestApp.launch(seed: "voiceGroupsCalls", route: "voice:Tom", channel: channel)
        app.waitFor(AX.Person.screen, timeout: 20)
        Wait.label(app.waitFor(AX.Person.name), equals: "Tom")
        // The samples, groups, Auto-label, Add a sample, Merge and Forget are inside Advanced (glass build of 2026-12-19).
        app.openPersonAdvanced()
        Wait.label(app.waitFor(AX.Person.samplesNote), contains: "Each group is recognised on its own")

        let positions = (0..<8).filter { app.element(AX.Person.group($0)).exists }
        // No channel of its own for Mac audio: every group is on this Mac, except the seed's one iPad group (T2's
        // samples stay on `ipad`, as in `voiceGroups`).
        for n in positions {
            let label = app.element(AX.Person.group(n)).label
            XCTAssertTrue(label.contains("On this Mac") || label.contains("On your iPad"),
                          "Group \(n) is on this Mac or the seed's iPad: \(label)")
        }
        XCTAssertEqual(positions.filter { app.element(AX.Person.group($0)).label.contains("On your iPad") }.count, 1,
                       "One group from the iPad")
        let marked = positions.filter { app.element(AX.Person.group($0)).label.contains("heard through Mac audio") }
        XCTAssertEqual(marked.count, 2, "Two groups heard through Mac audio")
        XCTAssertLessThan(marked.count, positions.count, "Tom's microphone groups are not marked")
        for n in marked { header(app, n, contains: "On this Mac · heard through Mac audio") }
        let teams = positions.first { app.element(AX.Person.group($0)).textValue.hasPrefix("Teams ·") }
        XCTAssertNotNil(teams, "The labelled call group shows its label")
        if let teams { XCTAssertTrue(marked.contains(teams), "The Teams group is heard through Mac audio") }
    }

    @MainActor func testHonestStates() {
        let app = launchTom()
        Wait.until(app.waitFor(AX.Person.sample(0)), "label BEGINSWITH %@", "Play sample: ", timeout: 10, "sample 0 can play")
        Wait.until(app.waitFor(AX.Person.sample(3)), "label CONTAINS %@", "Recording deleted", timeout: 10, "sample 3")
        Wait.until(app.waitFor(AX.Person.sample(4)), "label CONTAINS %@", "No clip saved", timeout: 10, "sample 4")
        Wait.until(app.scrollTo(AX.Person.sample(8)), "label CONTAINS %@", "Audio is on your iPad", timeout: 10, "sample 8")
        Wait.until(app.waitFor(AX.Person.sample(9)), "label CONTAINS %@", "Audio is on your iPad", timeout: 10, "sample 9")
        // A playable sample never reads as unavailable.
        let first = app.element(AX.Person.sample(0)).label
        for caption in ["Recording deleted", "No clip saved", "Audio is on"] {
            XCTAssertFalse(first.contains(caption), "Sample 0 can play: \(first)")
        }
    }
}
