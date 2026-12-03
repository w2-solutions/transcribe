import XCTest

/// Chat on the Mac (`summaries-ui.md` "Decisions: chat UI"; written and compiled in M16, never run without Liam's OK):
/// the toolbar's Chat and View → Show Chat (⌘J) open a trailing inspector beside the transcript; it stays open across
/// recordings and each recording gets a new chat; Return sends, Esc stops. The `summaries` seed with automatic
/// summaries off (Library order E, D, A, B, C) and the fake model's fixed answer (`TRANSCRIBE_LLM=lingering`: 3 s a
/// snapshot).
final class MacChatTests: FlowTestCase {
    static let answer = "Karan said the supplier quote comes on Friday [0:04]. Liam agreed to send the drawings [0:12]."

    @MainActor private func launch(route: String, llm: String? = nil) -> XCUIApplication {
        var environment = ["TRANSCRIBE_SUMMARIES": "off"]
        if let llm { environment["TRANSCRIBE_LLM"] = llm }
        let app = UITestApp.launch(seed: "summaries", route: route, extraEnvironment: environment)
        app.waitFor(AX.Transcript.screen, timeout: 20)
        return app
    }

    /// The toolbar's Chat opens the inspector and closes it again; ⌘J does the same.
    @MainActor func testToolbarChatAndCommandJToggleTheInspector() {
        let app = launch(route: "transcript:2")
        XCTAssertFalse(app.element(AX.Chat.panel).exists, "Closed until asked for")
        app.waitFor(AX.Transcript.toolbarChat).click()
        app.waitFor(AX.Chat.panel)
        app.waitFor(AX.Chat.note)
        XCTAssertFalse(app.element(AX.Chat.done).exists, "No Done on the Mac: the inspector closes from the toolbar")
        app.element(AX.Transcript.toolbarChat).click()
        app.waitForGone(AX.Chat.panel)

        app.shortcut("j")
        app.waitFor(AX.Chat.panel)
        app.chooseMenuBar("View", ["Hide Chat"])
        app.waitForGone(AX.Chat.panel)
    }

    /// Return sends; the answer streams in; ⇧Return adds a line instead of sending.
    @MainActor func testReturnSendsAndTheAnswerArrives() {
        let app = launch(route: "chat:2")
        let field = app.waitFor(AX.Chat.field, timeout: 15)
        field.click()
        field.typeText("What was decided?")
        field.typeKey(.return, modifierFlags: .shift)
        XCTAssertFalse(app.element(AX.Chat.message(0)).waitForExistence(timeout: 2), "⇧Return does not send")
        field.typeText("And who said it?")
        field.typeKey(.return, modifierFlags: [])
        let question = app.waitFor(AX.Chat.message(0))
        Wait.value(question, equals: "user")
        Wait.label(question, equals: "What was decided?\nAnd who said it?")
        let answer = app.waitFor(AX.Chat.message(1))
        Wait.value(answer, equals: "answer", timeout: 15)
        Wait.label(answer, equals: Self.answer)
    }

    /// Esc stops an answer being made and keeps its part.
    @MainActor func testEscapeStopsTheAnswer() {
        let app = launch(route: "chat:2", llm: "lingering")
        let field = app.waitFor(AX.Chat.field, timeout: 15)
        field.click()
        field.typeText("What did Karan say?")
        field.typeKey(.return, modifierFlags: [])
        let answer = app.waitFor(AX.Chat.message(1))
        Wait.until(answer, "value == 'answering' AND label BEGINSWITH 'Karan'", timeout: 15)
        app.typeKey(.escape, modifierFlags: [])
        Wait.value(answer, equals: "stopped")
        XCTAssertTrue(Self.answer.hasPrefix(answer.label) && answer.label.count < Self.answer.count,
                      "Only the part said before Esc")
        app.waitFor(AX.Chat.send)
    }

    /// The inspector stays open when another recording is chosen, and that recording's chat starts empty.
    @MainActor func testTheInspectorStaysOpenAcrossRecordingsWithANewChat() {
        let app = launch(route: "chat:2")
        app.waitFor(AX.Chat.suggestion(0), timeout: 15).click()
        Wait.value(app.waitFor(AX.Chat.message(1)), equals: "answer", timeout: 15)
        app.openCard(3)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Chat.panel)
        app.waitFor(AX.Chat.note)
        XCTAssertFalse(app.element(AX.Chat.message(0)).exists, "Each recording gets a new chat")
    }

    /// ⋯ Chat About This Recording opens the inspector; where Apple Intelligence is off it says so, with no input.
    @MainActor func testUnavailableShowsTheNote() {
        let app = launch(route: "transcript:2", llm: "notEnabled")
        app.chooseFromPlainMenu(AX.Transcript.moreButton, item: "Chat About This Recording", id: AX.Transcript.Menu.chat)
        Wait.label(app.waitFor(AX.Chat.unavailable), equals: "Turn on Apple Intelligence to chat about this transcript.")
        XCTAssertFalse(app.element(AX.Chat.field).exists, "No input bar")
    }
}
