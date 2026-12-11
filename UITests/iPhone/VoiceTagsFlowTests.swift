import XCTest

/// Tags on saved voices (V11, `voice-tags.md`) with the `voiceTags` seed: Karan carries Work and Ideas, Tom Work and
/// Personal, Liam none; C's Speaker 2 is unnamed. The chip row lists the tags a saved voice carries (Ideas, Personal,
/// Work), filters by one, and its toggle groups the saved voices by tag; a voice's profile adds and removes its tags
/// with the tag picker. Each test keeps screenshots of what it checked.
final class VoiceTagsFlowTests: FlowTestCase {
    @MainActor private func launchVoices() -> XCUIApplication {
        let app = UITestApp.launch(seed: "voiceTags", route: "voices")
        app.waitFor(AX.Voices.screen, timeout: 20)
        return app
    }

    /// The chips of the Voices list, left to right.
    @MainActor private func chipNames(_ app: XCUIApplication) -> [String] {
        var names: [String] = []
        var i = 0
        while app.element(AX.Voices.tagFilter(i)).exists {
            names.append(app.element(AX.Voices.tagFilter(i)).label)
            i += 1
        }
        return names
    }

    /// The tag chips on the open voice profile, as their VoiceOver labels ("Tag, Work").
    @MainActor private func profileTags(_ app: XCUIApplication) -> [String] {
        var labels: [String] = []
        var j = 0
        while app.element(AX.VoiceDetail.tag(j)).exists {
            labels.append(app.element(AX.VoiceDetail.tag(j)).label)
            j += 1
        }
        return labels
    }

    /// A row of the open tag picker by its tag's name.
    @MainActor private func option(_ app: XCUIApplication, _ name: String,
                                   file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label == %@", "tags.option.", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No tag “\(name)” in the picker", file: file, line: line)
        return row
    }

    @MainActor private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A chip shows only the saved voices carrying its tag, and hides the unnamed voices (they carry none); All brings
    /// everything back.
    @MainActor func testAChipFiltersTheSavedVoices() {
        let app = launchVoices()
        app.waitFor(AX.Voices.filterBar)
        XCTAssertEqual(chipNames(app), ["Ideas", "Personal", "Work"], "Only tags a saved voice carries, by title")
        app.waitFor(AX.Voices.profile("liam"))
        app.waitFor(AX.Voices.waitingSection)
        keep("voices-chips")

        app.pressFilterChip(AX.Voices.tagFilter(2))
        Wait.until(app.element(AX.Voices.tagFilter(2)), "isSelected == true", timeout: 5, "The Work chip is selected")
        app.waitForGone(AX.Voices.profile("liam"))
        app.waitFor(AX.Voices.profile("karan"))
        app.waitFor(AX.Voices.profile("tom"))
        XCTAssertFalse(app.element(AX.Voices.waitingSection).exists, "No unnamed voices under a tag")
        Wait.enabled(app.element(AX.Voices.groupToggle), false)
        keep("voices-filtered-work")

        // Tapping the selected chip goes back to All.
        app.pressFilterChip(AX.Voices.tagFilter(2))
        app.waitFor(AX.Voices.profile("liam"))
        Wait.until(app.element(AX.Voices.filterAll), "isSelected == true", timeout: 5, "All is selected again")
        app.waitFor(AX.Voices.waitingSection)
    }

    /// Grouped by tag: a section per tag a saved voice carries, by title, then "No tag"; Karan and Tom each show under
    /// two tags. A section collapses on its own.
    @MainActor func testGroupToggleShowsSectionsAndTheyCollapse() {
        let app = launchVoices()
        let toggle = app.waitFor(AX.Voices.groupToggle)
        XCTAssertFalse(toggle.isSelected, "Grouping starts off")
        toggle.press()
        Wait.until(toggle, "isSelected == true", timeout: 5, "The group toggle reads on")
        Wait.label(app.waitFor(AX.Voices.section(0)), equals: "Ideas, 1 voice")
        Wait.label(app.waitFor(AX.Voices.section(1)), equals: "Personal, 1 voice")
        Wait.label(app.waitFor(AX.Voices.section(2)), equals: "Work, 2 voices")
        Wait.label(app.waitFor(AX.Voices.section(3)), equals: "No tag, 1 voice")
        XCTAssertFalse(app.element(AX.Voices.section(4)).exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: AX.Voices.profile("karan")).count, 2,
                       "Karan shows under Ideas and under Work")
        keep("voices-grouped")

        let ideas = app.element(AX.Voices.section(0))
        Wait.value(ideas, equals: "Expanded")
        ideas.press()
        Wait.value(ideas, equals: "Collapsed")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: AX.Voices.profile("karan")).count, 1,
                       "Collapsed Ideas hides its Karan row; Work still shows him")
        ideas.press()
        Wait.value(ideas, equals: "Expanded")

        toggle.press()
        app.waitForGone(AX.Voices.section(0))
    }

    /// The profile shows the voice's tags; "Add tag" opens the picker in voice mode (counts are of voices), a pick
    /// applies at once, a new name creates and applies, and the chip's Remove tag takes one off. A chip shows the Voices
    /// list filtered by its tag.
    @MainActor func testTheProfileAddsAndRemovesTagsWithThePicker() {
        let app = UITestApp.launch(seed: "voiceTags", route: "voice:Karan")
        app.waitFor(AX.VoiceDetail.screen, timeout: 20)
        XCTAssertEqual(profileTags(app), ["Tag, Ideas", "Tag, Work"])
        keep("voice-profile-tags")

        app.waitFor(AX.VoiceDetail.addTag).press()
        app.waitFor(AX.Tags.sheet)
        XCTAssertTrue(app.navigationBars["Tags"].waitForExistence(timeout: 5), "The picker applies, not manages")
        Wait.value(option(app, "Work"), equals: "2 voices")
        Wait.value(option(app, "Personal"), equals: "1 voice")
        Wait.until(option(app, "Work"), "isSelected == true", timeout: 5, "Work is on Karan")
        keep("voice-tag-picker")
        option(app, "Personal").press()
        Wait.until(option(app, "Personal"), "isSelected == true", timeout: 5, "Personal is applied")
        Wait.value(option(app, "Personal"), equals: "2 voices")

        let field = app.waitFor(AX.Tags.field)
        field.press()
        field.typeText("Clients")
        app.waitFor(AX.Tags.create).press()
        Wait.until(option(app, "Clients"), "isSelected == true", timeout: 5, "A tag made here goes on the voice")
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)
        Wait.check(app.element(AX.VoiceDetail.tag(3)), "Karan shows four tags") { _ in
            self.profileTags(app) == ["Tag, Clients", "Tag, Ideas", "Tag, Personal", "Tag, Work"]
        }

        // Remove tag from the chip's actions (the VoiceOver action the context menu mirrors).
        let ideas = app.element(AX.VoiceDetail.tag(1))
        ideas.press(forDuration: 1)
        let remove = app.buttons["Remove tag"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "The chip's menu offers Remove tag")
        remove.press()
        Wait.check(app.element(AX.VoiceDetail.tag(2)), "Ideas came off") { _ in
            self.profileTags(app) == ["Tag, Clients", "Tag, Personal", "Tag, Work"]
        }

        // A chip shows the Voices list filtered by its tag.
        app.element(AX.VoiceDetail.tag(0)).press()
        app.waitFor(AX.Voices.screen)
        Wait.check(app.element(AX.Voices.filterBar), "Clients is selected") { _ in
            self.chipNames(app).contains("Clients")
        }
        let clients = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label == %@", "voices.filter.tag.", "Clients")).firstMatch
        Wait.until(clients, "isSelected == true", timeout: 5, "The Clients chip is selected")
        app.waitFor(AX.Voices.profile("karan"))
        app.waitForGone(AX.Voices.profile("tom"))
    }
}
