import XCTest

/// What others share with this account, on the iPhone, over the fake iCloud's sharing scenarios (`TRANSCRIBE_SHARING`;
/// never CloudKit), with an empty library of the user's own.
/// - `recipient`: Sam shares A ("Planning the site visit", transcript, with Sam's summary), B (transcript, no summary),
///   C (summary only) and D (audio, its audio in iCloud; shown as older than C); Priya shares "Budget review"
///   (transcript). Both accepted before. `shared:<n>` counts the copies by sender name, then newest first: 0 Priya's
///   "Budget review", then Sam's 1 A, 2 B, 3 C, 4 D.
/// - `recipientBoth`: `recipient` with this account's own summary of B, and Sam's summary of B made after it.
/// - `recipientInvited`: Sam's share of the same three, invited and not accepted; `TRANSCRIBE_SHARE_INVITE` leaves an
///   invitation waiting, as the scene delegate would (`pending` from Sam, `ownShare`, `ended`).
/// The shared transcript's cases (M25) follow the lists'.
///
/// Ported by tranche 3.2b. Shared with me and the Library's entry row are gone (contracts decision 4): a shared copy is
/// a row of home under All (value `shared`, its summary "From Sam, …") and a result in Search, and People lists who
/// shares with this account under "Shared with you". Stop Receiving is a shared row's menu item. Home rows are found by
/// their title or their sender, since the copies' dates interleave. A shared row exposes its unseen dot and the
/// sender's overview as an own row does (`home.row.<i>.unseen`, `home.row.<i>.preview`), and
/// `TRANSCRIBE_SHARING_WITHDRAW_WHEN=listed` reads home's shared rows (tranche 3b).
final class SharedWithMeFlowTests: FlowTestCase {
    @MainActor private func launch(_ scenario: String, invite: String? = nil, route: String? = nil,
                                   seed: String = "empty", fetchFails: Bool = false,
                                   extra: [String: String] = [:]) -> XCUIApplication {
        var environment = ["TRANSCRIBE_SHARING": scenario, "TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_TOAST_HOLD": "8"]
        if let invite { environment["TRANSCRIBE_SHARE_INVITE"] = invite }
        if fetchFails { environment["TRANSCRIBE_SHARING_FETCH_FAILS"] = "1" }
        environment.merge(extra) { _, new in new }
        return UITestApp.launch(seed: seed, route: route, extraEnvironment: environment)
    }

    /// Home's rows whose summary starts "From <sender>, ", among the first `limit`.
    @MainActor private func rows(_ app: XCUIApplication, from sender: String, limit: Int = 12) -> [Int] {
        // The timeline is lazy: a row below the screen exists only once scrolled to, so walk down, then back up.
        var found: [Int] = []
        for i in 0..<limit {
            let status = app.element(AX.Home.rowStatus(i))
            if !status.exists { app.swipeUp(velocity: .slow) }
            guard status.exists else { break }
            if status.label.hasPrefix("From \(sender), ") { found.append(i) }
        }
        scrollHomeToTop(app)
        return found
    }

    /// Waits until home shows exactly `count` rows: each of them is reached (scrolling, the list is lazy) and none
    /// after the last.
    @MainActor private func expectHomeRows(_ app: XCUIApplication, _ count: Int, timeout: TimeInterval = 30,
                                           file: StaticString = #filePath, line: UInt = #line) {
        if count > 0 {
            app.waitFor(AX.Home.row(0), timeout: timeout, file: file, line: line)
            for i in 0..<count {
                let row = app.element(AX.Home.row(i))
                var swipes = 0
                while !(row.exists && row.isHittable) && swipes < 8 { app.swipeUp(velocity: .slow); swipes += 1 }
                XCTAssertTrue(row.exists, "Home shows row \(i)", file: file, line: line)
            }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertFalse(app.element(AX.Home.row(count)).waitForExistence(timeout: 2),
                       "Home shows \(count) rows, not more", file: file, line: line)
        scrollHomeToTop(app)
    }

    @MainActor private func scrollHomeToTop(_ app: XCUIApplication) {
        for _ in 0..<4 where !(app.element(AX.Home.row(0)).exists && app.element(AX.Home.row(0)).isHittable) {
            app.swipeDown(velocity: .fast)
        }
    }

    /// The People tab's "Shared with you" row `i` reads `name` with its count ("Sam, 4 recordings").
    @MainActor private func expectSender(_ app: XCUIApplication, _ i: Int, _ name: String, _ count: String,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let row = app.scrollTo(AX.People.sharedWithYou(i), file: file, line: line)
        Wait.value(row, equals: name, file: file, line: line)
        Wait.label(row, equals: "\(name), \(count)", file: file, line: line)
    }

    /// Opens home's row `i`, a shared copy, and waits for its transcript.
    @MainActor private func openSharedRow(_ app: XCUIApplication, _ i: Int, file: StaticString = #filePath,
                                          line: UInt = #line) {
        app.waitFor(AX.Home.rowStatus(i), file: file, line: line).press()
        app.waitFor(AX.SharedTranscript.title, file: file, line: line)
    }

    /// Home lists the five copies under All, each a shared row from its sender, with A's title; opening A names its
    /// sender; People lists Priya and Sam under "Shared with you", by name, with their counts. (The old test's entry
    /// row and sender sections.)
    @MainActor func testSharedCopiesShowOnHomeFromTheirSenders() {
        let app = launch("recipient")
        app.portBWaitForHome()
        expectHomeRows(app, 5)
        for i in 0..<5 { Wait.value(app.element(AX.Home.row(i)), equals: "shared") }
        XCTAssertEqual(rows(app, from: "Sam").count, 4, "Sam's four copies")
        XCTAssertEqual(rows(app, from: "Priya").count, 1, "Priya's one copy")
        guard let a = app.portBRow(titled: "Planning the site visit") else { return XCTFail("No row for A") }
        guard let budget = app.portBRow(titled: "Budget review") else { return XCTFail("No row for Budget review") }
        Wait.label(app.element(AX.Home.rowStatus(a)), contains: "From Sam, Planning the site visit")
        Wait.label(app.element(AX.Home.rowStatus(budget)), contains: "From Priya, Budget review")

        // Opening A: its screen names the sender; back is home.
        openSharedRow(app, a)
        Wait.label(app.element(AX.SharedTranscript.title), equals: "Planning the site visit")
        Wait.label(app.element(AX.SharedTranscript.from), contains: "From Sam · ")
        app.goBack()
        app.waitFor(AX.Home.screen)

        app.portBOpenPeople()
        app.waitFor(AX.People.sharedWithYouHeading)
        expectSender(app, 0, "Priya", "1 recording")
        expectSender(app, 1, "Sam", "4 recordings")
        XCTAssertFalse(app.element(AX.People.sharedWithYou(2)).exists)
    }

    /// People → Shared with you → Sam (2026-12-17, Liam: "just their recordings … in the search screen with the filter
    /// applied"; `search-tab.md` "Shared by one sender"): the Search tab opens with Sam's chip alone ("Shared by, Sam",
    /// Person reading "Sam") and lists Sam's four copies, never Priya's; taking the chip off brings back the offers.
    @MainActor func testASenderInPeopleOpensSearchWithOnlyTheirCopies() {
        let app = launch("recipient")
        app.portBWaitForHome()
        app.portBOpenPeople()
        app.waitFor(AX.People.sharedWithYouHeading)
        expectSender(app, 1, "Sam", "4 recordings")
        app.element(AX.People.sharedWithYou(1)).press()

        app.waitFor(AX.Search.tab, timeout: 10)
        let chip = app.waitFor(AX.Search.chip(0))
        Wait.label(chip, equals: "Shared by, Sam")
        XCTAssertFalse(app.element(AX.Search.chip(1)).exists, "The sender's chip is the only one")
        Wait.value(app.waitFor(AX.Search.kindButton("person")), equals: "Sam")
        app.waitFor(AX.Search.results, timeout: 10)
        // The results are lazy: each row is scrolled to before it is read.
        for i in 0..<4 {
            Wait.value(app.scrollTo(AX.Search.result(i)), equals: "shared")
            Wait.label(app.waitFor(AX.Search.resultSender(i)), contains: "From Sam")
        }
        XCTAssertFalse(app.element(AX.Search.result(4)).waitForExistence(timeout: 2), "Only Sam's four copies")
        for _ in 0..<3 { app.swipeDown(velocity: .fast) }

        chip.press()
        app.waitFor(AX.Search.offers)
        app.waitForGone(AX.Search.chip(0))

        // Back on People, Priya: Search starts over with Priya's chip alone and her one copy.
        app.portBOpenPeople()
        expectSender(app, 0, "Priya", "1 recording")
        app.element(AX.People.sharedWithYou(0)).press()
        Wait.label(app.waitFor(AX.Search.chip(0), timeout: 10), equals: "Shared by, Priya")
        app.waitFor(AX.Search.result(0), timeout: 10)
        XCTAssertFalse(app.element(AX.Search.result(1)).waitForExistence(timeout: 2), "Only Priya's one copy")
        Wait.label(app.waitFor(AX.Search.resultSender(0)), contains: "From Priya")
    }

    /// A copy shows as unseen until it is opened, and A's row reads Sam's overview; opening A marks it seen while the
    /// others stay unseen, and opening every copy leaves none unseen.
    @MainActor func testSharedRowsAreUnseenUntilOpened() {
        let app = launch("recipient")
        app.portBWaitForHome()
        expectHomeRows(app, 5)
        guard let a = app.portBRow(titled: "Planning the site visit") else { return XCTFail("No row for A") }
        for i in 0..<5 { app.waitFor(AX.Home.rowUnseen(i)) }
        Wait.label(app.waitFor(AX.Home.rowPreview(a)),
                   equals: "Summary: Sam and Karan planned the site visit for next week.")

        openSharedRow(app, a)
        app.goBack()
        app.waitFor(AX.Home.screen)
        app.waitForGone(AX.Home.rowUnseen(a))
        for i in 0..<5 where i != a { app.waitFor(AX.Home.rowUnseen(i)) }

        // Opening the other four too: none is unseen.
        for i in 0..<5 where i != a {
            openSharedRow(app, i)
            app.goBack()
            app.waitFor(AX.Home.screen)
            app.waitForGone(AX.Home.rowUnseen(i))
        }
        for i in 0..<5 { XCTAssertFalse(app.element(AX.Home.rowUnseen(i)).exists, "Row \(i) is seen") }
    }

    /// A tag filters to the user's own recordings: Search's Work pill finds A and B of this account's own library and
    /// none of the shared copies, which have no tags. (The old test hid the Library's entry row with a tag chosen and
    /// while searching; shared copies now show in Search's results like any recording, contracts decision 4.)
    @MainActor func testATagLeavesSharedCopiesOut() {
        let app = launch("recipient", seed: "library")
        app.portBWaitForHome()
        expectHomeRows(app, 8)    // A, B and C of the user's own, and the five copies
        app.portBOpenSearch()
        app.portBSearchTag("Work")
        app.assertCount(2, of: AX.Search.result)
        for i in 0..<2 { Wait.value(app.element(AX.Search.result(i)), equals: "recording") }
    }

    /// `shared:<n>` opens the n-th copy counted by sender name, then newest first (Priya's first, then Sam's), marking
    /// it seen; back is home. An index past the end lands on home.
    @MainActor func testSharedItemRoute() {
        let app = launch("recipient", route: "shared:1")
        Wait.label(app.waitFor(AX.SharedTranscript.title, timeout: 30), equals: "Planning the site visit")
        Wait.label(app.element(AX.SharedTranscript.from), contains: "From Sam · ")
        app.goBack()
        app.waitFor(AX.Home.screen)
        expectHomeRows(app, 5)
        guard let a = app.portBRow(titled: "Planning the site visit"),
              let budget = app.portBRow(titled: "Budget review") else { return XCTFail("No rows for A and Budget review") }
        XCTAssertFalse(app.element(AX.Home.rowUnseen(a)).exists, "A was opened, so it is seen")
        app.waitFor(AX.Home.rowUnseen(budget))
        app.terminate()

        let past = launch("recipient", route: "shared:9")
        past.portBWaitForHome()
        XCTAssertFalse(past.element(AX.SharedTranscript.screen).exists, "no item 9: home, not a copy")
    }

    /// Settings → Sharing → Paste Invite Link…: text with no link is refused in the sheet; Sam's link asks first
    /// ("Accept shared recordings?" in the sheet; Return never accepts), then Accept closes the sheet and says where
    /// the recordings are; Sam's three copies are then on home, and Sam under "Shared with you".
    @MainActor func testPasteInviteLink() {
        let app = launch("recipientInvited", route: "settings:sharing")
        app.waitFor(AX.Sharing.section, timeout: 20)
        XCTAssertFalse(app.element(AX.Sharing.sender(0)).exists, "nobody shares with this account yet")
        app.scrollTo(AX.Sharing.pasteLink).press()

        let field = app.waitFor(AX.Sharing.pasteField)
        app.waitFor(AX.Sharing.pasteButton)
        Wait.enabled(app.element(AX.Sharing.pasteContinue), false)
        field.press()
        field.typeText("see you at 3")
        Wait.enabled(app.element(AX.Sharing.pasteContinue), true)
        app.element(AX.Sharing.pasteContinue).press()
        Wait.label(app.waitFor(AX.Sharing.pasteError), contains: "That isn't a Transcribe invitation link.")
        app.waitFor(AX.Sharing.pasteSheet)

        field.press()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        field.typeText("Join me: https://www.icloud.com/share/0fake000001.")
        // Return in the field adds a line; it never accepts.
        field.typeText("\n")
        XCTAssertFalse(app.element(AX.Sharing.acceptSheet).exists, "Return never accepts")
        // Continue reads the link, then the sheet asks first, as for an invitation from the system (final review):
        // nothing is shared before Accept.
        app.element(AX.Sharing.pasteContinue).press()
        app.waitFor(AX.Sharing.acceptSheet, timeout: 20)
        Wait.label(app.element(AX.Sharing.acceptMessage), contains: "invited you to see recordings they share from Transcribe.")
        Wait.label(app.element(AX.Sharing.acceptMessage), contains: "on every device signed in to your Apple Account")
        XCTAssertFalse(app.element(AX.Sharing.acceptedToast).exists, "nothing is accepted before Accept")
        app.element(AX.Sharing.acceptButton).press()
        app.waitForGone(AX.Sharing.acceptSheet, timeout: 20)
        Wait.label(app.waitFor(AX.Sharing.acceptedToast, timeout: 10),
                   contains: "Sam's recordings now show in Recordings.")

        app.portBOpenRecordings()
        expectHomeRows(app, 3)
        XCTAssertEqual(rows(app, from: "Sam").count, 3, "Sam's three copies are on home")
        app.portBOpenPeople()
        expectSender(app, 0, "Sam", "3 recordings")
    }

    /// An invitation waiting at launch asks first, naming Sam; nothing is shared before Accept. Accept fetches Sam's
    /// copies, closes the sheet and says where they are; home then has Sam's three copies.
    @MainActor func testAcceptSheetFromAnInvitation() {
        let app = launch("recipientInvited", invite: "pending")
        app.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        XCTAssertTrue(app.staticTexts["Accept shared recordings?"].exists)
        Wait.label(app.element(AX.Sharing.acceptMessage),
                   contains: "Sam invited you to see recordings they share from Transcribe.")
        Wait.label(app.element(AX.Sharing.acceptMessage), contains: "and stay until Sam stops sharing.")
        XCTAssertFalse(app.element(AX.Home.row(0)).exists, "nothing is shared before Accept")

        app.element(AX.Sharing.acceptButton).press()
        app.waitForGone(AX.Sharing.acceptSheet, timeout: 20)
        Wait.label(app.waitFor(AX.Sharing.acceptedToast, timeout: 10),
                   contains: "Sam's recordings now show in Recordings.")
        app.portBOpenRecordings()
        expectHomeRows(app, 3)
        XCTAssertEqual(rows(app, from: "Sam").count, 3, "Sam's three copies are on home")
        app.portBOpenPeople()
        expectSender(app, 0, "Sam", "3 recordings")
    }

    /// An accept whose fetch fails (offline once, `TRANSCRIBE_SHARING_FETCH_FAILS`) still says where the recordings
    /// will be, and stays on home with no copy yet; the backoff's fetch then brings Sam's copies to home, opening
    /// nothing by itself (M24 review).
    @MainActor func testAnAcceptWithNoSenderYetStaysOnTheLibrary() {
        let app = launch("recipientInvited", invite: "pending", fetchFails: true)
        app.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        app.element(AX.Sharing.acceptButton).press()
        app.waitForGone(AX.Sharing.acceptSheet, timeout: 20)
        Wait.label(app.waitFor(AX.Sharing.acceptedToast, timeout: 10),
                   contains: "Sam's recordings now show in Recordings.")
        XCTAssertTrue(app.element(AX.Home.screen).exists, "no sender yet: home stays")
        let first = app.waitFor(AX.Home.rowStatus(0), timeout: 20)
        Wait.label(first, contains: "From Sam, ", timeout: 10)
        XCTAssertTrue(app.element(AX.Home.screen).exists, "the sender's arrival opens nothing by itself")
        XCTAssertFalse(app.element(AX.SharedTranscript.screen).exists, "the sender's arrival opens nothing by itself")
        expectHomeRows(app, 3)
    }

    /// The account's own share is refused up front, under "Couldn't accept" with its own words and only Done (no
    /// Accept, no invitation wording), and Done closes it with nothing shared. An invitation that has ended says so
    /// up front too (iPhone check, 2026-12-05).
    @MainActor func testOwnShareIsRefused() {
        let app = launch("recipientInvited", invite: "ownShare")
        app.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        XCTAssertTrue(app.staticTexts["Couldn't accept"].waitForExistence(timeout: 5), "the title says it is refused")
        Wait.label(app.waitFor(AX.Sharing.acceptError, timeout: 15), contains: "This is your own share.")
        XCTAssertFalse(app.element(AX.Sharing.acceptButton).exists, "nothing to accept")
        XCTAssertFalse(app.element(AX.Sharing.acceptMessage).exists, "no invitation wording")
        app.waitFor(AX.Sharing.acceptClose).press()
        app.waitForGone(AX.Sharing.acceptSheet)
        app.portBWaitForHome()
        XCTAssertFalse(app.element(AX.Home.row(0)).waitForExistence(timeout: 3), "nothing was accepted")
        app.terminate()

        let ended = launch("recipientInvited", invite: "ended")
        ended.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        Wait.label(ended.waitFor(AX.Sharing.acceptError, timeout: 15),
                   contains: "This invitation has ended, or it's for another Apple Account.")
        XCTAssertFalse(ended.element(AX.Sharing.acceptButton).exists, "nothing to accept")
        ended.waitFor(AX.Sharing.acceptClose)
    }

    /// Stop Receiving from Sam (a Sam row's menu) asks with the device's own words, then Sam's copies go and the
    /// notice is the user's own ("You stopped receiving…"), never the withdrawal wording ("Sam stopped sharing with
    /// you.").
    @MainActor func testStopReceivingRemovesTheSenderWithItsOwnWording() {
        let app = launch("recipient")
        app.portBWaitForHome()
        expectHomeRows(app, 5)
        guard let sam = rows(app, from: "Sam").first else { return XCTFail("No row from Sam") }

        app.portBRowMenu(sam, choose: AX.Home.RowMenu.stopReceiving, title: "Stop Receiving from Sam…")
        // An identifier query is limited to 128 characters: the dialog's text is matched by its label.
        // The question is the dialog's title, the rest its message.
        let question = "Stop receiving recordings from Sam?"
        let detail = "They're removed from this iPhone and your other devices, with any summaries you made of them."
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", question)).firstMatch
            .waitForExistence(timeout: 5), "the dialog's title names Sam")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", detail)).firstMatch
            .waitForExistence(timeout: 5), "its message names this iPhone")
        app.waitFor(AX.Home.leaveConfirm).press()

        Wait.label(app.waitFor(AX.SharedWithMe.removedToast, timeout: 15),
                   contains: "You stopped receiving recordings from Sam.")
        XCTAssertFalse(app.staticTexts["Sam stopped sharing with you."].exists, "the user's own leave is no withdrawal")
        expectHomeRows(app, 1)
        Wait.label(app.element(AX.Home.rowStatus(0)), contains: "From Priya, Budget review")
        app.portBOpenPeople()
        expectSender(app, 0, "Priya", "1 recording")
        XCTAssertFalse(app.element(AX.People.sharedWithYou(1)).exists, "Sam is gone from Shared with you")
    }

    // MARK: The shared transcript (M25)

    /// Launches on copy `n` (`shared:<n>`: 0 Priya's "Budget review", Sam's 1 A, 2 B, 3 C, 4 D) and waits for its
    /// transcript. (The old tests opened Shared with me's card `n`, in the same order.)
    @MainActor private func launchOn(_ scenario: String, copy n: Int, extra: [String: String] = [:]) -> XCUIApplication {
        let app = launch(scenario, route: "shared:\(n)", extra: extra)
        app.waitFor(AX.SharedTranscript.title, timeout: 30)
        return app
    }
    /// C is shared at the summary level and Sam has made no summary yet: the level note, "Summary pending…", and no
    /// Summarise (whatever this device can do), no turns and no Copy.
    @MainActor func testSummaryOnlyShowsPendingAndNoSummarise() {
        let app = launchOn("recipient", copy: 3)
        Wait.label(app.waitFor(AX.SharedTranscript.levelNote), equals: "Sam shared the summary only.")
        let note = app.waitFor(AX.SharedTranscript.summariseNote)
        Wait.label(note, equals: "Summary pending. It appears here when Sam's devices make it.")
        Wait.value(note, equals: "pending")
        app.waitFor(AX.SharedTranscript.summaryChecked)   // Summarise would show by now
        XCTAssertFalse(app.element(AX.SharedTranscript.summarise).exists, "a summary-only copy is never summarised here")
        XCTAssertFalse(app.element(AX.Transcript.turn(0)).exists, "no transcript at the summary level")
        XCTAssertFalse(app.element(AX.Transcript.copyButton).exists, "nothing to copy")
        XCTAssertFalse(app.element(AX.Transcript.Summary.chat).exists, "no chat without a transcript")
        app.element(AX.SharedTranscript.moreButton).press()
        app.waitFor(AX.SharedTranscript.Menu.leave)
        XCTAssertFalse(app.element(AX.SharedTranscript.Menu.find).exists)
        XCTAssertFalse(app.element(AX.SharedTranscript.Menu.summariseAgain).exists)
        XCTAssertFalse(app.element(AX.SharedTranscript.Menu.chat).exists, "no chat at the summary level")
    }

    /// A (transcript, with Sam's summary) is read-only: no title field, tags, ask row, sharing line, Delete or Share
    /// audio; the speaker chips are not buttons; a turn's menu copies but never changes the speaker. Sam's summary shows
    /// alone ("Summary from Sam") and Summarise is not offered (Sam made one).
    @MainActor func testSharedTranscriptIsReadOnly() {
        let app = launchOn("recipient", copy: 1)
        Wait.label(app.element(AX.SharedTranscript.title), equals: "Planning the site visit")
        Wait.label(app.waitFor(AX.SharedTranscript.summarySender),
                   equals: "Sam and Karan planned the site visit for next week.")
        XCTAssertTrue(app.staticTexts["Summary from Sam"].exists)
        app.waitFor(AX.SharedTranscript.summaryChecked)   // Summarise would show by now
        XCTAssertFalse(app.element(AX.SharedTranscript.summarise).exists, "Sam made a summary")
        app.waitFor(AX.Transcript.turn(0))
        let chip = app.waitFor(AX.Transcript.speaker(1))
        XCTAssertFalse(chip.elementType == .button, "a chip on a shared transcript is not a button")
        XCTAssertFalse(app.buttons[AX.Transcript.speaker(1)].exists)
        XCTAssertFalse(app.buttons[AX.Transcript.turnChip(0)].exists, "a turn's name is plain text")
        for gone in [AX.Transcript.titleField, AX.Transcript.tags, AX.Transcript.addTag, AX.Transcript.askBanner,
                     AX.Transcript.sharedLine, AX.Transcript.moreButton] {
            XCTAssertFalse(app.element(gone).exists, "\(gone) is not on a shared transcript")
        }

        app.element(AX.SharedTranscript.moreButton).press()
        app.waitFor(AX.SharedTranscript.Menu.find)
        app.waitFor(AX.SharedTranscript.Menu.leave)
        app.waitFor(AX.SharedTranscript.Menu.chat)   // a transcript-level copy with the on-device (fake) provider
        for gone in [AX.Transcript.Menu.delete, AX.Transcript.Menu.shareAudio, AX.Transcript.Menu.rename,
                     AX.Transcript.Menu.tags, AX.SharedTranscript.Menu.summariseAgain] {
            XCTAssertFalse(app.element(gone).exists, "\(gone) is not offered")
        }
        app.element(AX.SharedTranscript.Menu.find).press()
        app.waitFor(AX.Transcript.searchField)
        app.element(AX.Transcript.searchClose).press()

        // The turn's menu: Copy turn, never Change speaker.
        app.waitFor(AX.Transcript.turnText(0)).press(forDuration: 1.0)
        let copyTurn = app.element(AX.Transcript.TurnMenu.copy(0))
        XCTAssertTrue(copyTurn.waitForExistence(timeout: 5), "Copy turn is offered")
        XCTAssertFalse(app.element(AX.Transcript.TurnMenu.changeSpeaker(0)).exists, "no Change speaker")
        copyTurn.press()
        Wait.label(app.waitFor(AX.Transcript.copiedToast), contains: "Copied")
    }

    /// B has a transcript and no summary from Sam: Summarise makes this account's own on this device, with automatic
    /// summaries off (`TRANSCRIBE_SUMMARIES=off`: the switch does not matter); then it shows as "Your summary" and ⋯
    /// offers Summarise Again.
    @MainActor func testSummariseMakesYourOwn() {
        let app = launchOn("recipient", copy: 2)
        let note = app.waitFor(AX.SharedTranscript.summariseNote)
        Wait.label(note, equals: "Sam hasn't made a summary of this recording.")
        app.waitFor(AX.SharedTranscript.summarise).press()
        let own = app.waitFor(AX.SharedTranscript.summaryOwn, timeout: 30)
        XCTAssertFalse(own.label.isEmpty)
        XCTAssertTrue(app.staticTexts["Your summary"].exists)
        app.waitForGone(AX.SharedTranscript.summarise)
        app.element(AX.SharedTranscript.moreButton).press()
        app.waitFor(AX.SharedTranscript.Menu.summariseAgain)
    }

    /// B in `recipientBoth`: this account's own summary first and open, Sam's later one collapsed under "Sam's
    /// summary" below it, opening on a tap; Sam's never replaces the own one.
    @MainActor func testBothSummariesShowYoursFirst() {
        let app = launchOn("recipientBoth", copy: 2)
        let own = app.waitFor(AX.SharedTranscript.summaryOwn)
        Wait.label(own, equals: "My own overview of the budget talk.")
        let toggle = app.waitFor(AX.SharedTranscript.summarySenderToggle)
        Wait.label(toggle, equals: "Sam's summary")
        XCTAssertFalse(app.element(AX.SharedTranscript.summarySender).exists, "Sam's is collapsed under yours")
        XCTAssertLessThan(own.frame.minY, toggle.frame.minY, "yours first")
        toggle.press()
        let sams = app.waitFor(AX.SharedTranscript.summarySender)
        Wait.label(sams, equals: "Sam's overview of the budget talk.")
        XCTAssertLessThan(own.frame.minY, sams.frame.minY)
        XCTAssertTrue(app.element(AX.SharedTranscript.summaryOwn).exists, "Sam's later summary never replaces yours")
    }

    /// D's audio is in iCloud and the phone is on mobile data: the banner says it downloads on Wi-Fi, Download Now
    /// takes it on any network, and the player replaces the banner.
    @MainActor func testAudioDownloadNowOnCellular() {
        let app = launchOn("recipient", copy: 4, extra: ["TRANSCRIBE_NETWORK": "cellular"])
        let banner = app.waitFor(AX.Transcript.audioElsewhere)
        Wait.label(banner, contains: "Audio is in iCloud (")
        Wait.label(banner, contains: "It downloads on Wi-Fi.")
        XCTAssertFalse(app.element(AX.Player.playButton).exists, "no player before the audio is here")
        let action = app.waitFor(AX.Transcript.audioBannerAction)
        Wait.label(action, equals: "Download Now")
        action.press()
        app.waitFor(AX.Player.playButton, timeout: 20)
        app.waitForGone(AX.Transcript.audioElsewhere)

        // Even at the audio level, with the audio here, the copy's audio is never shared on.
        app.element(AX.SharedTranscript.moreButton).press()
        app.waitFor(AX.SharedTranscript.Menu.leave)
        XCTAssertFalse(app.element(AX.Transcript.Menu.shareAudio).exists, "no Share audio in ⋯")
        app.element(AX.SharedTranscript.Menu.find).press()   // closes the menu
        app.waitFor(AX.Transcript.searchClose).press()
        app.waitFor(AX.Transcript.copyButton).press(forDuration: 1.0)   // a tap copies; holding opens the menu
        app.waitFor(AX.Transcript.Menu.shareText)
        XCTAssertFalse(app.element(AX.Transcript.Menu.shareAudio).exists, "no Share audio in Copy")
    }

    /// D open and playing when both senders stop sharing (`TRANSCRIBE_SHARING_WITHDRAW_WHEN=playing`: a second after
    /// playback starts, never racing the test's own steps, so the notice itself shows that D was playing): the screen
    /// closes, the root says the recordings are no longer shared (worded so a leave from another of the user's devices
    /// reads right), and the player lets the deleted file go ("unloaded": the coordinator's file delete, not the
    /// screen's pause when it closes, which leaves it "stopped"). Nothing waits on the playing state itself: the
    /// withdrawal can land within a second of it, while the test still waits for the app to settle.
    @MainActor func testWithdrawnWhileOpenPopsWithNoticeAndStopsAudio() {
        let app = launchOn("recipient", copy: 4, extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "playing"])
        app.waitFor(AX.Player.playButton, timeout: 20).press()   // on Wi-Fi it downloads by itself
        Wait.label(app.waitFor(AX.SharedWithMe.removedToast, timeout: 30),
                   equals: "Recordings from Sam and Priya are no longer shared with you.")   // both senders, both named
        app.waitForGone(AX.SharedTranscript.screen)
        XCTAssertFalse(app.element(AX.Player.playButton).exists, "the player went with the copy")
        Wait.value(app.element(AX.Player.state), equals: "unloaded")
        XCTAssertFalse(app.staticTexts["Sam stopped sharing with you."].exists)
        // Home, with no copy left (the user's own library is empty).
        app.waitFor(AX.Home.screen)
        app.waitForGone(AX.Home.row(0))
    }

    /// Sam un-shares only D while it is open and playing (`TRANSCRIBE_SHARING_WITHDRAW_ONE`): the screen closes, the
    /// root names the recording ("Sam stopped sharing “…”."), the player lets the file go, and Sam's other copies stay.
    @MainActor func testOneCopyWithdrawnWhileOpenNamesIt() {
        let app = launchOn("recipient", copy: 4,
                           extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "playing", "TRANSCRIBE_SHARING_WITHDRAW_ONE": "1"])
        let title = app.element(AX.SharedTranscript.title).label
        XCTAssertFalse(title.isEmpty)
        app.waitFor(AX.Player.playButton, timeout: 20).press()   // the withdrawal follows a second after it plays
        Wait.label(app.waitFor(AX.SharedWithMe.removedToast, timeout: 30), equals: "Sam stopped sharing “\(title)”.")
        app.waitForGone(AX.SharedTranscript.screen)
        Wait.value(app.element(AX.Player.state), equals: "unloaded")
        // Back on home: Priya's copy and Sam's other three stay.
        app.waitFor(AX.Home.screen)
        expectHomeRows(app, 4)
        XCTAssertEqual(rows(app, from: "Sam").count, 3, "Sam's other copies stay")
        XCTAssertNil(app.portBRow(titled: title, limit: 4), "D is gone from home")
        app.portBOpenPeople()
        expectSender(app, 1, "Sam", "3 recordings")
    }

    /// A open with its chat when Sam lowers it to the summary level (`TRANSCRIBE_SHARING_WITHDRAW_WHEN=chat` with
    /// `TRANSCRIBE_SHARING_LOWER_ONE`: a second after the chat is made): the chat closes and is dropped with the
    /// transcript lines it held (the probe reads `noChat closed`), A stays on screen with Sam's summary and the level
    /// note, nothing is announced, and neither the summary nor ⋯ offers chat any more.
    @MainActor func testChatGoesWhenTheCopyIsLoweredWhileOpen() {
        let app = launchOn("recipient", copy: 1,
                           extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "chat", "TRANSCRIBE_SHARING_LOWER_ONE": "1"])
        app.waitFor(AX.Transcript.turn(0))
        app.element(AX.SharedTranscript.moreButton).press()
        app.waitFor(AX.SharedTranscript.Menu.chat).press()
        app.waitFor(AX.Chat.panel, timeout: 15)
        app.waitForGone(AX.Chat.panel, timeout: 30)
        Wait.label(app.waitFor(AX.SharedTranscript.levelNote, timeout: 20), equals: "Sam shared the summary only.")
        Wait.value(app.waitFor(AX.SharedTranscript.chatProbe), equals: "noChat closed")
        XCTAssertTrue(app.element(AX.SharedTranscript.screen).exists, "A stays, at the summary level")
        Wait.label(app.waitFor(AX.SharedTranscript.summarySender),
                   equals: "Sam and Karan planned the site visit for next week.")
        XCTAssertFalse(app.element(AX.Transcript.turn(0)).exists, "no transcript at the summary level")
        XCTAssertFalse(app.element(AX.Transcript.Summary.chat).exists, "no chat without a transcript")
        XCTAssertFalse(app.element(AX.SharedWithMe.removedToast).exists, "a lowered copy is no withdrawal")
        app.element(AX.SharedTranscript.moreButton).press()
        app.waitFor(AX.SharedTranscript.Menu.leave)
        XCTAssertFalse(app.element(AX.SharedTranscript.Menu.chat).exists, "no chat at the summary level")
    }

    /// A withdrawal of copies the user is not looking at (here from home) removes them quietly: no notice.
    /// `TRANSCRIBE_SHARING_WITHDRAW_WHEN=listed` withdraws 20 s after the list shows a sender with copies, so the copies
    /// are always there first, however slow the launch (a fixed time after launch raced the first fetch). Home sets
    /// the hook's count of senders shown (`SharingTestStates.entrySenders`).
    @MainActor func testWithdrawalOffScreenSaysNothing() {
        let app = launch("recipient", extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "listed"])
        app.portBWaitForHome()
        expectHomeRows(app, 5)
        XCTAssertEqual(rows(app, from: "Sam").count, 4)
        XCTAssertEqual(rows(app, from: "Priya").count, 1)
        app.waitForGone(AX.Home.row(0), timeout: 60)
        XCTAssertFalse(app.element(AX.SharedWithMe.removedToast).waitForExistence(timeout: 3),
                       "no notice for copies that were not on screen")
    }
}
