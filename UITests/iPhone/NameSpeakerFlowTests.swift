import XCTest

/// Naming speakers (redesign §2.3.2, §2.7): `twoSpeakersUnnamed` (recording B′ with Speaker 1 and Speaker 2
/// unnamed; only Liam is saved). An unnamed voice is a finished state: nothing asks for a name, the speakers line and
/// ⋯ → Name speakers… offer it.
final class NameSpeakerFlowTests: FlowTestCase {
    @MainActor private func launchUnnamed() -> XCUIApplication {
        let app = UITestApp.launch(seed: "twoSpeakersUnnamed", route: "transcript:latest")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Transcript.speakers)
        app.waitFor(AX.Transcript.turnChip(1))
        return app
    }

    /// No banner, counter or link nags about the two unnamed voices, in the transcript or the Library.
    @MainActor func testUnnamedVoicesDoNotNag() {
        let app = launchUnnamed()
        Wait.label(app.element(AX.Transcript.speaker(1)), equals: "Speaker 1")
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Speaker 2")
        for id in [RetiredAX.newVoicesBanner, RetiredAX.recognisedBanner, AX.Transcript.askBanner,
                   AX.Transcript.nameSpeakersButton, RetiredAX.changeSpeaker(0), RetiredAX.changeSpeaker(1)] {
            XCTAssertFalse(app.element(id).exists, "\(id) nags about unnamed voices")
        }
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'new voice'")).count,
                       0, "Nothing counts new voices")

        app.goBack()
        app.waitFor(AX.Library.screen)
        // The row reads as finished (seen now), with no name link and no unnamed counter.
        Wait.value(app.waitFor(AX.Library.cardStatus(0)), equals: "ready")
        XCTAssertFalse(app.element(RetiredAX.cardNameLink(0)).exists, "No “Name” link on the row")
        XCTAssertFalse(app.element(AX.Library.filter("unnamed")).exists, "No Unnamed filter")
    }

    /// Tapping Speaker 2 in the speakers line names it; every one of its turns takes the name, and the voice is saved.
    @MainActor func testNameSpeakerTwoAsKaranFromTheSpeakersLine() {
        let app = launchUnnamed()
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Speaker 2")

        app.element(AX.Transcript.speaker(2)).press()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "spoke for 0:13")

        let field = app.waitFor(AX.NameSpeaker.nameField)
        field.press()
        field.typeText("Karan")
        Wait.label(app.element(AX.NameSpeaker.saveButton), equals: "Save and label 2 turns")
        XCTAssertEqual(field.value as? String, "Karan", "The name field must not autocorrect")
        app.element(AX.NameSpeaker.saveButton).press()

        // The sheet moves on to the other speaker who still needs a name; Not now leaves Speaker 1 unnamed.
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 1")
        app.waitFor(AX.NameSpeaker.notNowButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Karan")
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
        Wait.label(app.element(AX.Transcript.turnChip(3)), equals: "Karan")
        XCTAssertTrue(app.element(AX.Transcript.turnText(3)).label.hasPrefix("Karan, "))
        // Speaker 1 stays unnamed, and still nothing nags about it.
        Wait.label(app.element(AX.Transcript.speaker(1)), equals: "Speaker 1")
        XCTAssertFalse(app.element(RetiredAX.newVoicesBanner).exists)

        // The new voice is saved on this device.
        app.goBack()
        app.openVoices()
        app.waitFor(AX.Voices.profile("karan"))
        app.waitFor(AX.Voices.profile("liam"))
    }

    /// A turn's own name button names that speaker too (the header shows it where the speaker changes), then moves on
    /// to the other unnamed speaker.
    @MainActor func testNameFromATurnsName() {
        let app = launchUnnamed()
        app.element(AX.Transcript.turnChip(1)).press()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        let field = app.waitFor(AX.NameSpeaker.nameField)
        field.press()
        field.typeText("Priya")
        app.element(AX.NameSpeaker.saveButton).press()
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 1")
        app.waitFor(AX.NameSpeaker.notNowButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Priya")
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Priya")
        Wait.label(app.element(AX.Transcript.speaker(1)), equals: "Speaker 1")
    }

    /// ⋯ → Name speakers… walks every unnamed speaker; Not now on each leaves them unnamed.
    @MainActor func testNameSpeakersWalksEverySpeaker() {
        let app = launchUnnamed()
        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.nameSpeakersButton, timeout: 5).press()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 1")

        app.element(AX.NameSpeaker.notNowButton).press()
        // The follow-up sheet is for Speaker 2.
        Wait.label(app.element(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        app.element(AX.NameSpeaker.notNowButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        XCTAssertEqual(app.element(AX.Transcript.turnChip(0)).textValue, "Speaker 1")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Speaker 2")
        Wait.label(app.element(AX.Transcript.speaker(1)), equals: "Speaker 1")
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Speaker 2")
    }

    /// The walk names both speakers in turn (Speaker 1 as saved Liam, Speaker 2 as a new Karan); with nobody left to
    /// name, ⋯ no longer offers Name speakers….
    @MainActor func testNameSpeakersWalkNamesBothAndLeavesTheMenu() {
        let app = launchUnnamed()
        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.nameSpeakersButton, timeout: 5).press()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 1")
        app.waitFor(AX.NameSpeaker.savedVoice("liam")).press()
        app.element(AX.NameSpeaker.saveButton).press()

        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        let field = app.waitFor(AX.NameSpeaker.nameField)
        field.press()
        field.typeText("Karan")
        app.element(AX.NameSpeaker.saveButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)

        Wait.label(app.element(AX.Transcript.speaker(1)), equals: "Liam")
        Wait.label(app.element(AX.Transcript.speaker(2)), equals: "Karan")
        Wait.label(app.element(AX.Transcript.turnChip(0)), equals: "Liam")
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")

        app.element(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.rename, timeout: 5)
        XCTAssertFalse(app.element(AX.Transcript.nameSpeakersButton).exists, "Nobody is left to name")
    }

    /// The button bar's lower half sits over the home-indicator inset by design; "Not now" must still be on screen
    /// and tappable (on the Mac the same padding cut it off).
    @MainActor func testNotNowIsOnScreenAndTappable() {
        let app = launchUnnamed()
        app.element(AX.Transcript.turnChip(1)).press()
        app.waitFor(AX.NameSpeaker.sheet)
        let notNow = app.waitFor(AX.NameSpeaker.notNowButton)
        let window = app.windows.firstMatch
        XCTAssertLessThanOrEqual(notNow.frame.maxY, window.frame.maxY,
                                 "Not now ends at \(notNow.frame.maxY), past the screen's bottom at \(window.frame.maxY)")
        XCTAssertTrue(notNow.isHittable, "Not now should be tappable")
    }

    /// `shortKaran`: recording G's Speaker 2 spoke for 6.2 s. Too little for a new voice (10 s), enough to add to a
    /// saved one (5 s), so choosing Karan turns Remember on.
    @MainActor func testShortSpeakerToSavedVoiceKeepsRemember() {
        let app = UITestApp.launch(seed: "shortKaran", route: "name:latest:S2")
        app.waitFor(AX.NameSpeaker.sheet, timeout: 20)
        app.waitFor(AX.NameSpeaker.savedVoice("karan")).press()

        let toggle = app.waitFor(AX.NameSpeaker.rememberToggle)
        Wait.enabled(toggle, true)
        Wait.until(toggle, "value == %@", "1", timeout: 5, "Remember should be on for a saved voice")
        Wait.label(app.waitFor(AX.NameSpeaker.rememberHelp), equals: "Adds this recording to Karan's voice.")

        app.element(AX.NameSpeaker.saveButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.Transcript.turnChip(1)), equals: "Karan")
        Wait.label(app.waitFor(AX.Transcript.speaker(2)), equals: "Karan")
    }
}
