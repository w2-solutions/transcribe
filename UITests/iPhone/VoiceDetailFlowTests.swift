import XCTest

/// Screen 8: Karan's voice profile with the `library` seed (2 samples, recordings A and B).
final class VoiceDetailFlowTests: FlowTestCase {
    @MainActor private func launchKaran() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", route: "voice:Karan")
        app.waitFor(AX.VoiceDetail.screen, timeout: 20)
        Wait.label(app.waitFor(AX.VoiceDetail.name), equals: "Karan")
        return app
    }

    @MainActor func testSamplesAppearancesAndAutoLabelToggle() {
        let app = launchKaran()
        app.assertCount(2, of: AX.VoiceDetail.sample)
        app.scrollTo(AX.VoiceDetail.appearance(1))
        XCTAssertTrue(app.element(AX.VoiceDetail.appearance(0)).exists)

        let toggle = app.scrollTo(AX.VoiceDetail.autoLabelToggle)
        XCTAssertTrue(toggle.isOn, "Auto-label starts on")
        toggle.flipSwitch()
        Wait.until(toggle, "value == %@", "0", timeout: 5, "Auto-label should switch off")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        Wait.label(app.element(AX.VoiceDetail.status), contains: "Auto-label off")
    }

    @MainActor func testSampleOriginsShown() {
        let app = launchKaran()
        Wait.label(app.waitFor(AX.VoiceDetail.sampleOrigin(0)), equals: "Named by you")
        // The 4.6 s seed sample from recording A.
        Wait.label(app.waitFor(AX.VoiceDetail.sampleOrigin(1)), equals: "Named by you · short sample")
    }

    @MainActor func testRemoveSample() {
        let app = launchKaran()
        app.assertCount(2, of: AX.VoiceDetail.sample)
        app.waitFor(AX.VoiceDetail.samplePlay(1)).press(forDuration: 1.2)
        let byID = app.element(AX.VoiceDetail.sampleRemove(1))
        if byID.waitForExistence(timeout: 3) {
            byID.press()
        } else {
            // The context-menu item's identifier is not always exposed.
            let byLabel = app.buttons["Remove sample"].firstMatch
            XCTAssertTrue(byLabel.waitForExistence(timeout: 5), "The context menu offers Remove sample")
            byLabel.press()
        }
        app.waitFor(AX.VoiceDetail.removeSampleConfirm).press()
        // The toast first: it hides after 2 s, which the row-count waits can outlast.
        app.waitFor(AX.VoiceDetail.toast)
        app.assertCount(1, of: AX.VoiceDetail.sample)
    }

    @MainActor func testForgetKeepsNameInPastTranscripts() {
        let app = launchKaran()
        app.scrollTo(AX.VoiceDetail.forgetButton).press()
        app.waitFor(AX.VoiceDetail.forgetConfirm).press()
        app.waitFor(AX.Voices.screen)
        app.waitForGone(AX.Voices.profile("karan"))
        app.waitFor(AX.Voices.profile("liam"))

        app.goBack()
        app.openCard(0)
        app.waitFor(AX.Transcript.screen)
        Wait.label(app.waitFor(AX.Transcript.turnChip(1)), equals: "Karan")
    }

    @MainActor func testEditRenames() {
        let app = launchKaran()
        app.element(AX.VoiceDetail.editButton).press()
        app.waitFor(AX.VoiceDetail.Edit.sheet)
        let field = app.waitFor(AX.VoiceDetail.Edit.nameField)
        field.press()
        field.typeText(" S")
        Wait.until(field, "value == %@", "Karan S", timeout: 5, "The name field should read Karan S")
        app.element(AX.VoiceDetail.Edit.saveButton).press()
        app.waitForGone(AX.VoiceDetail.Edit.sheet)
        Wait.label(app.element(AX.VoiceDetail.name), equals: "Karan S")

        app.goBack()
        app.waitFor(AX.Voices.profile("karan-s"))
    }
    // MARK: Round 2 (D4): a person's colour

    /// The swatches of the Colour row that read as selected.
    @MainActor private func selectedSwatches(_ app: XCUIApplication) -> [String] {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND isSelected == true", "speakerColour.swatch.")).allElementsBoundByIndex
            .map(\.identifier)
    }

    /// The Colour row's line "Colour, Orange" (the row itself is a container).
    @MainActor private func colourLine(_ app: XCUIApplication, reads name: String) -> XCUIElement {
        app.element(AX.VoiceDetail.colourRow).descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label CONTAINS %@", "Colour", name)).firstMatch
    }

    /// The Colour row offers 12 swatches, the app icon's six first; Karan starts on his default (Orange, slot 1) and a
    /// tap on another makes it his colour at once.
    @MainActor func testChooseAPersonsColour() {
        let app = launchKaran()
        app.scrollTo(AX.VoiceDetail.colourRow)
        let names = ["Cyan", "Orange", "Purple", "Green", "Yellow", "Red", "Pink", "Indigo", "Mint", "Lime", "Brown", "Slate"]
        for (slot, name) in names.enumerated() {
            Wait.label(app.waitFor(AX.SpeakerColours.swatch(slot)), equals: name)
        }
        XCTAssertFalse(app.element(AX.SpeakerColours.swatch(12)).exists, "Twelve colours")
        Wait.check(app.element(AX.SpeakerColours.swatch(1)), "Orange is Karan's colour") { _ in
            self.selectedSwatches(app) == [AX.SpeakerColours.swatch(1)]
        }
        XCTAssertTrue(colourLine(app, reads: "Orange").waitForExistence(timeout: 5), "The row names the colour")

        app.element(AX.SpeakerColours.swatch(6)).press()
        Wait.check(app.element(AX.SpeakerColours.swatch(6)), "Pink is Karan's colour now") { _ in
            self.selectedSwatches(app) == [AX.SpeakerColours.swatch(6)]
        }
        XCTAssertTrue(colourLine(app, reads: "Pink").waitForExistence(timeout: 5), "The row names the new colour")

        // Kept: back to Voices and into Karan's profile again.
        app.goBack()
        app.waitFor(AX.Voices.profile("karan")).press()
        app.waitFor(AX.VoiceDetail.screen)
        app.scrollTo(AX.VoiceDetail.colourRow)
        Wait.check(app.waitFor(AX.SpeakerColours.swatch(6)), "Still Pink") { _ in
            self.selectedSwatches(app) == [AX.SpeakerColours.swatch(6)]
        }
    }

    /// A named speaker's chip in the transcript has the same choice (touch and hold → Colour), and it is the person's
    /// colour: Karan's profile shows it.
    @MainActor func testColourFromTheTranscriptChipIsThePersonsColour() {
        let app = UITestApp.launch(seed: "library")
        app.openCard(1)                                  // B: Liam and Karan, both named
        app.waitFor(AX.Transcript.screen, timeout: 20)
        let karan = app.waitFor(AX.Transcript.speaker(2))
        Wait.label(karan, equals: "Karan")
        karan.press(forDuration: 1.2)
        let colour = app.buttons["Colour"].firstMatch
        XCTAssertTrue(colour.waitForExistence(timeout: 5), "The chip's menu offers Colour")
        colour.press()
        let pink = app.buttons["Pink"].firstMatch
        XCTAssertTrue(pink.waitForExistence(timeout: 5), "The Colour menu lists the palette")
        pink.press()
        XCTAssertTrue(pink.waitForNonExistence(timeout: 5), "The menu closes")

        karan.press()                                    // a named chip opens the profile
        app.waitFor(AX.VoiceDetail.screen)
        Wait.label(app.waitFor(AX.VoiceDetail.name), equals: "Karan")
        app.scrollTo(AX.VoiceDetail.colourRow)
        Wait.check(app.waitFor(AX.SpeakerColours.swatch(6)), "Karan is Pink") { _ in
            self.selectedSwatches(app) == [AX.SpeakerColours.swatch(6)]
        }
    }
}
