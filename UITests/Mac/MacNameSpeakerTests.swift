import XCTest

/// Naming on the Mac (redesign §2.3.2, §4.8, §4.9; the people chips of 2026-12-16, `transcript-redesign.md`
/// "Header"): a voice is named from its people chip (`transcript.chip.<i>`, in order of first speaking; an unnamed
/// voice's chip is a menu with Name…, a suggestion's a button that opens the Name sheet) or on a turn
/// (`transcript.turn.<i>.chip`); nothing asks for names ("2 new voices" is gone), and ⋯ → Name Speakers… walks every
/// unnamed one. Naming one voice walks on to the others still unnamed (the sheet's follow-ups), so a test that names
/// one says Not now to the next. A chip's label is "Liam", "Liam, recognised automatically", "Karan?, suggested" or
/// "Speaker 2, not named", its value the kind. `twoSpeakersUnnamed`: recording B′ with Speaker 1 and
/// Speaker 2 unnamed; only Liam is saved, and Speaker 1 is Liam's voice. `askKaran`: recording D (newest), whose
/// Speaker 2 sounds like Karan (0.47), asks once in a dismissible line; a wrong label is corrected from the turn's menu.
final class MacNameSpeakerTests: FlowTestCase {
    @MainActor private func launchUnnamed() -> XCUIApplication {
        let app = UITestApp.launch(seed: "twoSpeakersUnnamed", route: "transcript:latest")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        Wait.label(app.waitFor(AX.Transcript.turnChip(0)), equals: "Speaker 1")
        Wait.label(app.waitFor(AX.Transcript.turnChip(1)), equals: "Speaker 2")
        chip(app, 0, is: "Speaker 1, not named")
        chip(app, 1, is: "Speaker 2, not named")
        // Unnamed is a finished state: no banner, no question.
        XCTAssertFalse(app.element(RetiredAX.newVoicesBanner).exists, "No “2 new voices” banner")
        XCTAssertFalse(app.element(AX.Transcript.askBanner).exists)
        return app
    }

    /// Waits for people chip `i` to read `label` (its value is the kind, so `Wait.label` would read that).
    @MainActor private func chip(_ app: XCUIApplication, _ i: Int, is label: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        // A chip that is a menu carries its words in `title` on the Mac.
        Wait.until(app.waitFor(AX.Transcript.chip(i), file: file, line: line), "label == %@ OR title == %@", label, label, timeout: 10,
                   "people chip \(i)", file: file, line: line)
    }

    /// The Name sheet moved on to the next voice still unnamed: Not now closes it.
    @MainActor private func notNowToTheNext(_ app: XCUIApplication, _ next: String) {
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: next)
        app.waitFor(AX.NameSpeaker.notNowButton).click()
        app.waitForGone(AX.NameSpeaker.sheet)
    }

    /// Speaker 1 from its people chip (Name…), as the saved Liam.
    @MainActor func testNameSpeakerOneAsSavedVoice() {
        let app = launchUnnamed()
        app.chooseFromPlainMenu(AX.Transcript.chip(0), item: "Name…", id: AX.Transcript.chipMenu(0, "name"))
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 1")

        app.waitFor(AX.NameSpeaker.savedVoice("liam")).click()
        Wait.label(app.element(AX.NameSpeaker.saveButton), contains: "Save and label")
        app.element(AX.NameSpeaker.saveButton).click()

        notNowToTheNext(app, "Speaker 2")
        Wait.label(app.element(AX.Transcript.turnChip(0)), equals: "Liam")
        chip(app, 0, is: "Liam")
        // The other voice stays as it was, still without a banner ("1 new voice" is gone too).
        chip(app, 1, is: "Speaker 2, not named")
        XCTAssertFalse(app.element(RetiredAX.newVoicesBanner).exists)
    }

    /// Speaker 2 from a turn's name, typed as a new person: every one of its turns and the speakers line follow, and
    /// the voice is saved on this Mac.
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

        notNowToTheNext(app, "Speaker 1")
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
        Wait.label(app.element(AX.Transcript.turnChip(3)), equals: "Karan")
        chip(app, 1, is: "Karan")
        chip(app, 0, is: "Speaker 1, not named")

        // The new voice is saved on this Mac (People); Speaker 1 waits, quietly, under Unnamed voices.
        app.openMacPeople()
        app.peopleVoice(named: "Karan")
        app.peopleVoice(named: "Liam")
        Wait.value(app.waitFor(AX.People.unnamed), equals: "Unnamed voices · 1")
    }

    /// ⋯ → Name Speakers… walks every unnamed voice; Not Now moves on, and the last one closes the sheet.
    @MainActor func testNameSpeakersWalksEverySpeaker() {
        let app = launchUnnamed()
        app.chooseFromPlainMenu(AX.Transcript.moreButton, item: "Name Speakers…", id: AX.Transcript.nameSpeakersButton)
        app.waitFor(AX.NameSpeaker.sheet)
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 1")
        app.waitFor(AX.NameSpeaker.notNowButton).click()
        Wait.label(app.waitFor(AX.NameSpeaker.subtitle), contains: "Speaker 2")
        app.waitFor(AX.NameSpeaker.notNowButton).click()
        app.waitForGone(AX.NameSpeaker.sheet)
        chip(app, 0, is: "Speaker 1, not named")
        chip(app, 1, is: "Speaker 2, not named")
    }

    // MARK: The ask line ("Is this Karan?")

    @MainActor private func launchAsk() -> XCUIApplication {
        let app = UITestApp.launch(seed: "askKaran", route: "transcript:latest")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        let ask = app.waitFor(AX.Transcript.askBanner)
        Wait.label(ask, contains: "Is this Karan?")
        Wait.label(app.waitFor(AX.Transcript.askDetail), contains: "Karan")
        chip(app, 1, is: "Karan?, suggested")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Karan?", "A suggestion reads Karan?")
        return app
    }

    @MainActor func testAskRowYesNamesKaran() {
        let app = launchAsk()
        Wait.label(app.element(AX.Transcript.askYes), equals: "Yes, this is Karan")
        app.element(AX.Transcript.askYes).click()
        app.waitForGone(AX.Transcript.askBanner)
        chip(app, 1, is: "Karan")
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Karan")
    }

    /// No stores that it is not Karan and opens naming; closing it leaves Speaker 2 unnamed, with nothing asking.
    @MainActor func testAskRowNoLeavesSpeakerUnnamed() {
        let app = launchAsk()
        Wait.label(app.element(AX.Transcript.askNo), equals: "No, not Karan")
        app.element(AX.Transcript.askNo).click()
        app.waitForGone(AX.Transcript.askBanner)
        if app.element(AX.NameSpeaker.sheet).waitForExistence(timeout: 3) {
            app.waitFor(AX.NameSpeaker.notNowButton).click()
            app.waitForGone(AX.NameSpeaker.sheet)
        }
        chip(app, 1, is: "Speaker 2, not named")
        Wait.label(app.element(AX.Transcript.turnChip(1)), equals: "Speaker 2")
        XCTAssertFalse(app.element(AX.Transcript.askBanner).exists, "The question is answered")
        XCTAssertFalse(app.element(RetiredAX.newVoicesBanner).exists, "No “1 new voice” banner")
    }

    /// × hides the line for this recording, also after selecting another recording and coming back; the "Karan?"
    /// chip stays and still asks, in the naming sheet.
    @MainActor func testAskRowDismissHidesItForThisRecording() {
        let app = launchAsk()
        let dismiss = app.waitFor(AX.Transcript.askDismiss)
        Wait.label(dismiss, equals: "Not now")
        dismiss.click()
        app.waitForGone(AX.Transcript.askBanner)
        chip(app, 1, is: "Karan?, suggested")
        XCTAssertEqual(app.element(AX.Transcript.turnChip(1)).textValue, "Karan?", "Dismissing answers nothing")

        // Another recording (A, both voices auto-labelled), then D again (the newest, row 0).
        app.openHomeRow(1)
        chip(app, 0, is: "Liam, recognised automatically")
        app.openHomeRow(0)
        chip(app, 1, is: "Karan?, suggested")
        XCTAssertFalse(app.element(AX.Transcript.askBanner).waitForExistence(timeout: 2),
                       "A dismissed question stays dismissed for this recording")

        // A suggestion's chip is a button: it opens the Name sheet.
        app.element(AX.Transcript.chip(1)).click()
        app.waitFor(AX.NameSpeaker.sheet)
        app.waitFor(AX.NameSpeaker.savedVoice("karan"))
    }

    // MARK: Correcting a label (the turn's menu)

    /// Recording A (`library`, both voices auto-labelled): Karan's turn moved to Liam with "Just this turn", from the
    /// turn's context menu (Change Speaker…), which replaces the old "Wrong speaker? Change" link under a clicked turn.
    @MainActor func testChangeSpeakerJustThisTurnFromTheTurnMenu() {
        let app = UITestApp.launch(seed: "library", route: "transcript:0")
        app.waitFor(AX.Transcript.screen, timeout: 20)
        XCTAssertEqual(app.waitFor(AX.Transcript.turnChip(1)).textValue, "Karan")
        XCTAssertFalse(app.element(RetiredAX.changeSpeaker(1)).exists, "No “Wrong speaker? Change” link")

        // macOS menus may not carry identifiers: the Mac title.
        app.openTurnMenu(1, choose: "Change Speaker…")
        app.waitFor(AX.NameSpeaker.sheet)
        app.waitFor(AX.NameSpeaker.savedVoice("liam")).click()
        let scope = app.waitFor(AX.NameSpeaker.scopePicker)
        let justThisTurn = scope.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR title == %@", "Just this turn", "Just this turn")).firstMatch
        XCTAssertTrue(justThisTurn.waitForExistence(timeout: 5), "The scope picker offers Just this turn")
        justThisTurn.click()
        app.element(AX.NameSpeaker.saveButton).click()

        app.waitForGone(AX.NameSpeaker.sheet)
        // Turns 0 to 2 are all Liam's now, so only turn 0 shows the name; the text still says who spoke.
        Wait.check(app.element(AX.Transcript.turnText(1)), "turn 1 spoken by Liam") { $0.label.hasPrefix("Liam, ") }
        XCTAssertEqual(app.element(AX.Transcript.turnChip(0)).textValue, "Liam")
        app.waitForGone(AX.Transcript.turnChip(1))
        // Liam stays auto-labelled in A (the people chip names him; only one turn moved).
        chip(app, 0, is: "Liam, recognised automatically")
    }

    /// ⋯ → Name Speakers… walks the unnamed speakers. After a Save the Mac swaps the sheet's content in place, and the
    /// sheet used to keep the first speaker's state: it still showed Speaker 1, and Save failed with "Couldn't save".
    @MainActor func testNameSpeakersMovesOnToTheNextSpeakerAfterASave() {
        let app = launchUnnamed()
        app.chooseFromPlainMenu(AX.Transcript.moreButton, item: "Name Speakers…", id: AX.Transcript.nameSpeakersButton)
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
