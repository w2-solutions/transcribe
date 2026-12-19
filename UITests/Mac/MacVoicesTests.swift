import XCTest

/// People on the Mac (redesign of 2026-12-16, `people.md` "Mac People"; it replaced the sidebar's Voices) with the
/// `askKaran` seed (Liam and Karan saved; recording D's Speaker 2 suggested as Karan and recording C's Speaker 2
/// waiting for a name): the list (Unnamed voices, never folded on the Mac, then Voices, with no badge anywhere), a
/// person's page (`PersonView`) in the right pane, rename, merge, Add Sample and the person's colour.
final class MacVoicesTests: FlowTestCase {
    @MainActor private func launchVoices() -> XCUIApplication {
        let app = UITestApp.launch(seed: "askKaran", route: "voices")
        app.waitFor(AX.People.macScreen, timeout: 20)
        app.waitFor(AX.People.macList)
        return app
    }

    /// "Unnamed voices · 2" (D's suggested Speaker 2 reads "Karan?", then C's Speaker 2), then the saved voices with
    /// their count; nothing selected; no badge or count on the header's People (redesign §1.3: nothing nags).
    @MainActor func testListShowsSavedAndWaitingVoices() {
        let app = launchVoices()
        app.peopleVoice(named: "Liam")
        app.peopleVoice(named: "Karan")
        app.waitFor(AX.People.macDetailEmpty)
        XCTAssertTrue(app.text("2 people", in: app.waitFor(AX.People.macList)).exists, "The People heading counts them")

        // The header's People counts nothing.
        let people = app.waitFor(AX.MacHome.people)
        XCTAssertFalse(app.element(RetiredAX.sidebarVoicesBadge).exists, "No badge on People")
        XCTAssertFalse(people.label.contains("waiting"), "People counts nothing: \(people.label)")

        // The unnamed voices are listed (the Mac never folds them) and the heading says how many.
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Needs a name · 2")
        app.waitFor(AX.People.unnamedRow(1))
        XCTAssertFalse(app.element(AX.People.unnamedRow(2)).exists)
        Wait.until(app.waitFor(AX.People.unnamedRowName(0)), "label == %@", "Name Karan?", timeout: 10, "the first waiting voice")
        Wait.until(app.waitFor(AX.People.unnamedRowName(1)), "label == %@", "Name Speaker 2", timeout: 10, "the second waiting voice")

        // "Name" on a waiting voice opens the name sheet over the main window.
        app.element(AX.People.unnamedRowName(0)).click()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        app.element(AX.NameSpeaker.closeButton).click()
        app.waitForGone(AX.NameSpeaker.sheet)

        // Board P-Mac-People: the foot of the list is the home's record control and privacy footer (no voices line
        // and no "Speaker settings" link on the Mac).
        app.waitFor(AX.MacHome.recordControl)
        app.waitFor(AX.MacHome.footer)
        XCTAssertFalse(app.element(AX.People.footer).exists, "No separate voices line on the Mac")
    }

    /// The header's "Search People" (board P-Mac-People) narrows the saved voices; Esc clears it.
    @MainActor func testSearchNarrowsTheSavedVoices() {
        let app = launchVoices()
        app.peopleVoice(named: "Liam")
        let field = app.waitFor(AX.MacHome.search)
        XCTAssertEqual(field.placeholderValue, "Search People")
        field.click()
        // "lia": Liam by name. (Not "kar": the search also reads sample quotes, and Liam's first one says "Hey, Karan",
        // so Liam rightly stayed.)
        field.typeText("lia")
        app.peopleVoice(named: "Liam")
        XCTAssertFalse(app.peopleHasVoice(named: "Karan"))
        field.typeKey(.escape, modifierFlags: [])
        app.peopleVoice(named: "Liam")
        app.peopleVoice(named: "Karan")
    }

    @MainActor func testSelectingAVoiceShowsItsProfile() {
        let app = launchVoices()
        app.peopleVoice(named: "Karan").click()
        app.waitFor(AX.Person.screen)
        Wait.label(app.waitFor(AX.Person.name), equals: "Karan")
        // The samples, groups, Auto-label, Add a sample, Merge and Forget are inside Advanced (glass build of 2026-12-19).
        app.openPersonAdvanced()
        app.waitFor(AX.Person.sample(0))

        app.peopleVoice(named: "Liam").click()
        Wait.label(app.element(AX.Person.name), equals: "Liam")
    }

    /// Edit puts the name in a field in place (no sheet); Done saves it.
    @MainActor func testRename() {
        let app = launchVoices()
        app.peopleVoice(named: "Karan").click()
        Wait.label(app.waitFor(AX.Person.name), equals: "Karan")

        app.waitFor(AX.Person.edit).click()
        let field = app.waitFor(AX.Person.nameField)
        field.click()
        field.typeKey(.rightArrow, modifierFlags: .command)     // the end of the name
        field.typeText(" S")
        Wait.check(field, "the name field to read Karan S") { ($0.value as? String) == "Karan S" }
        Wait.until(app.element(AX.Person.edit), "label == %@", "Done", timeout: 10, "Edit reads Done while editing")
        app.element(AX.Person.edit).click()
        app.waitForGone(AX.Person.nameField)

        Wait.label(app.waitFor(AX.Person.name), equals: "Karan S")
        app.peopleVoice(named: "Karan S")
        XCTAssertFalse(app.peopleHasVoice(named: "Karan"), "Karan is now Karan S")
    }

    @MainActor func testMergeIntoAnotherVoice() {
        let app = launchVoices()
        app.peopleVoice(named: "Karan").click()
        app.waitFor(AX.Person.screen)
        // The samples, groups, Auto-label, Add a sample, Merge and Forget are inside Advanced (glass build of 2026-12-19).
        app.openPersonAdvanced()
        app.scrollTo(AX.Person.merge).click()

        app.waitFor(AX.VoiceDetail.Merge.sheet)
        app.waitFor(AX.VoiceDetail.Merge.target("liam")).click()
        app.button(AX.VoiceDetail.Merge.confirm, title: "Merge").click()

        // Karan is merged into Liam: one saved voice is left and the right pane is empty again.
        app.waitForGone(AX.VoiceDetail.Merge.target("liam"))
        app.waitFor(AX.People.macDetailEmpty)
        app.peopleVoice(named: "Liam")
        XCTAssertFalse(app.peopleHasVoice(named: "Karan"), "Karan was merged away")
    }

    @MainActor func testAddSampleSheet() {
        let app = launchVoices()
        app.peopleVoice(named: "Karan").click()
        app.waitFor(AX.Person.screen)
        // The samples, groups, Auto-label, Add a sample, Merge and Forget are inside Advanced (glass build of 2026-12-19).
        app.openPersonAdvanced()
        app.scrollTo(AX.Person.addSample).click()
        app.waitFor(AX.VoiceDetail.AddSample.sheet)
        app.waitFor(AX.VoiceDetail.AddSample.cancelButton).click()
        app.waitForGone(AX.VoiceDetail.AddSample.sheet)
    }

    /// Round 2 (D4): the person's colour (the disc on their page opens the picker) offers 12 swatches, the app icon's
    /// six first; Karan starts on his default (Orange) and a click makes Pink his colour, kept when his page is shown
    /// again.
    @MainActor func testChooseAPersonsColour() {
        let app = launchVoices()
        app.peopleVoice(named: "Karan").click()
        Wait.label(app.waitFor(AX.Person.name), equals: "Karan")
        let disc = app.waitFor(AX.Person.colour)
        Wait.value(disc, equals: "Orange")
        disc.click()
        app.waitFor(AX.Person.colourPicker)
        func selected() -> [String] {
            app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier BEGINSWITH %@ AND isSelected == true", "speakerColour.swatch.")).allElementsBoundByIndex
                .map(\.identifier)
        }
        let names = ["Cyan", "Orange", "Purple", "Green", "Yellow", "Red", "Pink", "Indigo", "Mint", "Lime", "Brown", "Slate"]
        for (slot, name) in names.enumerated() {
            Wait.check(app.waitFor(AX.SpeakerColours.swatch(slot)), "swatch \(slot) is \(name)") { $0.label == name }
        }
        Wait.check(app.element(AX.SpeakerColours.swatch(1)), "Orange is Karan's") { _ in selected() == [AX.SpeakerColours.swatch(1)] }
        app.element(AX.SpeakerColours.swatch(6)).click()
        Wait.check(app.element(AX.SpeakerColours.swatch(6)), "Pink is Karan's") { _ in selected() == [AX.SpeakerColours.swatch(6)] }
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.Person.colourPicker)

        app.peopleVoice(named: "Liam").click()
        Wait.label(app.element(AX.Person.name), equals: "Liam")
        app.peopleVoice(named: "Karan").click()
        Wait.label(app.element(AX.Person.name), equals: "Karan")
        Wait.value(app.waitFor(AX.Person.colour), equals: "Pink")
        app.element(AX.Person.colour).click()
        Wait.check(app.waitFor(AX.SpeakerColours.swatch(6)), "still Pink") { _ in selected() == [AX.SpeakerColours.swatch(6)] }
        app.typeKey(.escape, modifierFlags: [])
    }
}
