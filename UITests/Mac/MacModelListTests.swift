import XCTest

/// Settings → Summaries on the Mac: the model list (`model-providers.md` §8; written and compiled in M5, never run
/// without Liam's OK). The fake iCloud's `modelsAcrossDevices` scenario puts three other devices in the list: the list
/// at rev 3 is qwen3:14b on the MacBook Pro, then Apple’s model there, on the iPhone and on the other Mac, and this
/// Mac's Apple model is added at the bottom; gemma3:12b on the MacBook Pro is removed; the instructions are custom.
/// The order is read from the Debug probe `settings.summaries.order` ("key on device; …", top first). Rows are
/// `settings.summaries.modelRow.<i>`, 0-based, top first: static text whose label is the title ("1. qwen3:14b") and
/// subtitle and whose value is the status, so a row's title is read from its label (`title(_:contains:)`; `Wait.label`
/// reads the value on the Mac). Dragging a row reorders the list; the menus are the keyboard route.
final class MacModelListTests: FlowTestCase {
    /// Waits for a model row's label (its title and subtitle) to contain `text`.
    @MainActor static func title(_ row: XCUIElement, contains text: String, file: StaticString = #filePath,
                                 line: UInt = #line) {
        Wait.until(row, "exists == true AND label CONTAINS %@", text, file: file, line: line)
    }

    static let qwen = "local|ollama|qwen3:14b on MacBook Pro"
    static let appleOnMacBookPro = "apple on MacBook Pro"
    /// The seeded custom instructions (`Seeds.modelsCustomPrompt`).
    static let customPrompt = "Keep it short. Put the action items first, each with who will do it."
    /// `SummaryPrompts.defaultGuidance`.
    static let defaultPrompt = "Give a title of at most 6 words, an overview of two to four sentences, the main points "
        + "grouped by topic (as many as the conversation needs, most important first; each a short headline with its "
        + "details under it), what was decided, and the action items grouped by topic in the same way, with the "
        + "person who will do each one."

    @MainActor private func launch() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", route: "settings:models", sync: "modelsAcrossDevices")
        app.waitFor(AX.Summaries.models, timeout: 20)
        // Edits wait until the account's list is known (D3a): Add Model is enabled once it is.
        Wait.enabled(app.waitFor(AX.Summaries.addModel), true, timeout: 20)
        return app
    }

    @MainActor private func order(_ app: XCUIApplication) -> XCUIElement { app.waitFor(AX.Summaries.order) }

    /// Each row's dots menu moves it: Move to Top, then Move Down puts it back; the context menu has the same items.
    @MainActor func testReorderThroughTheMenu() {
        let app = launch()
        Wait.until(order(app), "value BEGINSWITH %@", "\(Self.qwen); \(Self.appleOnMacBookPro); ")
        Self.title(app.waitFor(AX.Summaries.modelRow(0)), contains: "1. qwen3:14b")

        app.waitFor(AX.Summaries.modelMenu(1)).click()
        app.chooseMenuItem("Move to Top", id: AX.Summaries.moveTop(1))
        Wait.until(order(app), "value BEGINSWITH %@", "\(Self.appleOnMacBookPro); \(Self.qwen); ")
        Self.title(app.waitFor(AX.Summaries.modelRow(0)), contains: "1. Apple’s model")

        app.waitFor(AX.Summaries.modelMenu(0)).click()
        app.chooseMenuItem("Move Down", id: AX.Summaries.moveDown(0))
        Wait.until(order(app), "value BEGINSWITH %@", "\(Self.qwen); \(Self.appleOnMacBookPro); ")

        // The top row can't move up; the context menu moves the second one up.
        app.waitFor(AX.Summaries.modelMenu(0)).click()
        let up = app.menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@",
                                                   AX.Summaries.moveUp(0), "Move Up")).firstMatch
        XCTAssertTrue(up.waitForExistence(timeout: 5))
        XCTAssertFalse(up.isEnabled, "The first row can't move up")
        app.typeKey(.escape, modifierFlags: [])
        app.contextMenu(on: app.waitFor(AX.Summaries.modelRow(1)), choose: ["Move Up"])
        Wait.until(order(app), "value BEGINSWITH %@", "\(Self.appleOnMacBookPro); \(Self.qwen); ")
    }

    /// Dragging the second row onto the first moves it to the top in one edit; dragging it back down restores the
    /// order.
    @MainActor func testDragARowToTheTop() {
        let app = launch()
        Wait.until(order(app), "value BEGINSWITH %@", "\(Self.qwen); \(Self.appleOnMacBookPro); ")
        Wait.label(app.waitFor(AX.Summaries.listNote), contains: "Drag to change the order")
        app.waitFor(AX.Summaries.modelRow(1)).press(forDuration: 0.3, thenDragTo: app.waitFor(AX.Summaries.modelRow(0)))
        Wait.until(order(app), "value BEGINSWITH %@", "\(Self.appleOnMacBookPro); \(Self.qwen); ")
        Self.title(app.waitFor(AX.Summaries.modelRow(0)), contains: "1. Apple’s model")
        Self.title(app.waitFor(AX.Summaries.modelRow(1)), contains: "2. qwen3:14b")

        app.waitFor(AX.Summaries.modelRow(0)).press(forDuration: 0.3, thenDragTo: app.waitFor(AX.Summaries.modelRow(1)))
        Wait.until(order(app), "value BEGINSWITH %@", "\(Self.qwen); \(Self.appleOnMacBookPro); ")
    }

    /// Remove from List hides the row and says how to bring it back; Add Model lists it (beside the seeded removed
    /// gemma3:12b) and brings it back at the bottom.
    @MainActor func testRemoveAndAddBack() {
        let app = launch()
        Wait.until(order(app), "value BEGINSWITH %@", Self.qwen)
        app.waitFor(AX.Summaries.removedNote)   // gemma3:12b is removed in the seed

        app.waitFor(AX.Summaries.modelMenu(0)).click()
        app.chooseMenuItem("Remove from List", id: AX.Summaries.remove(0))
        Wait.until(order(app), "NOT (value CONTAINS %@)", "qwen3:14b")
        Self.title(app.waitFor(AX.Summaries.modelRow(0)), contains: "Apple’s model")

        app.waitFor(AX.Summaries.addModel).click()
        let gemma = app.menuItems.matching(NSPredicate(format: "title == %@", "gemma3:12b on MacBook Pro")).firstMatch
        XCTAssertTrue(gemma.waitForExistence(timeout: 5), "The seeded removed row is offered too")
        app.chooseMenuItem("qwen3:14b on MacBook Pro")
        Wait.until(order(app), "value ENDSWITH %@", Self.qwen)
        Wait.label(app.waitFor(AX.Summaries.removedNote),
                   contains: "Removed models aren’t added again by themselves.")
    }

    /// "If a preferred model isn’t ready": Use the next one by default (no minutes field); a preset is saved at once and
    /// the footnote follows; Custom… shows the field, where an entry that is not a whole number from 1 to 1440 shows
    /// the amber hint and is not saved, and a good one is; Use the next one takes the field away again.
    @MainActor func testTheWaitChoice() {
        let app = launch()
        let footnote = app.scrollTo(AX.Summaries.waitFootnote)
        Wait.label(footnote, equals: Self.waitNow)
        XCTAssertFalse(app.element(AX.Summaries.waitMinutes).exists, "No minutes field until Custom")

        app.waitFor(AX.Summaries.waitChoice).click()
        app.chooseMenuItem("Wait up to 15 minutes", id: AX.Summaries.waitOption("15"))
        Wait.label(footnote, contains: "summaries wait up to 15 minutes for it")

        app.waitFor(AX.Summaries.waitChoice).click()
        app.chooseMenuItem("Custom…", id: AX.Summaries.waitOption("custom"))
        let field = app.waitFor(AX.Summaries.waitMinutes)
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("2000\r")
        Wait.label(app.waitFor(AX.Summaries.waitHint), equals: "Enter a whole number of minutes, 1 to 1440.")
        Wait.label(footnote, contains: "summaries wait up to 15 minutes for it")   // nothing saved

        field.typeKey("a", modifierFlags: .command)
        field.typeText("20\r")
        app.waitForGone(AX.Summaries.waitHint)
        Wait.value(field, equals: "20")
        Wait.label(footnote, contains: "summaries wait up to 20 minutes for it")

        app.waitFor(AX.Summaries.waitChoice).click()
        app.chooseMenuItem("Use the next one", id: AX.Summaries.waitOption("useNext"))
        app.waitForGone(AX.Summaries.waitMinutes)
        Wait.label(footnote, equals: Self.waitNow)
    }

    /// The wait's footnote while summaries don't wait.
    static let waitNow = "Summaries are made straight away by the first model in your list that’s ready."

    /// Summary instructions: Edit… opens the sheet with the custom text; Reset to Default fills in the default and
    /// Save stores it ("Default"); a change is saved as "Custom". Save is disabled while nothing changed.
    @MainActor func testInstructionsResetAndSave() {
        let app = launch()
        // The instructions are on the Summaries half of Summaries & Models (the list is on its Models half; one pane
        // since the glass build of 2026-12-19, so the sidebar row would change nothing here).
        app.chooseSummariesSegment("summaries")
        Wait.label(app.scrollTo(AX.Summaries.instructionsRow), contains: "Custom")
        app.waitFor(AX.Summaries.instructionsEdit).click()
        app.waitFor(AX.Summaries.instructionsSheet)
        let editor = app.waitFor(AX.Summaries.instructionsEditor)
        Wait.value(editor, equals: Self.customPrompt)
        let save = app.button(AX.Summaries.instructionsSave, title: "Save")
        Wait.enabled(save, false)

        app.button(AX.Summaries.instructionsReset, title: "Reset to Default").click()
        Wait.value(editor, equals: Self.defaultPrompt)
        Wait.enabled(save, true)
        save.click()
        app.waitForGone(AX.Summaries.instructionsSheet)
        Wait.label(app.waitFor(AX.Summaries.instructionsRow), contains: "Default")

        app.waitFor(AX.Summaries.instructionsEdit).click()
        let again = app.waitFor(AX.Summaries.instructionsEditor)
        Wait.value(again, equals: Self.defaultPrompt)
        Wait.enabled(app.button(AX.Summaries.instructionsReset, title: "Reset to Default"), false)
        again.click()
        again.typeKey(.end, modifierFlags: .command)
        again.typeText(" Use British spelling.")
        Wait.label(app.waitFor(AX.Summaries.instructionsCount), contains: "of 1,000")
        app.button(AX.Summaries.instructionsSave, title: "Save").click()
        app.waitForGone(AX.Summaries.instructionsSheet)
        Wait.label(app.waitFor(AX.Summaries.instructionsRow), contains: "Custom")
    }
}
