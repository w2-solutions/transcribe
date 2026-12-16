import XCTest

/// The chat sheet and the Summary card as the redesign of 2026-12-16 draws them (`transcript-redesign.md` "Chat" and
/// "Header"; boards T-iPhone-Chat, T-iPhone-ChatStates, T-iPhone-Transcript), under the new home. The `canvas` seed at
/// the board's clock with automatic summaries off: recording 1 (newest first) is "Site handover with Karan", with a
/// ready summary whose action items are owned by Liam and Karan. The fake model's chat answer is fixed
/// (`FakeChatSession.answer`). UI-test settings are a fresh suite per launch, so every launch is this device's first
/// chat and shows the explainer.
final class ChatRedesignTests: FlowTestCase {
    static let siteHandover = 1

    @MainActor private func launch(route: String, llm: String? = nil) -> XCUIApplication {
        var environment = ["TRANSCRIBE_SUMMARIES": "off"]
        if let llm { environment["TRANSCRIBE_LLM"] = llm }
        let app = UITestApp.launch(seed: "canvas", route: route, now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: environment, extraArguments: ["-newHome"])
        app.waitFor(AX.Transcript.screen, timeout: 20)
        return app
    }

    @MainActor private func launchChat(llm: String? = nil) -> XCUIApplication {
        let app = launch(route: "chat:\(Self.siteHandover)", llm: llm)
        app.waitFor(AX.Chat.sheet, timeout: 15)
        app.waitFor(AX.Chat.panel)
        return app
    }

    /// A new chat: the sheet around the panel, the explainer (first chat on this device), the note and the two
    /// suggestions; nothing to send and nothing to clear yet.
    @MainActor func testANewChatShowsTheExplainerNoteAndSuggestions() {
        let app = launchChat()
        let explainer = app.waitFor(AX.Chat.explainer)
        Wait.label(explainer, contains: "Ask about one recording.")
        app.waitFor(AX.Chat.note)
        Wait.label(app.waitFor(AX.Chat.suggestion(0)), equals: "What was decided?")
        Wait.label(app.waitFor(AX.Chat.suggestion(1)), equals: "Who agreed to do what?")
        Wait.enabled(app.waitFor(AX.Chat.send), false)
        Wait.enabled(app.waitFor(AX.Chat.newChat), false)
        XCTAssertFalse(app.element(AX.Chat.openSettings).exists, "Chat can run here, so nothing to set up")
    }

    /// A suggestion asks itself; once the answer is whole, "Copy" shows under it (never under the question), reads
    /// "Copied" when pressed and goes back. The explainer leaves with the empty state.
    @MainActor func testAFinishedAnswerOffersCopy() {
        let app = launchChat()
        app.waitFor(AX.Chat.suggestion(0)).press()
        let answer = app.waitFor(AX.Chat.message(1), timeout: 15)
        Wait.value(answer, equals: "answer", timeout: 20)
        app.waitFor(AX.Chat.answer(1))
        let copy = app.waitFor(AX.Chat.answerCopy(1))
        Wait.label(copy, equals: "Copy")
        XCTAssertFalse(app.element(AX.Chat.answerCopy(0)).exists, "No Copy under the question")
        app.waitForGone(AX.Chat.explainer)
        copy.press()
        Wait.label(copy, equals: "Copied", timeout: 3)
        Wait.label(copy, equals: "Copy", timeout: 5)
        Wait.value(app.element(AX.Chat.message(1)), equals: "answer")
    }

    /// Done closes the sheet and leaves the transcript.
    @MainActor func testDoneClosesTheSheet() {
        let app = launchChat()
        app.waitFor(AX.Chat.done).press()
        app.waitForGone(AX.Chat.sheet)
        XCTAssertTrue(app.element(AX.Transcript.screen).exists)
    }

    /// Apple Intelligence's own reason on a phone that can't run it, in ink: no field, no Open Settings (only Apple's
    /// model is listed, and the fix is not in Transcribe's Settings).
    @MainActor func testAPhoneThatCannotChatSaysWhyWithoutSettings() {
        let app = launchChat(llm: "ineligible")
        Wait.label(app.waitFor(AX.Chat.unavailable), contains: "Apple Intelligence")
        XCTAssertFalse(app.element(AX.Chat.field).exists, "No field while chat can't run")
        XCTAssertFalse(app.element(AX.Chat.openSettings).exists, "Nothing to set in Transcribe")
    }

    /// The iPhone opens the Summary card collapsed (the 2026-12-11 decision); a tap on its heading's chevron opens it
    /// to the lists, with each owned action item read with its owner, and closes it again.
    @MainActor func testTheSummaryCardOpensFromItsHeading() {
        let app = launch(route: "transcript:\(Self.siteHandover)")
        let section = app.waitFor(AX.Transcript.Summary.section, timeout: 15)
        Wait.value(section, equals: "ready")
        let header = app.waitFor(AX.Transcript.Summary.header)
        Wait.value(header, equals: "Collapsed")
        Wait.value(app.waitFor(AX.Transcript.Summary.toggle), equals: "Collapsed")
        XCTAssertFalse(app.element(AX.Transcript.Summary.point(0)).exists, "Collapsed: no lists")
        header.press()
        Wait.value(app.element(AX.Transcript.Summary.header), equals: "Expanded")
        Wait.value(app.element(AX.Transcript.Summary.toggle), equals: "Expanded")
        app.waitFor(AX.Transcript.Summary.point(0))
        let task = app.scrollTo(AX.Transcript.Summary.actionItem(0), up: false)
        Wait.label(task, contains: " — ")
        app.scrollTo(AX.Transcript.Summary.header, up: true).press()
        Wait.value(app.element(AX.Transcript.Summary.header), equals: "Collapsed")
        app.waitForGone(AX.Transcript.Summary.point(0))
    }
}
