import XCTest

/// Settings → Summaries on the iPhone (the Settings tab's Summaries row, then its page; the redesign of 2026-12-16 moved
/// the Models and Summary instructions rows from the old root onto that page): the Models page and the Summary
/// instructions page (`model-providers.md` §8;
/// written and compiled in M5, never run without Liam's OK). The fake iCloud's `modelsAcrossDevices` scenario puts
/// three other devices in the list: the list at rev 3 is qwen3:14b on the MacBook Pro, then Apple's model there, on the
/// other iPhone (Apple Intelligence off) and on the Mac (an older version, seen yesterday), and this iPhone's Apple
/// model is added at the bottom; gemma3:12b on the MacBook Pro is removed; the instructions are custom. Rows are
/// `settings.summaries.modelRow.<i>`, 0-based, top first; a row's label is its title ("1. qwen3:14b") and subtitle. The
/// reorder handles show without an Edit button; each row's ⋯ menu moves and removes it.
final class ModelListFlowTests: FlowTestCase {
    /// The seeded custom instructions (`Seeds.modelsCustomPrompt`).
    static let customPrompt = "Keep it short. Put the action items first, each with who will do it."
    /// `SummaryPrompts.defaultGuidance`.
    static let defaultPrompt = "Give a title of at most 6 words, an overview of two to four sentences, the main points "
        + "grouped by topic (as many as the conversation needs, most important first; each a short headline with its "
        + "details under it), what was decided, and the action items grouped by topic in the same way, with the "
        + "person who will do each one."

    @MainActor private func launchSettings(seed: String = "library", sync: String? = "modelsAcrossDevices")
        -> XCUIApplication {
        let app = UITestApp.launch(seed: seed, sync: sync)
        app.portAWaitForHome()
        app.portAOpenSettingsPage("summaries")
        return app
    }

    /// A button by its identifier, else by its title: a menu item's and a keyboard toolbar's buttons may not carry
    /// their identifiers into the tree.
    @MainActor private func control(_ app: XCUIApplication, _ id: String, title: String,
                                    file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let byID = app.element(id)
        if byID.waitForExistence(timeout: 2) { return byID }
        let byTitle = app.buttons[title].firstMatch
        XCTAssertTrue(byTitle.waitForExistence(timeout: 5), "No button \(id) or “\(title)”", file: file, line: line)
        return byTitle
    }

    /// Opens the Models page from the Summaries page's Models row, and waits until the list can be edited (D3a: with sync on,
    /// once the account's list is known).
    @MainActor private func openModels(_ app: XCUIApplication, editable: Bool = true) {
        app.scrollTo(AX.Summaries.model).press()
        app.waitFor(AX.Summaries.modelsPage)
        if editable { Wait.enabled(app.waitFor(AX.Summaries.addModel), true, timeout: 20) }
    }

    /// The Summaries page's Models row names the first ready model anywhere; the page lists every device's rows in the list's
    /// order, with their devices and statuses and the reorder handles (no Edit needed), the notes (no server note on the
    /// iPhone) and "When a model isn't ready" (Use the next one).
    @MainActor func testTheModelsRowOpensTheListOfEveryDevice() {
        let app = launchSettings()
        Wait.label(app.scrollTo(AX.Summaries.model), contains: "qwen3:14b on MacBook Pro")
        openModels(app)
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "1. qwen3:14b")
        Wait.label(app.element(AX.Summaries.modelRow(0)), contains: "on MacBook Pro · Ready")
        Wait.label(app.waitFor(AX.Summaries.modelRow(1)), contains: "2. Apple's model")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'")).firstMatch
            .waitForExistence(timeout: 5), "The reorder handles show without Edit")
        Wait.label(app.waitFor(AX.Summaries.modelRow(2)), contains: "on your other iPhone · Apple Intelligence is off")
        Wait.label(app.waitFor(AX.Summaries.modelRow(3)), contains: "on your Mac · Not open now")
        Wait.label(app.scrollTo(AX.Summaries.modelRow(4)), contains: "on this iPhone · Ready")
        app.scrollTo(AX.Summaries.removedNote)
        Wait.label(app.scrollTo(AX.Summaries.listNote), contains: "Chat uses the first one that's ready on this iPhone.")
        Wait.label(app.element(AX.Summaries.listNote), contains: "Drag to change the order")
        XCTAssertFalse(app.element(AX.Summaries.serverNote).exists, "No model servers on the iPhone")
        XCTAssertFalse(app.element(AX.Summaries.syncOffNote).exists, "Sync is on")
        Wait.label(app.scrollTo(AX.Summaries.waitFootnote), equals: Self.waitNow)
        XCTAssertFalse(app.element(AX.Summaries.waitMinutes).exists, "No minutes field until Custom")
    }

    /// The reorder handles show as soon as the page opens; dragging the second row above the first moves it to the top
    /// in one edit, and the Summaries page's Models row follows.
    @MainActor func testDragARowToTheTop() {
        let app = launchSettings()
        openModels(app)
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "qwen3:14b")
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'"))
        XCTAssertTrue(handles.element(boundBy: 1).waitForExistence(timeout: 5), "The reorder handles show")
        handles.element(boundBy: 1).press(forDuration: 0.6, thenDragTo: handles.element(boundBy: 0))
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "1. Apple's model")
        Wait.label(app.element(AX.Summaries.modelRow(0)), contains: "on MacBook Pro")
        Wait.label(app.waitFor(AX.Summaries.modelRow(1)), contains: "2. qwen3:14b")
        app.goBack()
        Wait.label(app.scrollTo(AX.Summaries.model), contains: "Apple's model on MacBook Pro")
    }

    /// The row's ⋯ menu removes it and the notes say how to bring it back; the toolbar's Add Model lists it (beside
    /// the seeded removed gemma3:12b) and brings it back at the bottom.
    @MainActor func testTheRowMenuRemovesAndAddModelBringsItBack() {
        let app = launchSettings()
        openModels(app)
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "qwen3:14b")
        app.waitFor(AX.Summaries.modelMenu(0)).press()
        control(app, AX.Summaries.remove(0), title: "Remove from list").press()
        Wait.label(app.waitFor(AX.Summaries.modelRow(0)), contains: "1. Apple's model")
        app.scrollTo(AX.Summaries.removedNote)

        app.waitFor(AX.Summaries.addModel).press()
        XCTAssertTrue(app.buttons["gemma3:12b on MacBook Pro"].firstMatch.waitForExistence(timeout: 5),
                      "The seeded removed row is offered too")
        let qwen = app.buttons["qwen3:14b on MacBook Pro"].firstMatch
        XCTAssertTrue(qwen.waitForExistence(timeout: 5), "Add Model offers the removed row")
        qwen.press()
        Wait.label(app.scrollTo(AX.Summaries.modelRow(4)), contains: "5. qwen3:14b")
    }

    /// "If a preferred model isn't ready": a preset is saved at once and the footnote follows; Custom… shows the
    /// minutes field with the keyboard, where an entry over 1440 shows the amber hint once the entry ends (Done above
    /// the number pad) and is not saved, and a good one is; Use the next one takes the field away again.
    @MainActor func testTheWaitChoice() {
        let app = launchSettings()
        openModels(app)
        Wait.label(app.scrollTo(AX.Summaries.waitFootnote), equals: Self.waitNow)

        app.scrollTo(AX.Summaries.waitChoice).press()
        control(app, AX.Summaries.waitOption("30"), title: "Wait up to 30 minutes").press()
        Wait.label(app.scrollTo(AX.Summaries.waitFootnote), contains: "summaries wait up to 30 minutes for it")

        app.scrollTo(AX.Summaries.waitChoice).press()
        control(app, AX.Summaries.waitOption("custom"), title: "Custom…").press()
        let field = app.waitFor(AX.Summaries.waitMinutes)
        if !app.keyboards.firstMatch.waitForExistence(timeout: 3) { field.press() }
        field.typeText("2000")
        control(app, AX.Summaries.waitDone, title: "Done").press()
        Wait.label(app.scrollTo(AX.Summaries.waitHint), equals: "Enter a whole number of minutes, 1 to 1440.")
        Wait.label(app.scrollTo(AX.Summaries.waitFootnote), contains: "summaries wait up to 30 minutes for it")

        field.press()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "20")
        control(app, AX.Summaries.waitDone, title: "Done").press()
        app.waitForGone(AX.Summaries.waitHint)
        Wait.value(field, equals: "20")
        Wait.label(app.scrollTo(AX.Summaries.waitFootnote), contains: "summaries wait up to 20 minutes for it")

        app.scrollTo(AX.Summaries.waitChoice).press()
        control(app, AX.Summaries.waitOption("useNext"), title: "Use the next one").press()
        app.waitForGone(AX.Summaries.waitMinutes)
        Wait.label(app.scrollTo(AX.Summaries.waitFootnote), equals: Self.waitNow)
    }

    /// The wait's footnote while summaries don't wait.
    static let waitNow = "Summaries are made straight away by the first model in your list that's ready."

    /// Summary instructions: the Summaries page's row reads Custom; its page starts with the custom text and Save disabled;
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
