import XCTest

/// Karan's page (the redesign's person page, `people.md`; it replaces the voice profile) with the `library` seed
/// (2 samples, recordings A and B). The route `voice:Karan` pushes his page over home.
final class VoiceDetailFlowTests: FlowTestCase {
    @MainActor private func launchKaran() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", route: "voice:Karan")
        app.waitFor(AX.Person.screen, timeout: 20)
        Wait.label(app.waitFor(AX.Person.name), equals: "Karan")
        return app
    }

    @MainActor func testSamplesAppearancesAndAutoLabelToggle() {
        let app = launchKaran()
        app.portBExpandAllSampleGroups()
        app.assertCount(2, of: AX.Person.sample)
        app.scrollTo(AX.Person.appearsIn(1))
        XCTAssertTrue(app.element(AX.Person.appearsIn(0)).exists)

        let toggle = app.scrollTo(AX.Person.autoLabel)
        XCTAssertTrue(toggle.isOn, "Auto-label starts on")
        toggle.flipSwitch()
        Wait.until(toggle.toggleControl, "value == %@", "0", timeout: 5, "Auto-label should switch off")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        Wait.label(app.element(AX.Person.status), contains: "Auto-label off")
    }

    /// How each sample was learned. The caption has no identifier of its own yet (`PortBProposedAX.sampleOrigin`): the
    /// quote and the caption are one element, so its label ends with the caption.
    @MainActor func testSampleOriginsShown() {
        let app = launchKaran()
        app.portBExpandAllSampleGroups()
        Wait.until(app.waitFor(PortBProposedAX.sampleOrigin(0)), "label ENDSWITH %@", ", Named by you")
        // The 4.6 s seed sample from recording A.
        Wait.until(app.waitFor(PortBProposedAX.sampleOrigin(1)), "label ENDSWITH %@", ", Named by you · short sample")
    }

    @MainActor func testRemoveSample() {
        let app = launchKaran()
        app.portBExpandAllSampleGroups()
        app.assertCount(2, of: AX.Person.sample)
        app.scrollTo(AX.Person.sampleOptions(1)).press()
        let byID = app.element(AX.Person.sampleRemove(1))
        if byID.waitForExistence(timeout: 3) {
            byID.press()
        } else {
            // The menu item's identifier is not always exposed.
            let byLabel = app.buttons["Remove Sample"].firstMatch
            XCTAssertTrue(byLabel.waitForExistence(timeout: 5), "The sample's menu offers Remove Sample")
            byLabel.press()
        }
        app.waitFor(AX.Person.removeSampleConfirm).press()
        // The toast first: it hides after 2 s, which the row-count waits can outlast.
        Wait.label(app.waitFor(AX.Person.toast), contains: "Sample removed")
        app.assertCount(1, of: AX.Person.sample)
    }

    @MainActor func testForgetKeepsNameInPastTranscripts() {
        let app = launchKaran()
        app.scrollTo(AX.Person.forget).press()
        app.waitFor(AX.Person.forgetConfirm).press()
        // The page closes itself, back to home.
        app.waitForGone(AX.Person.screen)
        app.portBOpenPeople()
        Wait.value(app.waitFor(AX.People.voice(0)), equals: "Liam")
        app.assertCount(1, of: AX.People.voice)

        app.portBOpenRecordings()
        app.portBOpenRow(0)
        Wait.label(app.waitFor(AX.Transcript.turnChip(1)), equals: "Karan")
    }

    @MainActor func testEditRenames() {
        let app = launchKaran()
        app.waitFor(AX.Person.edit).press()
        let field = app.waitFor(AX.Person.nameField)
        field.press()
        field.typeText(" S")
        Wait.until(field, "value == %@", "Karan S", timeout: 5, "The name field should read Karan S")
        app.element(AX.Person.edit).press()                 // Done
        app.waitForGone(AX.Person.nameField)
        Wait.label(app.element(AX.Person.name), equals: "Karan S")

        app.goBack()
        app.portBOpenPeople()
        Wait.value(app.waitFor(AX.People.voice(1)), equals: "Karan S")
    }

    // MARK: Round 2 (D4): a person's colour

    /// The swatches of the colour picker that read as selected.
    @MainActor private func selectedSwatches(_ app: XCUIApplication) -> [String] {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND isSelected == true", "speakerColour.swatch.")).allElementsBoundByIndex
            .map(\.identifier)
    }

    /// The colour disc offers 12 swatches, the app icon's six first; Karan starts on his default (Orange, slot 1) and a
    /// tap on another makes it his colour at once.
    @MainActor func testChooseAPersonsColour() {
        let app = launchKaran()
        let disc = app.waitFor(AX.Person.colour)
        Wait.value(disc, equals: "Orange")
        disc.press()
        app.waitFor(AX.Person.colourPicker)
        let names = ["Cyan", "Orange", "Purple", "Green", "Yellow", "Red", "Pink", "Indigo", "Mint", "Lime", "Brown", "Slate"]
        for (slot, name) in names.enumerated() {
            Wait.label(app.waitFor(AX.SpeakerColours.swatch(slot)), equals: name)
        }
        XCTAssertFalse(app.element(AX.SpeakerColours.swatch(12)).exists, "Twelve colours")
        Wait.check(app.element(AX.SpeakerColours.swatch(1)), "Orange is Karan's colour") { _ in
            self.selectedSwatches(app) == [AX.SpeakerColours.swatch(1)]
        }

        app.element(AX.SpeakerColours.swatch(6)).press()
        Wait.check(app.element(AX.SpeakerColours.swatch(6)), "Pink is Karan's colour now") { _ in
            self.selectedSwatches(app) == [AX.SpeakerColours.swatch(6)]
        }
        Wait.value(app.element(AX.Person.colour), equals: "Pink")

        // Kept: back home, then into Karan's page again from People.
        if app.element(AX.Person.colourPicker).exists {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
            app.waitForGone(AX.Person.colourPicker)
        }
        app.goBack()
        app.portBOpenPerson("Karan")
        Wait.value(app.waitFor(AX.Person.colour), equals: "Pink")
        app.element(AX.Person.colour).press()
        Wait.check(app.waitFor(AX.SpeakerColours.swatch(6)), "Still Pink") { _ in
            self.selectedSwatches(app) == [AX.SpeakerColours.swatch(6)]
        }
    }

    /// Lost in the redesign: the old transcript's speaker chip had Colour in its touch-and-hold menu, and the colour
    /// chosen there was the person's (Karan's profile then showed it). The new header's people chips offer Rename…,
    /// This isn't Karan, Play Karan's turns and Open Karan (`TranscriptChips.menu`), no Colour; the colour is chosen on
    /// the person's page only (`testChooseAPersonsColour`). Old steps: open B (`library` seed), touch and hold Karan's
    /// chip, Colour → Pink, then the chip opens Karan's profile and its Colour row has Pink selected.
    @MainActor func testColourFromTheTranscriptChipIsThePersonsColour() throws {
        try XCTSkipIf(true, "Lost in the redesign: the transcript's people chip has no Colour menu (TranscriptChips.menu)")
    }
}
