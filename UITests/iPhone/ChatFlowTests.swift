import XCTest

/// Chat with a transcript on the iPhone (`summaries-ui.md` "Decisions: chat UI"): the sheet, its messages, Stop, the
/// suggestions, New chat, the unavailable note and the Summary section's chat button. The `summaries` seed with
/// automatic summaries off (home order E, D, A, B, C, rows 0 to 4; `chat:2` is A, with a ready summary) and the fake model,
/// whose chat answer is fixed and streams in four snapshots (`FakeChatSession.answer`; `TRANSCRIBE_LLM=lingering` takes
/// 3 s a snapshot, so a test can read a part of it and press Stop; at `slow`'s 1 s the queries missed the stream). Nothing is saved: UI-test stores are in memory, and the chat lives only as long as the transcript.
final class ChatFlowTests: FlowTestCase {
    /// The fake model's fixed answer.
    static let answer = "Karan said the supplier quote comes on Friday [0:04]. Liam agreed to send the drawings [0:12]."
    static let cardA = 2
    /// A part of the answer while it streams: the lingering fake keeps the whole answer `answering` for 3 s more, so a
    /// slow query that lands then must not count as a part (its argument is `answer`).
    /// The predicate checks the label is a part of the answer itself (`%@ BEGINSWITH label`): reading the label again
    /// after the wait could already find the whole answer.
    static let partialAnswer = "value == 'answering' AND label BEGINSWITH 'Karan' AND label != %@ AND %@ BEGINSWITH label"

    @MainActor private func launch(route: String, llm: String? = nil, seed: String = "summaries") -> XCUIApplication {
        var environment = ["TRANSCRIBE_SUMMARIES": "off"]
        if let llm { environment["TRANSCRIBE_LLM"] = llm }
        let app = UITestApp.launch(seed: seed, route: route, extraEnvironment: environment)
        app.waitFor(AX.Transcript.screen, timeout: 20)
        return app
    }

    /// The transcript A with its chat open by the launch route.
    @MainActor private func launchChat(llm: String? = nil) -> XCUIApplication {
        let app = launch(route: "chat:\(Self.cardA)", llm: llm)
        app.waitFor(AX.Chat.panel, timeout: 15)
        return app
    }

    @MainActor private func ask(_ app: XCUIApplication, _ question: String) {
        let field = app.waitFor(AX.Chat.field)
        field.press()
        field.typeText(question)
        app.waitFor(AX.Chat.send).press()
    }

    /// A question shows in its bubble; the answer streams into one message (a part of it shows while it is made,
    /// with Stop in Send's place), then reads whole and Send is back.
    @MainActor func testAskStreamsAnAnswer() {
        let app = launchChat(llm: "lingering")
        app.waitFor(AX.Chat.note)
        // Return adds a line (only the arrow sends), so the keyboard shows no "send" key (final review).
        app.waitFor(AX.Chat.field).press()
        if app.keyboards.firstMatch.waitForExistence(timeout: 5) {
            let sendKey = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] %@", "send")).firstMatch
            XCTAssertFalse(sendKey.exists, "The keyboard's Return key says return, not send")
        }
        ask(app, "When does the quote come?")
        let question = app.waitFor(AX.Chat.message(0))
        Wait.value(question, equals: "user")
        Wait.label(question, equals: "When does the quote come?")
        let answer = app.waitFor(AX.Chat.message(1))
        // Part of the answer, while it is still being made (never the whole of it, which stays `answering` until the
        // stream ends).
        Wait.until(answer, Self.partialAnswer, Self.answer, Self.answer, timeout: 15,
                   "A streamed part of the answer, not all of it")
        XCTAssertTrue(app.element(AX.Chat.stop).exists, "Stop shows while answering")
        Wait.value(answer, equals: "answer", timeout: 30)
        Wait.label(answer, equals: Self.answer)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: AX.Chat.message(1)).count, 1,
                       "One message grew in place")
        XCTAssertFalse(app.element(AX.Chat.message(2)).exists, "Two messages: the question and its answer")
        app.waitFor(AX.Chat.send)
        XCTAssertFalse(app.element(AX.Chat.stop).exists, "Send is back once the answer is done")
        XCTAssertFalse(app.element(AX.Chat.note).exists, "The note shows only over an empty chat")
    }

    /// Stop keeps what was said so far, marked stopped, and the answer never grows after it.
    @MainActor func testStopKeepsThePartialAnswer() {
        let app = launchChat(llm: "lingering")
        ask(app, "What did Karan say?")
        let answer = app.waitFor(AX.Chat.message(1))
        Wait.until(answer, Self.partialAnswer, Self.answer, Self.answer, timeout: 15)
        app.waitFor(AX.Chat.stop).press()
        Wait.value(answer, equals: "stopped")
        let kept = answer.label
        XCTAssertFalse(kept.isEmpty, "The partial answer stays")
        XCTAssertTrue(Self.answer.hasPrefix(kept) && kept.count < Self.answer.count,
                      "Only the part said before Stop: “\(kept)”")
        app.waitFor(AX.Chat.send)
        // Past the next snapshot (3 s apart): nothing more arrives.
        XCTAssertFalse(app.element(AX.Chat.message(1)).waitForValue(notEqual: "stopped", timeout: 7),
                       "The stopped answer stays stopped")
        XCTAssertEqual(answer.label, kept, "The stopped answer never grows")
    }

    /// A suggestion asks itself.
    @MainActor func testSuggestionSends() {
        let app = launchChat()
        Wait.label(app.waitFor(AX.Chat.suggestion(0)), equals: "What was decided?")
        Wait.label(app.waitFor(AX.Chat.suggestion(1)), equals: "Who agreed to do what?")
        app.element(AX.Chat.suggestion(0)).press()
        Wait.label(app.waitFor(AX.Chat.message(0)), equals: "What was decided?")
        let answer = app.waitFor(AX.Chat.message(1))
        Wait.value(answer, equals: "answer", timeout: 15)
        Wait.label(answer, equals: Self.answer)
        app.waitForGone(AX.Chat.suggestion(0))
    }

    /// New chat clears the messages, without asking, and the empty chat's note and suggestions are back. It has
    /// nothing to clear (disabled) over an empty chat.
    @MainActor func testNewChatClears() {
        let app = launchChat()
        XCTAssertFalse(app.waitFor(AX.Chat.newChat).isEnabled, "New chat is disabled over an empty chat")
        app.waitFor(AX.Chat.suggestion(1)).press()
        Wait.value(app.waitFor(AX.Chat.message(1)), equals: "answer", timeout: 15)
        Wait.until(app.element(AX.Chat.newChat), "isEnabled == true", timeout: 5)
        app.waitFor(AX.Chat.newChat).press()
        app.waitForGone(AX.Chat.message(0))
        app.waitFor(AX.Chat.note)
        app.waitFor(AX.Chat.suggestion(0))
        Wait.until(app.element(AX.Chat.newChat), "isEnabled == false", timeout: 5)
        // A new question starts the numbering again.
        ask(app, "Who spoke?")
        Wait.label(app.waitFor(AX.Chat.message(0)), equals: "Who spoke?")
    }

    /// The chat is kept while its transcript is open (Done, then ⋯ Chat about this recording shows the same messages),
    /// and gone once the transcript closes: opening it again starts an empty chat.
    @MainActor func testChatIsGoneAfterLeavingTheTranscript() {
        let app = launchChat()
        app.waitFor(AX.Chat.suggestion(0)).press()
        Wait.value(app.waitFor(AX.Chat.message(1)), equals: "answer", timeout: 15)
        app.waitFor(AX.Chat.done).press()
        app.waitForGone(AX.Chat.panel)

        openChatFromTheMenu(app)
        Wait.label(app.waitFor(AX.Chat.message(0)), equals: "What was decided?")
        app.waitFor(AX.Chat.done).press()
        app.waitForGone(AX.Chat.panel)

        app.goBack()
        app.waitFor(AX.Home.screen)
        app.portAOpenRow(Self.cardA)
        app.waitFor(AX.Transcript.screen)
        openChatFromTheMenu(app)
        app.waitFor(AX.Chat.note)
        XCTAssertFalse(app.element(AX.Chat.message(0)).exists, "Nothing kept after leaving the transcript")
    }

    /// An iPhone that can't run Apple’s model: ⋯ still opens the panel, which says why, with no input bar, and New
    /// chat is offered to pick a model again (D18: enabled while the chat can't run). (The iPhone never offers Open
    /// Settings: no model of its own needs setting up.)
    @MainActor func testUnavailableOnAnIneligiblePhone() {
        let app = launch(route: "transcript:\(Self.cardA)", llm: "ineligible")
        openChatFromTheMenu(app)
        Wait.label(app.waitFor(AX.Chat.unavailable),
                   equals: "Chat isn’t available on this iPhone: it needs Apple Intelligence.")
        XCTAssertFalse(app.element(AX.Chat.field).exists, "No input bar")
        XCTAssertFalse(app.element(AX.Chat.send).exists, "No Send")
        XCTAssertFalse(app.element(AX.Chat.suggestion(0)).exists, "No suggestions")
        XCTAssertTrue(app.waitFor(AX.Chat.newChat).isEnabled, "New chat picks a model again (D18)")
    }

    /// The Summary section's "Chat about this recording" shows only where chat can run, and opens the chat.
    @MainActor func testSectionChatButtonOnlyWhenAvailable() {
        let app = launch(route: "transcript:\(Self.cardA)")
        Wait.value(app.waitFor(AX.Transcript.Summary.section, timeout: 15), equals: "ready")
        let button = app.waitFor(AX.Transcript.Summary.chat)
        Wait.label(button, contains: "Chat about this recording")
        button.press()
        app.waitFor(AX.Chat.panel)
        app.waitFor(AX.Chat.field)
        app.terminate()

        let ineligible = launch(route: "transcript:\(Self.cardA)", llm: "ineligible")
        Wait.value(ineligible.waitFor(AX.Transcript.Summary.section, timeout: 15), equals: "ready")
        XCTAssertFalse(ineligible.element(AX.Transcript.Summary.chat).waitForExistence(timeout: 3),
                       "No chat button where chat can't run")
        ineligible.terminate()

        let notEnabled = launch(route: "transcript:\(Self.cardA)", llm: "notEnabled")
        Wait.value(notEnabled.waitFor(AX.Transcript.Summary.section, timeout: 15), equals: "ready")
        XCTAssertFalse(notEnabled.element(AX.Transcript.Summary.chat).waitForExistence(timeout: 3),
                       "No chat button while Apple Intelligence is off")
    }

    /// With the chat open at its medium height the transcript stays usable: a speaker's people chip → Name… closes
    /// the chat and opens Name Speaker (one sheet at a time); closing that, the chat opens again with its messages.
    @MainActor func testTappingASpeakerChipWithChatOpenShowsNameSpeaker() {
        let app = launch(route: "chat:latest", seed: "twoSpeakersUnnamed")
        app.waitFor(AX.Chat.panel, timeout: 15)
        app.waitFor(AX.Chat.suggestion(0)).press()
        Wait.value(app.waitFor(AX.Chat.message(1)), equals: "answer", timeout: 15)

        app.portAWaitChip(1, unnamed: "Speaker 2")
        let chip = app.element(AX.Transcript.chip(1))
        XCTAssertTrue(chip.isHittable, "The people chips show above the chat at its medium height")
        app.portAChooseChipMenu(1, "name", title: "Name…")
        app.waitFor(AX.NameSpeaker.sheet)
        app.waitForGone(AX.Chat.panel)

        app.waitFor(AX.NameSpeaker.closeButton).press()
        app.waitForGone(AX.NameSpeaker.sheet)
        openChatFromTheMenu(app)
        Wait.label(app.waitFor(AX.Chat.message(0)), equals: "What was decided?")
    }

    /// ⋯ Tags… with the chat up: the chat closes first and the tag sheet shows (one sheet at a time); the ⋯ menu is
    /// reachable above the chat at its medium height.
    @MainActor func testTagsWithChatOpenShowsTheTagSheet() {
        let app = launchChat()
        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.tags, timeout: 5).press()
        app.waitFor(AX.Tags.sheet)
        app.waitForGone(AX.Chat.panel)
    }

    /// A failed recording with turns has the ready layout, so it offers chat. Try again processes it again: the chat
    /// goes with the transcript it read (the sheet closes over the processing layout), and once the recording is
    /// ready the chat starts empty.
    @MainActor func testTryAgainStartsANewChat() {
        let app = launch(route: "chat:latest", seed: "failedProcessing")
        app.waitFor(AX.Chat.panel, timeout: 15)
        app.waitFor(AX.Chat.suggestion(0)).press()
        Wait.value(app.waitFor(AX.Chat.message(1)), equals: "answer", timeout: 15)

        let retry = app.waitFor(AX.Transcript.retryButton)
        XCTAssertTrue(retry.isHittable, "Try again shows above the chat at its medium height")
        retry.press()
        app.waitForGone(AX.Chat.panel, timeout: 15)
        app.waitForGone(AX.Transcript.retryButton, timeout: 60)
        app.waitFor(AX.Transcript.speakers, timeout: 60)
        XCTAssertFalse(app.element(AX.Chat.panel).exists, "The chat does not come back by itself")

        openChatFromTheMenu(app)
        app.waitFor(AX.Chat.note)
        XCTAssertFalse(app.element(AX.Chat.message(0)).exists, "The chat about the old transcript is gone")
    }

    /// `chat:<ref>` on a recording still processing: the transcript shows without the chat, which opens once the
    /// recording is ready; the request is then used, so opening the recording again shows no chat.
    @MainActor func testChatRouteWaitsUntilTheRecordingIsReady() {
        let app = UITestApp.launch(seed: "processingHeld", route: "chat:latest",
                                   extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.Transcript.screen, timeout: 20)
        app.waitFor(AX.Chat.panel, timeout: 60)
        XCTAssertTrue(app.element(AX.Transcript.speakers).exists, "The chat opened on the ready layout")
        app.waitFor(AX.Chat.done).press()
        app.waitForGone(AX.Chat.panel)

        app.goBack()
        app.waitFor(AX.Home.screen)
        app.portAOpenRow(0)
        app.waitFor(AX.Transcript.screen)
        XCTAssertFalse(app.element(AX.Chat.panel).waitForExistence(timeout: 3), "No chat unasked")
    }

    // MARK: Times that play (O2)

    /// A time in an answer is a link (shown without its brackets) that plays the recording from there: the sheet comes
    /// back to its medium height so the transcript shows, and while the recording plays the chat header has play/pause
    /// (the player bar is under the sheet). Recording A is 0:20 long, so both of the answer's times link.
    @MainActor func testAskAndATimePlays() {
        let app = launchChat()
        app.waitFor(AX.Chat.suggestion(0)).press()
        Wait.value(app.waitFor(AX.Chat.message(1)), equals: "answer", timeout: 15)
        XCTAssertFalse(app.element(AX.Chat.playPause).exists, "No play/pause before the recording plays")
        XCTAssertTrue(app.links["0:04"].waitForExistence(timeout: 5), "The first time is a link")
        let time = app.links["0:12"]
        XCTAssertTrue(time.waitForExistence(timeout: 5), "The second time is a link")

        // The sheet at its large height first: playing a time brings it down to medium.
        let window = app.windows.firstMatch
        let panel = app.element(AX.Chat.panel)
        panel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.01))
            .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)))
        XCTAssertTrue(poll(timeout: 5) { panel.frame.minY < window.frame.height * 0.3 }, "The chat at its large height")

        // Paused straight away: A has only 8 s left after 0:12, and at its end the player rewinds to 0:00 and the
        // header's play/pause goes, so nothing slow runs while it plays.
        time.press()
        let playPause = app.waitFor(AX.Chat.playPause)
        Wait.label(playPause, equals: "Pause")
        playPause.press()
        Wait.label(playPause, equals: "Play")
        XCTAssertTrue(poll(timeout: 5) { panel.frame.minY > window.frame.height * 0.35 },
                      "The chat back at its medium height")

        // Closed, the player bar shows where it played from: 0:12 or a moment later.
        app.waitFor(AX.Chat.done).press()
        app.waitForGone(AX.Chat.panel)
        Wait.until(app.waitFor(AX.Transcript.playerPosition), "value MATCHES %@", "0:1[2-9] of 0:20", timeout: 5,
                   "Playback started at the answer's 0:12")
    }

    /// The audio is on the other iPhone, not here (`remoteLibrary`): the times stay as written, nothing is a link and
    /// nothing plays. (The answer is one element without links, so there is no time to tap here; what a chosen time
    /// does without the audio is `ChatCitationsTests.linkedOnlyWhenChoosingWouldPlay`.)
    @MainActor func testACitationWithoutLocalAudioPlaysNothing() {
        let app = UITestApp.launch(seed: "empty", sync: "remoteLibrary", extraEnvironment: ["TRANSCRIBE_SUMMARIES": "off"])
        app.portAWaitForHome()
        app.portAOpenRow(0)
        app.waitFor(AX.Transcript.screen)
        app.waitFor(AX.Transcript.audioElsewhere)
        openChatFromTheMenu(app)
        app.waitFor(AX.Chat.suggestion(0)).press()
        let answer = app.waitFor(AX.Chat.message(1))
        Wait.value(answer, equals: "answer", timeout: 15)
        Wait.label(answer, equals: Self.answer)
        XCTAssertFalse(app.links["0:04"].exists, "No link without the audio here")
        XCTAssertFalse(app.links["0:12"].exists, "No link without the audio here")
        XCTAssertFalse(app.element(AX.Chat.playPause).exists, "No play/pause: nothing plays")
        XCTAssertFalse(app.element(AX.Transcript.player).exists, "No player without local audio")
    }

    /// Checks `condition` every 0.2 s until it holds (true) or `timeout` passes (false).
    @MainActor private func poll(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    @MainActor private func openChatFromTheMenu(_ app: XCUIApplication) {
        app.waitFor(AX.Transcript.moreButton).press()
        app.waitFor(AX.Transcript.Menu.chat, timeout: 5).press()
        app.waitFor(AX.Chat.panel)
    }
}

private extension XCUIElement {
    /// Waits for the value to become something other than `value`; true when it did within `timeout`.
    @MainActor func waitForValue(notEqual value: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "value != %@", value)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
