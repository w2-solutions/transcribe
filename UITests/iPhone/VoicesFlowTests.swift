import XCTest

/// People (the redesign's tab; it replaces Voices) with the `library` seed: Liam and Karan saved; C's Speaker 2 has no
/// name yet. Unnamed voices sit in "Unnamed voices · N" above the voices, expanded until the user collapses them
/// (`people.md`). The canvas seed's cases are in `PeopleRedesignTests`.
final class VoicesFlowTests: FlowTestCase {
    @MainActor private func launchOnPeople() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library")
        app.portBWaitForHome(timeout: 20)
        app.portBOpenPeople()
        return app
    }

    @MainActor func testSavedAndWaitingVoices() {
        let app = launchOnPeople()
        // You first, then by name.
        let liam = app.waitFor(AX.People.voice(0))
        Wait.value(liam, equals: "Liam")
        Wait.label(liam, contains: "Liam, you")
        Wait.value(app.waitFor(AX.People.voice(1)), equals: "Karan")
        XCTAssertFalse(app.element(AX.People.voice(2)).exists, "Two saved voices")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "People Transcribe can recognise"))
                        .firstMatch.exists, "No intro line above the list")

        // The unnamed voice is counted and listed (expanded until the user collapses it).
        let section = app.waitFor(AX.People.unnamed)
        Wait.label(section, equals: "Unnamed voices · 1")
        Wait.value(section, equals: "expanded")
        Wait.label(app.waitFor(AX.People.unnamedRow(0)), contains: "Speaker 2")
        XCTAssertFalse(app.element(AX.People.unnamedRow(1)).exists, "One unnamed voice")
        XCTAssertTrue(app.element(AX.People.footer).exists || app.scrollTo(AX.People.footer).exists)

        // Collapsing hides the rows; expanding shows them again.
        app.scrollTo(AX.People.unnamed, up: false).press()
        app.waitForGone(AX.People.unnamedRow(0))
        Wait.value(app.element(AX.People.unnamed), equals: "collapsed")
        app.element(AX.People.unnamed).press()
        Wait.value(app.element(AX.People.unnamed), equals: "expanded")
        app.waitFor(AX.People.unnamedRow(0))
    }

    @MainActor func testWaitingVoiceOpensNameSheet() {
        let app = launchOnPeople()
        Wait.label(app.waitFor(AX.People.unnamedRowName(0)), equals: "Name Speaker 2")
        app.element(AX.People.unnamedRowName(0)).press()
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        app.element(AX.NameSpeaker.closeButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
    }

    /// The unnamed voice's row (not its Name button) opens the recording it was heard in.
    @MainActor func testWaitingVoiceRowOpensItsTranscript() {
        let app = launchOnPeople()
        app.waitFor(AX.People.unnamedRow(0)).press()
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.chip(0))
        let chip = (0..<6).map { app.element(AX.Transcript.chip($0)) }
            .first { $0.exists && $0.label.hasPrefix("Speaker 2") }
        XCTAssertNotNil(chip, "The transcript shows Speaker 2's chip")
        XCTAssertEqual(chip?.value as? String, "unnamed", "Speaker 2 is not named")
    }

    @MainActor func testSavedVoiceOpensProfile() {
        let app = launchOnPeople()
        app.waitFor(AX.People.voice(1)).press()   // Karan
        app.waitFor(AX.Person.screen)
        Wait.label(app.waitFor(AX.Person.name), equals: "Karan")
    }

    @MainActor func testSpeakerSettingsLinkOpensSettings() {
        let app = launchOnPeople()
        app.scrollTo(AX.People.speakerSettings).press()
        app.waitFor(AX.Settings.screen)
        // The speaker settings themselves are on screen (the Recording page).
        app.waitFor(AX.Settings.identifySpeakers)
    }

    /// The tab bar opens People.
    @MainActor func testDockOpensVoices() {
        let app = UITestApp.launch(seed: "library")
        app.portBWaitForHome(timeout: 20)
        app.portBOpenPeople()
        Wait.value(app.waitFor(AX.People.voice(1)), equals: "Karan")
    }
}
