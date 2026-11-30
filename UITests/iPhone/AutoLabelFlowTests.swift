import XCTest

/// Saved voices are recognised, asked about, or corrected (redesign §2.3.2, §4.7, §4.8, §4.9). Recognised voices show
/// as filled chips in the speakers line, with no banner; a concrete question is one dismissible line.
final class AutoLabelFlowTests: FlowTestCase {
    /// `library` profiles + a new `knownVoices` recording (conversation A) → both speakers auto-labelled.
    @MainActor func testRecordingKnownVoicesIsRecognised() {
        let app = UITestApp.launch(seed: "library", script: "knownVoices")
        app.waitFor(AX.Library.recordButton, timeout: 20).press()
        app.waitFor(AX.Recording.screen)
        let elapsed = app.waitFor(AX.Recording.elapsed)
        Wait.label(elapsed, changesFrom: elapsed.label, timeout: 5)
        app.element(AX.Recording.stopButton).press()

        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.speakers, timeout: 15)
        Wait.label(app.waitFor(AX.Transcript.speaker(1)), equals: "Liam")
        Wait.label(app.waitFor(AX.Transcript.speaker(2)), equals: "Karan")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(0)).textValue, "Liam")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Karan")
        XCTAssertFalse(app.element(AX.Transcript.recognisedBanner).exists, "No “Recognised” banner")
        XCTAssertFalse(app.element(AX.Transcript.askBanner).exists, "Nothing to ask")
        XCTAssertFalse(app.element(AX.Transcript.nameSpeakersButton).exists)

        // A recognised (filled) chip opens the voice profile, not the naming sheet.
        app.element(AX.Transcript.speaker(2)).press()
        app.waitFor(AX.VoiceDetail.screen)
        XCTAssertFalse(app.element(AX.NameSpeaker.sheet).exists)
        Wait.label(app.waitFor(AX.VoiceDetail.name), contains: "Karan")
    }

    /// `askKaran` seed: recording D's Speaker 2 scored 0.47 against Karan → one line "Speaker 2 sounds like Karan."
    /// with Yes, No and ×. Yes labels every one of its turns.
    @MainActor func testAskRowYesLabelsKaran() {
        let app = launchAsk()
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Karan?")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Karan?")
        Wait.label(app.element(AX.Transcript.askYes), equals: "Yes, this is Karan")
        app.element(AX.Transcript.askYes).press()
        app.waitForGone(AX.Transcript.askBanner)
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Karan")
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
        Wait.label(app.element(AX.Transcript.turnChip(3)), equals: "Karan")
    }

    /// No stores that it is not Karan and opens naming; closing it leaves Speaker 2 unnamed, with no nag left behind.
    @MainActor func testAskRowNoLeavesSpeakerUnnamed() {
        let app = launchAsk()
        Wait.label(app.element(AX.Transcript.askNo), equals: "No, not Karan")
        app.element(AX.Transcript.askNo).press()
        app.waitForGone(AX.Transcript.askBanner)
        // No opens naming for that voice; Not now there leaves it unnamed.
        app.waitFor(AX.NameSpeaker.sheet, timeout: 5)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        app.waitFor(AX.NameSpeaker.notNowButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Speaker 2")
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Speaker 2")
        XCTAssertFalse(app.element(AX.Transcript.askBanner).exists, "The question is answered")
        XCTAssertFalse(app.element(AX.Transcript.newVoicesBanner).exists, "No “1 new voice” banner")
    }

    /// × (Not now) hides the line for this recording, also after leaving and coming back; the "Karan?" chip stays and
    /// still asks, in the naming sheet.
    @MainActor func testAskRowDismissHidesItForThisRecording() {
        let app = launchAsk()
        let dismiss = app.waitFor(AX.Transcript.askDismiss)
        Wait.label(dismiss, equals: "Not now")
        dismiss.press()
        app.waitForGone(AX.Transcript.askBanner)
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Karan?")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Karan?", "Dismissing answers nothing")

        app.goBack()
        app.waitFor(AX.Library.screen)
        app.openCard(0)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.speakers)
        XCTAssertFalse(app.element(AX.Transcript.askBanner).waitForExistence(timeout: 2),
                       "A dismissed question stays dismissed for this recording")

        app.element(AX.Transcript.speaker(2)).press()
        app.waitFor(AX.NameSpeaker.sheet)
        app.waitFor(AX.NameSpeaker.savedVoice("karan"))
    }

    /// Recording A, Karan's turn moved to Liam with "Just this turn", from the turn's menu (Change speaker…).
    @MainActor func testWrongSpeakerJustThisTurn() {
        let app = UITestApp.launch(seed: "library", route: "transcript:0")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        XCTAssertEqual(app.waitFor(AX.Transcript.turnChip(1)).textValue, "Karan")
        XCTAssertFalse(app.element(AX.Transcript.changeSpeaker(1)).exists, "No “Wrong speaker? Change” link")

        app.openTurnMenu(1, choose: AX.Transcript.TurnMenu.changeSpeaker(1))
        app.waitFor(AX.NameSpeaker.sheet)
        app.waitFor(AX.NameSpeaker.savedVoice("liam")).press()
        let scope = app.waitFor(AX.NameSpeaker.scopePicker)
        scope.buttons["Just this turn"].press()
        XCTAssertTrue(scope.buttons["Just this turn"].isSelected)
        app.element(AX.NameSpeaker.saveButton).press()

        app.waitForGone(AX.NameSpeaker.sheet)
        // Turns 0 to 2 are all Liam's now, so only turn 0 shows the name; the text still says who spoke.
        Wait.check(app.element(AX.Transcript.turnText(1)), "turn 1 spoken by Liam") { $0.label.hasPrefix("Liam, ") }
        XCTAssertEqual(app.element(AX.Transcript.turnChip(0)).textValue, "Liam")
        app.waitForGone(AX.Transcript.turnChip(1))
        // Karan has no turns left: the speakers line names Liam only.
        Wait.label(app.element(AX.Transcript.speaker(1)), equals: "Liam")
        let karan = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'transcript.speaker.' AND label == 'Karan'")).firstMatch
        XCTAssertTrue(karan.waitForNonExistence(timeout: 5), "Karan is still in the speakers line")
    }

    /// Recording A, the whole Speaker 2 renamed to a new person from the turn's menu.
    @MainActor func testWrongSpeakerWholeSpeakerToNewName() {
        let app = UITestApp.launch(seed: "library", route: "transcript:0")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.openTurnMenu(1, choose: AX.Transcript.TurnMenu.changeSpeaker(1))
        app.waitFor(AX.NameSpeaker.sheet)
        let field = app.waitFor(AX.NameSpeaker.nameField)
        // Correct mode starts with the current name in the field.
        if app.element(AX.NameSpeaker.clearName).waitForExistence(timeout: 2) {
            app.element(AX.NameSpeaker.clearName).press()
        }
        field.press()
        field.typeText("Priya")
        XCTAssertEqual(field.value as? String, "Priya")
        app.element(AX.NameSpeaker.saveButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Priya")
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Priya")
    }

    // MARK: Helpers

    /// Recording D with its ask line on screen.
    @MainActor private func launchAsk() -> XCUIApplication {
        let app = UITestApp.launch(seed: "askKaran", route: "transcript:latest")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        let ask = app.waitFor(AX.Transcript.askBanner)
        Wait.label(ask, contains: "Is this Karan?")
        Wait.label(app.waitFor(AX.Transcript.askDetail), contains: "Speaker 2 sounds like Karan.")
        return app
    }
}
