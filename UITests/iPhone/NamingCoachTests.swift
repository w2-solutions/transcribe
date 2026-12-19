import XCTest

/// The naming coach (glass build of 2026-12-19, `naming-coach.md`): the one-time "Who’s speaking?" card on a finished
/// transcript while no person is saved, and the payoff toast after a naming save. The `empty` seed with the
/// `newVoices` script (conversation B, two new voices, nobody saved) is the one fake state with no saved person and a
/// finished transcript: `twoSpeakersUnnamed` has Liam saved, so it never shows the card. Each launch has its own
/// defaults, so the card's "done" flag starts off.
final class NamingCoachTests: FlowTestCase {
    /// Records conversation B into an empty library and waits for its finished transcript.
    @MainActor private func recordTwoNewVoices() -> XCUIApplication {
        let app = UITestApp.launch(seed: "empty", script: "newVoices", extraEnvironment: ["TRANSCRIBE_TOAST_HOLD": "15"])
        app.portAStartRecording()
        Wait.label(app.element(AX.Recording.liveText), contains: "Karan", timeout: 5)
        app.element(AX.Recording.stopButton).press()
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.speakers, timeout: 15)
        return app
    }

    /// The card shows once the transcript is finished: its title, its body, one button that names the speaker who
    /// talked most, and Not now. The button opens the Name sheet; saving a name shows the payoff toast and the card
    /// is gone for good.
    @MainActor func testTheCardNamesAVoiceAndShowsThePayoff() {
        let app = recordTwoNewVoices()
        app.waitFor(AX.NamingCoach.card, timeout: 15)
        Wait.label(app.waitFor(AX.NamingCoach.title), equals: "Who’s speaking?")
        Wait.label(app.waitFor(AX.NamingCoach.body), contains: "Name a voice once.")
        let name = app.waitFor(AX.NamingCoach.nameButton)
        Wait.until(name, "label BEGINSWITH %@", "Name Speaker")
        app.waitFor(AX.NamingCoach.notNow)

        name.press()
        app.waitFor(AX.NameSpeaker.sheet)
        let field = app.waitFor(AX.NameSpeaker.nameField)
        field.press()
        field.typeText("Priya")
        app.element(AX.NameSpeaker.saveButton).press()

        // The sheet moves on to the other speaker who still needs a name; Not now leaves that one unnamed.
        let notNow = app.element(AX.NameSpeaker.notNowButton)
        if notNow.waitForExistence(timeout: 5) { notNow.press() }
        app.waitForGone(AX.NameSpeaker.sheet)

        let toast = app.waitFor(AX.NamingCoach.payoffToast, timeout: 10)
        Wait.until(toast, "value CONTAINS %@ OR label CONTAINS %@", "Priya", "Priya")
        Wait.until(toast, "value CONTAINS %@ OR label CONTAINS %@", "labelled", "labelled")
        app.waitForGone(AX.NamingCoach.card)
    }

    /// Not now ends the prompt on this device: the card goes, and it is not back when the transcript is opened again.
    @MainActor func testNotNowEndsThePrompt() {
        let app = recordTwoNewVoices()
        app.waitFor(AX.NamingCoach.card, timeout: 15)
        app.waitFor(AX.NamingCoach.notNow).press()
        app.waitForGone(AX.NamingCoach.card)
        XCTAssertFalse(app.element(AX.NamingCoach.payoffToast).exists, "Nothing was named")

        app.goBack()
        app.waitFor(AX.Home.screen)
        app.portAWaitForFinished(row: 0)
        app.portBOpenRow(0)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.speakers, timeout: 15)
        XCTAssertFalse(app.element(AX.NamingCoach.card).exists, "The prompt shows once")
    }

    /// With a saved person (Liam in `twoSpeakersUnnamed`) the card never shows, though two voices need a name.
    @MainActor func testNoCardOnceSomeoneIsSaved() {
        let app = UITestApp.launch(seed: "twoSpeakersUnnamed", route: "transcript:latest")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.speakers)
        app.portAWaitChip(1, unnamed: "Speaker 2")
        XCTAssertFalse(app.element(AX.NamingCoach.card).exists, "No prompt while a person is saved")
    }
}
