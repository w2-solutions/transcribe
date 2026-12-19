import XCTest

/// The Name sheet as redesigned (board T-iPhone-Name, `people.md` "Name a speaker"), on the canvas
/// seed: today's "Physio appointment" (the newest recording) has Liam and Speaker 2 suggested as Priya; "Weekly sync"
/// (recording 2) has an unnamed Speaker 4. Discard's Undo toast needs the root's `discardUndoHost()` (lead wiring).
/// The physio (Speaker 2) speaks first, so their people chip in the transcript's header is `transcript.chip.0`.
final class NameSpeakerRedesignTests: FlowTestCase {
    @MainActor private func launch(route: String) -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", route: route, now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_TOAST_HOLD": "10"])
        app.waitFor(AX.NameSpeaker.sheet, timeout: 30)
        return app
    }

    /// The suggested voice: the header, the prefilled name, the suggestion pressed first among the saved voices, and
    /// the buttons with Discard Voice and its footnote.
    @MainActor func testASuggestedVoiceOpensPrefilledWithDiscard() {
        let app = launch(route: "name:latest:S2")
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2 · spoke for ")
        Wait.label(app.element(AX.NameSpeaker.title), equals: "Who is this?")
        app.waitFor(AX.NameSpeaker.clip(0))
        let field = app.waitFor(AX.NameSpeaker.nameField)
        Wait.check(field, "the name field to hold the suggestion") { ($0.value as? String) == "Priya" }
        let priya = app.waitFor(AX.NameSpeaker.savedVoice("priya"))
        XCTAssertTrue(priya.isSelected, "The suggestion is pressed")
        app.waitFor(AX.NameSpeaker.newPerson)
        Wait.label(app.element(AX.NameSpeaker.saveButton), contains: "Save and label ")
        Wait.label(app.waitFor(AX.NameSpeaker.discardButton), equals: "Discard Voice")
        Wait.label(app.waitFor(AX.NameSpeaker.discardNote),
                   equals: "Discard keeps \u{201C}Speaker 2\u{201D} in this transcript, learns nothing and never asks about this voice again.")
        Wait.label(app.waitFor(AX.NameSpeaker.notNowButton), equals: "Not now")
    }

    /// A plain unnamed voice starts empty, with Save disabled until a name is typed.
    @MainActor func testAnUnnamedVoiceStartsEmpty() {
        let app = launch(route: "name:2:S4")
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 4")
        let field = app.waitFor(AX.NameSpeaker.nameField)
        XCTAssertTrue((field.value as? String).map { $0.isEmpty || $0 == "Name" } ?? true, "The field starts empty")
        Wait.enabled(app.element(AX.NameSpeaker.saveButton), false)
        // A plain unnamed voice opens with More options closed (glass build of 2026-12-19): Discard Voice and its note
        // are inside.
        XCTAssertFalse(app.element(AX.NameSpeaker.discardNote).exists, "More options starts closed")
        app.openNameSheetMoreOptions()
        Wait.label(app.scrollTo(AX.NameSpeaker.discardNote), contains: "\u{201C}Speaker 4\u{201D}")
        app.scrollTo(AX.NameSpeaker.nameField, up: false)
        field.press()
        field.typeText("Dana")
        Wait.enabled(app.element(AX.NameSpeaker.saveButton), true)
    }

    /// Not now closes and changes nothing: the voice is still asked about.
    @MainActor func testNotNowChangesNothing() {
        let app = launch(route: "name:latest:S2")
        app.waitFor(AX.NameSpeaker.notNowButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.Transcript.chip(0)), equals: "Priya?, suggested")
    }

    /// Discard closes the sheet, keeps "Speaker 2" in the transcript and offers Undo; reopening the voice offers no
    /// second discard.
    @MainActor func testDiscardKeepsSpeakerNAndIsNotOfferedAgain() {
        let app = launch(route: "name:latest:S2")
        app.waitFor(AX.NameSpeaker.discardButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.discardToast), equals: "Discarded \u{201C}Speaker 2\u{201D}")
        Wait.label(app.waitFor(AX.Transcript.chip(0)), equals: "Speaker 2, discarded")

        // A discarded voice's chip has a menu (Name…, Play); Name… opens the sheet.
        app.element(AX.Transcript.chip(0)).press()
        app.waitFor(AX.Transcript.chipMenu(0, "name")).press()
        app.waitFor(AX.NameSpeaker.sheet)
        app.waitFor(AX.NameSpeaker.nameField)
        XCTAssertFalse(app.element(AX.NameSpeaker.discardButton).exists, "A discarded voice is not discarded twice")
        XCTAssertFalse(app.element(AX.NameSpeaker.discardNote).exists)
    }

    /// Undo puts the suggestion back.
    @MainActor func testUndoBringsTheSuggestionBack() {
        let app = launch(route: "name:latest:S2")
        app.waitFor(AX.NameSpeaker.discardButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        app.waitFor(AX.NameSpeaker.discardUndo).press()
        app.waitForGone(AX.NameSpeaker.discardToast)
        Wait.label(app.waitFor(AX.Transcript.chip(0)), equals: "Priya?, suggested")
    }
}
