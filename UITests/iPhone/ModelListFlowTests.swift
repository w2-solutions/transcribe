import XCTest

/// Settings → Summaries on the iPhone: the Models page and the Summary instructions page (`model-providers.md` §8;
/// written and compiled in M5, never run without Liam's OK). The fake iCloud's `modelsAcrossDevices` scenario puts
/// three other devices in the list: the list at rev 3 is qwen3:14b on the MacBook Pro, then Apple's model there, on the
/// other iPhone (Apple Intelligence off) and on the Mac (an older version, seen yesterday), and this iPhone's Apple
/// model is added at the bottom; gemma3:12b on the MacBook Pro is removed; the instructions are custom. Rows are
/// `settings.summaries.modelRow.<i>`, 0-based, top first; a row's label is its title and subtitle.
final class ModelListFlowTests: FlowTestCase {
    /// The seeded custom instructions (`Seeds.modelsCustomPrompt`).
    static let customPrompt = "Keep it short. Put the action items first, each with who will do it."
    /// `SummaryPrompts.defaultGuidance`.
    static let defaultPrompt = "Give a title of at most 6 words, an overview of two to four sentences, the main points "
        + "(at most 7, most important first), what was decided, and the action items with the person who will do each one."

    @MainActor private func launchSettings(seed: String = "library", sync: String? = "modelsAcrossDevices")
        -> XCUIApplication {
        let app = UITestApp.launch(seed: seed, route: "settings", sync: sync)
        app.waitFor(AX.Settings.screen, timeout: 20)
        return app
    }

    /// A button by its identifier, else by its title: a swipe action's and a keyboard toolbar's buttons may not carry
    /// their identifiers into the tree.
    @MainActor private func control(_ app: XCUIApplication, _ id: String, title: String,
                                    file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let byID = app.element(id)
        if byID.waitForExistence(timeout: 2) { return byID }
        let byTitle = app.buttons[title].firstMatch
        XCTAssertTrue(byTitle.waitForExistence(timeout: 5), "No button \(id) or “\(title)”", file: file, line: line)
        return byTitle
    }

    /// Opens the Models page from the root's Models row, and waits until the list can be edited (D3a: with sync on,
    /// once the account's list is known).
    @MainActor private func openModels(_ app: XCUIApplication, editable: Bool = true) {
        app.scrollTo(AX.Summaries.model).press()
        app.waitFor(AX.Summaries.modelsPage)
        if editable { Wait.enabled(app.waitFor(AX.Summaries.addModel), true, timeout: 20) }
    }

    /// The root's Models row names the first ready model anywhere; the page lists every device's rows in the list's
    /// order, with their devices and statuses, the notes (no server note on the iPhone) and Waiting.
    @MainActor func testTheModelsRowOpensTheListOfEveryDevice() {
        let app = launchSettings()
        Wait.label(app.scrollTo(AX.Summaries.model), contains: "qwen3:14b on MacBook Pro")
        openModels(app)
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "1  qwen3:14b")
        Wait.label(app.element(AX.Summaries.modelRow(0)), contains: "on MacBook Pro · Ready")
        Wait.label(app.waitFor(AX.Summaries.modelRow(1)), contains: "2  Apple's model")
        Wait.label(app.waitFor(AX.Summaries.modelRow(2)), contains: "on your other iPhone · Apple Intelligence is off")
        Wait.label(app.waitFor(AX.Summaries.modelRow(3)), contains: "on your Mac · Not open now")
        Wait.label(app.scrollTo(AX.Summaries.modelRow(4)), contains: "on this iPhone · Ready")
        app.scrollTo(AX.Summaries.removedNote)
        Wait.label(app.scrollTo(AX.Summaries.listNote), contains: "Chat uses the first one that's ready on this iPhone.")
        XCTAssertFalse(app.element(AX.Summaries.serverNote).exists, "No model servers on the iPhone")
        XCTAssertFalse(app.element(AX.Summaries.syncOffNote).exists, "Sync is on")
        Wait.value(app.scrollTo(AX.Summaries.waitMinutes), equals: "0")
    }

    /// Edit shows the reorder handles; dragging the second row above the first moves it to the top in one edit, and
    /// the root's Models row follows.
    @MainActor func testEditDragsARowToTheTop() {
        let app = launchSettings()
        openModels(app)
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "qwen3:14b")
        app.waitFor(AX.Summaries.editList).press()
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'"))
        XCTAssertTrue(handles.element(boundBy: 1).waitForExistence(timeout: 5), "Edit shows the reorder handles")
        handles.element(boundBy: 1).press(forDuration: 0.6, thenDragTo: handles.element(boundBy: 0))
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "1  Apple's model")
        Wait.label(app.element(AX.Summaries.modelRow(0)), contains: "on MacBook Pro")
        Wait.label(app.waitFor(AX.Summaries.modelRow(1)), contains: "2  qwen3:14b")
        app.waitFor(AX.Summaries.editList).press()   // Done
        app.goBack()
        Wait.label(app.scrollTo(AX.Summaries.model), contains: "Apple's model on MacBook Pro")
    }

    /// A swipe removes a row and the notes say how to bring it back; the toolbar's Add Model lists it (beside the
    /// seeded removed gemma3:12b) and brings it back at the bottom.
    @MainActor func testSwipeRemovesAndAddModelBringsItBack() {
        let app = launchSettings()
        openModels(app)
        let top = app.waitFor(AX.Summaries.modelRow(0))
        Wait.label(top, contains: "qwen3:14b")
        top.swipeLeft()
        control(app, AX.Summaries.removeSwipe(0), title: "Remove").press()
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "1  Apple's model")
        app.scrollTo(AX.Summaries.removedNote)

        app.waitFor(AX.Summaries.addModel).press()
        XCTAssertTrue(app.buttons["gemma3:12b on MacBook Pro"].firstMatch.waitForExistence(timeout: 5),
                      "The seeded removed row is offered too")
        let qwen = app.buttons["qwen3:14b on MacBook Pro"].firstMatch
        XCTAssertTrue(qwen.waitForExistence(timeout: 5), "Add Model offers the removed row")
        qwen.press()
        Wait.label(app.scrollTo(AX.Summaries.modelRow(4)), contains: "5  qwen3:14b")
    }

    /// "Wait for a model higher up": an entry over 1440 shows the amber hint once the entry ends (Done above the
    /// number pad) and is not saved; a good one is saved and the hint goes.
    @MainActor func testTheWaitHint() {
        let app = launchSettings()
        openModels(app)
        let field = app.scrollTo(AX.Summaries.waitMinutes)
        field.press()
        field.typeText(XCUIKeyboardKey.delete.rawValue + "2000")
        control(app, AX.Summaries.waitDone, title: "Done").press()
        Wait.label(app.scrollTo(AX.Summaries.waitHint), equals: "Enter a whole number of minutes, 0 to 1440.")

        field.press()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "15")
        control(app, AX.Summaries.waitDone, title: "Done").press()
        app.waitForGone(AX.Summaries.waitHint)
        Wait.value(field, equals: "15")
    }

    /// Summary instructions: the root's row reads Custom; its page starts with the custom text and Save disabled;
    /// Reset to default fills in the default, Save stores it and goes back, and the row reads Default.
    @MainActor func testInstructionsResetAndSave() {
        let app = launchSettings()
        Wait.label(app.scrollTo(AX.Summaries.instructionsRow), contains: "Custom")
        app.element(AX.Summaries.instructionsRow).press()
        app.waitFor(AX.Summaries.instructionsPage)
        let editor = app.waitFor(AX.Summaries.instructionsEditor)
        Wait.value(editor, equals: Self.customPrompt)
        let save = app.waitFor(AX.Summaries.instructionsSave)
        Wait.enabled(save, false)
        Wait.label(app.waitFor(AX.Summaries.instructionsCount), contains: "of 1,000")

        app.waitFor(AX.Summaries.instructionsReset).press()
        Wait.value(editor, equals: Self.defaultPrompt)
        Wait.enabled(save, true)
        save.press()
        app.waitForGone(AX.Summaries.instructionsPage)
        Wait.label(app.scrollTo(AX.Summaries.instructionsRow), contains: "Default")
    }

    /// With sync off the page lists only this iPhone's rows, says why, and keeps the other devices' rows stored
    /// (`modelsSyncOff`: they are in this iPhone's store, not shown).
    @MainActor func testSyncOffListsOnlyThisIPhone() {
        let app = launchSettings(seed: "modelsSyncOff", sync: nil)
        Wait.label(app.scrollTo(AX.Summaries.model), contains: "Apple's model on this iPhone")
        openModels(app)
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "on this iPhone")
        XCTAssertFalse(app.element(AX.Summaries.modelRow(1)).exists, "Only this iPhone's row")
        Wait.label(app.scrollTo(AX.Summaries.syncOffNote),
                   contains: "Sync with iCloud is off, so only this iPhone's models are listed.")
    }
}
