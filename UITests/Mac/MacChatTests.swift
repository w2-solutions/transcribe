import XCTest

/// Chat on the Mac (`summaries-ui.md` "Decisions: chat UI"; written and compiled in M16, never run without Liam's OK):
/// the inspector's Chat tab (`transcript.chatToggle`: the Chat segment of `inspector.tabs` since the glass build of
/// 2026-12-19; it was the pane header's Chat toggle) and Recording → Show Chat (⌘J; View → Show Chat until then) show
/// the chat in the inspector beside the transcript; it stays open across
/// recordings and each recording gets a new chat; Return sends, Esc stops. The Chat tab's panel has no × and no Esc
/// to close (`testThePanelClosesFromItsOwnCloseButtonAndEsc` still tests those and is expected to fail: see
/// `redesign-status.md` "Glass build"). Updated for the glass build without a compiler; not run. The `summaries` seed with automatic
/// summaries off (Library order E, D, A, B, C) and the fake model's fixed answer (`TRANSCRIBE_LLM=lingering`: 3 s a
/// snapshot). On the Mac a message's text is its `label`, read as such (a question is a static text there, whose
/// `value` is its slug, so `Wait.label` would read the slug), and its slug is read from `AX.Chat.messageState`: an
/// answer with times that play is a group, and macOS publishes no value for a group (F2, 2026-12-04).
final class MacChatTests: FlowTestCase {
    static let answer = "Karan said the supplier quote comes on Friday [0:04]. Liam agreed to send the drawings [0:12]."
    /// A part of the answer while it streams, never the whole of it (still `answering` for 3 s once complete).
    static let partialAnswer = "label BEGINSWITH 'Karan' AND label != %@ AND %@ BEGINSWITH label"

    @MainActor private func launch(route: String, llm: String? = nil, seed: String = "summaries",
                                   extraEnvironment: [String: String] = [:]) -> XCUIApplication {
        var environment = ["TRANSCRIBE_SUMMARIES": "off"]
        if let llm { environment["TRANSCRIBE_LLM"] = llm }
        environment.merge(extraEnvironment) { _, new in new }
        let app = UITestApp.launch(seed: seed, route: route, extraEnvironment: environment)
        app.waitFor(AX.Transcript.screen, timeout: 20)
        return app
    }

    /// The inspector's Chat tab shows the chat and another tab takes its place; ⌘J opens the inspector at Chat and
    /// closes it again, and so does Recording → Hide Chat.
    @MainActor func testToolbarChatAndCommandJToggleTheInspector() {
        let app = launch(route: "transcript:2")
        XCTAssertFalse(app.element(AX.Chat.panel).exists, "Closed until asked for")
        app.waitFor(AX.Transcript.chatToggle).click()
        app.waitFor(AX.Chat.panel)
        app.waitFor(AX.Chat.note)
        XCTAssertFalse(app.element(AX.Chat.done).exists, "No Done on the Mac: the Chat tab is the way in and out")
        app.waitFor(AX.Inspector.tab("summary")).click()
        app.waitForGone(AX.Chat.panel)

        app.shortcut("j")
        app.waitFor(AX.Chat.panel)
        // ⌘J again closes the inspector while it is at Chat.
        app.shortcut("j")
        app.waitForGone(AX.Chat.panel)
        app.waitForGone(AX.Inspector.tab("summary"))

        app.shortcut("j")
        app.waitFor(AX.Chat.panel)
        app.chooseMenuBar("Recording", ["Hide Chat"])
        app.waitForGone(AX.Chat.panel)
    }

    /// Return sends; the answer streams in; ⇧Return adds a line where the caret is instead of sending (M16 review:
    /// it once always added it at the end).
    @MainActor func testReturnSendsAndTheAnswerArrives() {
        let app = launch(route: "chat:2")
        let field = app.waitFor(AX.Chat.field, timeout: 15)
        field.click()
        field.typeText("And who said it?")
        field.typeKey(.leftArrow, modifierFlags: .command)
        field.typeText("What was decided?")
        field.typeKey(.return, modifierFlags: .shift)
        XCTAssertFalse(app.element(AX.Chat.message(0)).waitForExistence(timeout: 2), "⇧Return does not send")
        Wait.value(field, equals: "What was decided?\nAnd who said it?")
        field.typeKey(.return, modifierFlags: [])
        let question = app.waitFor(AX.Chat.message(0))
        Wait.value(app.waitFor(AX.Chat.messageState(0)), equals: "user")
        Wait.until(question, "label == %@", "What was decided?\nAnd who said it?")
        let answer = app.waitFor(AX.Chat.message(1))
        Wait.value(app.waitFor(AX.Chat.messageState(1)), equals: "answer", timeout: 15)
        Wait.until(answer, "label == %@", Self.answer)
    }

    /// Esc stops an answer being made and keeps its part.
    @MainActor func testEscapeStopsTheAnswer() {
        let app = launch(route: "chat:2", llm: "lingering")
        let field = app.waitFor(AX.Chat.field, timeout: 15)
        field.click()
        field.typeText("What did Karan say?")
        field.typeKey(.return, modifierFlags: [])
        let answer = app.waitFor(AX.Chat.message(1))
        Wait.until(answer, Self.partialAnswer, Self.answer, Self.answer, timeout: 15)
        let state = app.waitFor(AX.Chat.messageState(1))
        XCTAssertEqual(state.value as? String, "answering", "Still answering while only a part shows")
        app.typeKey(.escape, modifierFlags: [])
        Wait.value(state, equals: "stopped")
        XCTAssertTrue(Self.answer.hasPrefix(answer.label) && answer.label.count < Self.answer.count,
                      "Only the part said before Esc")
        app.waitFor(AX.Chat.send)
    }

    /// The panel closes from itself (2026-12-18): its × closes it; opened again, the field has the focus, so typing
    /// goes straight in; Esc with text in the field leaves the panel open, and Esc with the field empty closes it.
    @MainActor func testThePanelClosesFromItsOwnCloseButtonAndEsc() {
        let app = launch(route: "transcript:2")
        app.waitFor(AX.Transcript.chatToggle).click()
        app.waitFor(AX.Chat.panel)
        app.waitFor(AX.Chat.close).click()
        app.waitForGone(AX.Chat.panel)

        app.shortcut("j")
        let field = app.waitFor(AX.Chat.field, timeout: 15)
        Wait.until(field, "hasKeyboardFocus == true")
        app.typeText("Who")
        Wait.value(field, equals: "Who")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.element(AX.Chat.panel).exists, "Esc with a question typed keeps the panel")
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        app.waitForGone(AX.Chat.panel)
    }

    /// The inspector stays open when another recording is chosen (a click on its timeline row), and that recording's
    /// chat starts empty.
    @MainActor func testTheInspectorStaysOpenAcrossRecordingsWithANewChat() {
        let app = launch(route: "chat:2")
        app.waitFor(AX.Chat.suggestion(0), timeout: 15).click()
        Wait.value(app.waitFor(AX.Chat.messageState(1)), equals: "answer", timeout: 15)
        app.openHomeRow(3)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Chat.panel)
        app.waitFor(AX.Chat.note)
        XCTAssertFalse(app.element(AX.Chat.message(0)).exists, "Each recording gets a new chat")
    }

    /// A failed recording with turns has the ready layout: the inspector's Chat tab, and Recording → Show Chat (⌘J)
    /// with it.
    @MainActor func testCommandJOnAFailedRecordingWithTurns() {
        let app = launch(route: "transcript:latest", seed: "failedProcessing")
        app.waitFor(AX.Transcript.retryButton)
        app.waitFor(AX.Transcript.chatToggle)
        app.shortcut("j")
        app.waitFor(AX.Chat.panel)
        app.waitFor(AX.Chat.note)
        app.chooseMenuBar("Recording", ["Hide Chat"])
        app.waitForGone(AX.Chat.panel)
    }

    /// No model on this Mac is ready (Apple Intelligence off, and a model server's only model not running): the panel
    /// points to the list, and Open Settings lands on Settings → Summaries with the list. (This replaces milestone 1's
    /// stub chosen with `-showModelProviders`, which is gone.)
    @MainActor func testNoReadyModelOpensTheSummariesSettings() {
        let app = launch(route: "transcript:2", llm: "notEnabled",
                         extraEnvironment: ["TRANSCRIBE_LOCAL_SERVERS": "ollama:qwen3:14b=notRunning"])
        app.waitFor(AX.Transcript.chatToggle).click()
        Wait.label(app.waitFor(AX.Chat.unavailable),
                   equals: "Chat needs a model that’s ready on this Mac. Check Settings → Models.")
        XCTAssertFalse(app.element(AX.Chat.field).exists, "No input bar")
        app.waitFor(AX.Chat.openSettings).click()
        app.waitFor(AX.Summaries.models)
        Wait.until(app.waitFor(AX.Summaries.order), "value CONTAINS %@", "local|ollama|qwen3:14b on this Mac")
    }

    /// ⋯ Chat About This Recording opens the inspector; where Apple Intelligence is off it says so, with no input.
    @MainActor func testUnavailableShowsTheNote() {
        let app = launch(route: "transcript:2", llm: "notEnabled")
        app.chooseFromPlainMenu(AX.Transcript.moreButton, item: "Chat About This Recording", id: AX.Transcript.Menu.chat)
        Wait.label(app.waitFor(AX.Chat.unavailable), equals: "Turn on Apple Intelligence to chat about this transcript.")
        XCTAssertFalse(app.element(AX.Chat.field).exists, "No input bar")
    }
}
