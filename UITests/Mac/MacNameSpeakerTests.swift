import XCTest

/// The name sheet on the Mac: `twoSpeakersUnnamed` (recording B′ with Speaker 1 and Speaker 2 unnamed; only Liam
/// is saved, and Speaker 1 is Liam's voice).
final class MacNameSpeakerTests: FlowTestCase {
    @MainActor private func launchUnnamed() -> XCUIApplication {
        let app = UITestApp.launch(seed: "twoSpeakersUnnamed", route: "transcript:latest")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        Wait.label(app.waitFor(AX.Transcript.turnChip(0)), equals: "Speaker 1")
        Wait.label(app.waitFor(AX.Transcript.turnChip(1)), equals: "Speaker 2")
        Wait.label(app.element(AX.Transcript.newVoicesBanner), contains: "2 new voices")
        return app
    }

    @MainActor func testNameSpeakerOneAsSavedVoice() {
        let app = launchUnnamed()
        app.element(AX.Transcript.turnChip(0)).click()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 1")

        app.waitFor(AX.NameSpeaker.savedVoice("liam")).click()
        Wait.label(app.element(AX.NameSpeaker.saveButton), contains: "Save and label")
        app.element(AX.NameSpeaker.saveButton).click()

        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.element(AX.Transcript.turnChip(0)), equals: "Liam")
        Wait.label(app.element(AX.Transcript.newVoicesBanner), contains: "1 new voice")
    }

    @MainActor func testTypeANewNameForSpeakerTwo() {
        let app = launchUnnamed()
        app.element(AX.Transcript.turnChip(1)).click()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "spoke for 0:13")

        let field = app.waitFor(AX.NameSpeaker.nameField)
        field.click()
        field.typeText("Karan")
        Wait.check(field, "the name field to read Karan") { ($0.value as? String) == "Karan" }
        Wait.label(app.element(AX.NameSpeaker.saveButton), equals: "Save and label 2 turns")
        app.element(AX.NameSpeaker.saveButton).click()

        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
        Wait.label(app.element(AX.Transcript.turnChip(3)), equals: "Karan")

        // The new voice is saved on this Mac.
        app.element(AX.Mac.sidebarVoices).click()
        app.waitFor(AX.Mac.voiceList)
        app.waitFor(AX.Voices.profile("karan"))
        app.waitFor(AX.Voices.profile("liam"))
    }

    /// "Name speakers" walks the unnamed speakers. After a Save the Mac swaps the sheet's content in place, and the
    /// sheet used to keep the first speaker's state: it still showed Speaker 1, and Save failed with "Couldn't save".
    @MainActor func testNameSpeakersMovesOnToTheNextSpeakerAfterASave() {
        let app = launchUnnamed()
        app.waitFor(AX.Transcript.nameSpeakersButton).click()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 1")
        app.waitFor(AX.NameSpeaker.savedVoice("liam")).click()
        app.element(AX.NameSpeaker.saveButton).click()

        Wait.label(app.element(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        let field = app.waitFor(AX.NameSpeaker.nameField)
        field.click()
        field.typeText("Karan")
        Wait.label(app.element(AX.NameSpeaker.saveButton), equals: "Save and label 2 turns")
        app.element(AX.NameSpeaker.saveButton).click()

        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.element(AX.Transcript.turnChip(0)), equals: "Liam")
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
    }

    /// "Not now" used to sit 14 pt past the sheet's bottom edge on the Mac, cut off: a padding meant for the iPhone's
    /// home-indicator inset.
    @MainActor func testNotNowSitsInsideTheSheet() {
        let app = launchUnnamed()
        app.element(AX.Transcript.turnChip(1)).click()
        app.waitFor(AX.NameSpeaker.sheet)
        let notNow = app.waitFor(AX.NameSpeaker.notNowButton)
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "the name sheet should be a sheet window")
        XCTAssertLessThanOrEqual(notNow.frame.maxY, sheet.frame.maxY,
                                 "Not now ends at \(notNow.frame.maxY), past the sheet's bottom edge at \(sheet.frame.maxY)")
    }
}
