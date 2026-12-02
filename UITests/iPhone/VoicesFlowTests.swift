import XCTest

/// Screen 7: Voices with the `library` seed — Liam and Karan saved; C's Speaker 2 has no name yet. Unnamed voices sit
/// quietly in a collapsed "Unnamed voices · N" section at the end (redesign §2.5).
final class VoicesFlowTests: FlowTestCase {
    @MainActor func testSavedAndWaitingVoices() {
        let app = UITestApp.launch(seed: "library", route: "voices")
        app.waitFor(AX.Voices.screen, timeout: 20)
        Wait.label(app.waitFor(AX.Voices.profile("liam")), contains: "Liam, you")
        Wait.label(app.waitFor(AX.Voices.profile("karan")), contains: "Karan")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "People Transcribe can recognise"))
                        .firstMatch.exists, "No intro line above the list")

        // The unnamed voice is counted but collapsed: no row until it is opened.
        let section = app.scrollTo(AX.Voices.waitingSection)
        Wait.label(section, equals: "Unnamed voices, 1")
        Wait.value(section, equals: "Collapsed")
        XCTAssertFalse(app.element(AX.Voices.waiting(0)).exists, "Collapsed by default")

        app.expandUnnamedVoices()
        Wait.value(app.element(AX.Voices.waitingSection), equals: "Expanded")
        Wait.label(app.waitFor(AX.Voices.waiting(0)), contains: "Speaker 2")
        XCTAssertFalse(app.element(AX.Voices.waiting(1)).exists, "One unnamed voice")
        XCTAssertTrue(app.element(AX.Voices.privacyCard).exists || app.scrollTo(AX.Voices.privacyCard).exists)

        // Collapsing hides the rows again.
        app.element(AX.Voices.waitingSection).press()
        app.waitForGone(AX.Voices.waiting(0))
        Wait.value(app.element(AX.Voices.waitingSection), equals: "Collapsed")
    }

    @MainActor func testWaitingVoiceOpensNameSheet() {
        let app = UITestApp.launch(seed: "library", route: "voices")
        app.waitFor(AX.Voices.screen, timeout: 20)
        app.expandUnnamedVoices()
        Wait.label(app.waitFor(AX.Voices.waitingName(0)), equals: "Name Speaker 2")
        app.element(AX.Voices.waitingName(0)).press()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        app.element(AX.NameSpeaker.closeButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
    }

    /// The unnamed voice's row (not its Name link) opens the recording it was heard in.
    @MainActor func testWaitingVoiceRowOpensItsTranscript() {
        let app = UITestApp.launch(seed: "library", route: "voices")
        app.waitFor(AX.Voices.screen, timeout: 20)
        app.expandUnnamedVoices()
        app.element(AX.Voices.waiting(0)).press()
        app.waitFor(AX.Transcript.screen)
        Wait.label(app.waitFor(AX.Transcript.speaker(2)), equals: "Speaker 2")
    }

    @MainActor func testSavedVoiceOpensProfile() {
        let app = UITestApp.launch(seed: "library", route: "voices")
        app.waitFor(AX.Voices.profile("karan"), timeout: 20).press()
        app.waitFor(AX.VoiceDetail.screen)
        Wait.label(app.waitFor(AX.VoiceDetail.name), equals: "Karan")
    }

    @MainActor func testSpeakerSettingsLinkOpensSettings() {
        let app = UITestApp.launch(seed: "library", route: "voices")
        app.waitFor(AX.Voices.screen, timeout: 20)
        app.scrollTo(AX.Voices.speakerSettingsLink).press()
        app.waitFor(AX.Settings.screen)
        // The speaker settings themselves are on screen (the Recording section).
        app.waitFor(AX.Settings.identifySpeakers)
    }

    /// The Library's dock opens Voices.
    @MainActor func testDockOpensVoices() {
        let app = UITestApp.launch(seed: "library")
        app.openVoices()
        app.waitFor(AX.Voices.profile("karan"))
    }
}
