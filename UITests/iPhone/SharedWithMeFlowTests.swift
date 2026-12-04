import XCTest

/// What others share with this account, on the iPhone (`sharing-ui.md` "Recipient screens"), over the fake iCloud's
/// sharing scenarios (`TRANSCRIBE_SHARING`; never CloudKit), with an empty library of the user's own.
/// - `recipient`: Sam shares A ("Planning the site visit", transcript, with Sam's summary), B (transcript, no summary)
///   and C (summary only); Priya shares "Budget review" (transcript). Both accepted before. The lists are by sender
///   name, so cards are 0 Priya's "Budget review", then Sam's 1 A, 2 B, 3 C (newest first).
/// - `recipientInvited`: Sam's share of the same three, invited and not accepted; `TRANSCRIBE_SHARE_INVITE` leaves an
///   invitation waiting, as the scene delegate would (`pending` from Sam, `ownShare`, `ended`).
/// M25 adds the shared transcript's own cases to this class.
final class SharedWithMeFlowTests: FlowTestCase {
    @MainActor private func launch(_ scenario: String, invite: String? = nil, route: String? = nil,
                                   seed: String = "empty", fetchFails: Bool = false) -> XCUIApplication {
        var environment = ["TRANSCRIBE_SHARING": scenario, "TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_TOAST_HOLD": "8"]
        if let invite { environment["TRANSCRIBE_SHARE_INVITE"] = invite }
        if fetchFails { environment["TRANSCRIBE_SHARING_FETCH_FAILS"] = "1" }
        return UITestApp.launch(seed: seed, route: route, extraEnvironment: environment)
    }

    /// The Library's entry row ("From Priya and Sam", unseen), then a section per sender by name with each copy's
    /// title, preview and level; opening one marks it seen, while the entry stays unseen for the others.
    @MainActor func testEntryRowAndSenderSections() {
        let app = launch("recipient")
        let entry = app.waitFor(AX.SharedWithMe.entry, timeout: 30)
        Wait.label(entry, contains: "Shared with me")
        Wait.label(entry, contains: "From Priya and Sam", timeout: 20)
        Wait.value(entry, equals: "unseen")
        entry.press()

        app.waitFor(AX.SharedWithMe.screen)
        XCTAssertTrue(app.navigationBars["Shared with me"].waitForExistence(timeout: 5))
        Wait.label(app.waitFor(AX.SharedWithMe.sender(0)), equals: "Priya")
        Wait.label(app.waitFor(AX.SharedWithMe.sender(1)), equals: "Sam")
        app.assertCount(4, of: AX.SharedWithMe.card)
        Wait.label(app.element(AX.SharedWithMe.cardStatus(0)), contains: "Budget review")
        Wait.label(app.element(AX.SharedWithMe.cardLevel(0)), equals: "Transcript")
        let a = app.element(AX.SharedWithMe.cardStatus(1))
        Wait.label(a, contains: "Planning the site visit")
        Wait.label(a, contains: "Sam and Karan planned the site visit for next week.")
        Wait.value(a, equals: "new")
        Wait.label(app.element(AX.SharedWithMe.cardLevel(1)), equals: "Transcript")
        Wait.label(app.element(AX.SharedWithMe.cardLevel(3)), equals: "Summary")
        Wait.label(app.element(AX.SharedWithMe.cardStatus(3)), contains: "Sam shared the summary only.")

        // Opening A: its screen names the sender, and A is seen when the list shows again.
        app.element(AX.SharedWithMe.card(1)).press()
        Wait.label(app.waitFor(AX.SharedTranscript.title), equals: "Planning the site visit")
        Wait.label(app.element(AX.SharedTranscript.from), contains: "From Sam · ")
        app.goBack()
        Wait.value(app.waitFor(AX.SharedWithMe.cardStatus(1)), equals: "seen")
        Wait.value(app.element(AX.SharedWithMe.cardStatus(2)), equals: "new")
        app.goBack()
        Wait.value(app.waitFor(AX.SharedWithMe.entry), equals: "unseen", timeout: 10)

        // Opening the other three too: the entry row's dot goes once every item is seen.
        app.waitFor(AX.SharedWithMe.entry).press()
        for i in [0, 2, 3] {
            app.waitFor(AX.SharedWithMe.card(i)).press()
            app.waitFor(AX.SharedTranscript.title)
            app.goBack()
            Wait.value(app.waitFor(AX.SharedWithMe.cardStatus(i)), equals: "seen")
        }
        app.goBack()
        Wait.value(app.waitFor(AX.SharedWithMe.entry), equals: "seen", timeout: 10)
    }

    /// The entry row is not shown with a tag chosen or while searching (`sharing-ui.md` "Lists"), and comes back
    /// with All. The user's own library here has tags (the `library` seed).
    @MainActor func testEntryRowHiddenWithATagOrWhileSearching() {
        let app = launch("recipient", seed: "library")
        app.waitFor(AX.SharedWithMe.entry, timeout: 30)
        app.selectTagFilter(named: "Work")
        app.waitForGone(AX.SharedWithMe.entry)
        app.pressFilterChip(AX.Library.filter("all"))
        app.waitFor(AX.SharedWithMe.entry)
        app.element(AX.Library.searchButton).press()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5), "The search field should appear")
        app.waitForGone(AX.SharedWithMe.entry)
    }

    /// `shared:<n>` opens the n-th item counted across the lists as they show (Priya's first, then Sam's newest
    /// first), marking it seen; an index past the end lands on Shared with me.
    @MainActor func testSharedItemRoute() {
        let app = launch("recipient", route: "shared:1")
        Wait.label(app.waitFor(AX.SharedTranscript.title, timeout: 30), equals: "Planning the site visit")
        Wait.label(app.element(AX.SharedTranscript.from), contains: "From Sam · ")
        app.goBack()
        Wait.value(app.waitFor(AX.SharedWithMe.cardStatus(1)), equals: "seen")
        Wait.value(app.element(AX.SharedWithMe.cardStatus(0)), equals: "new")
        app.terminate()

        let past = launch("recipient", route: "shared:9")
        past.waitFor(AX.SharedWithMe.screen, timeout: 30)
        XCTAssertFalse(past.element(AX.SharedTranscript.screen).exists, "no item 9: the list, not a copy")
    }

    /// Settings → Sharing → Paste Invite Link…: text with no link is refused in the sheet; Sam's link accepts, closes
    /// the sheet, says where the recordings are and opens Shared with me at Sam.
    @MainActor func testPasteInviteLink() {
        let app = launch("recipientInvited", route: "settings:sharing")
        app.waitFor(AX.Sharing.section, timeout: 20)
        XCTAssertFalse(app.element(AX.Sharing.sender(0)).exists, "nobody shares with this account yet")
        app.scrollTo(AX.Sharing.pasteLink).press()

        let field = app.waitFor(AX.Sharing.pasteField)
        app.waitFor(AX.Sharing.pasteButton)
        Wait.enabled(app.element(AX.Sharing.pasteAccept), false)
        field.press()
        field.typeText("see you at 3")
        Wait.enabled(app.element(AX.Sharing.pasteAccept), true)
        app.element(AX.Sharing.pasteAccept).press()
        Wait.label(app.waitFor(AX.Sharing.pasteError), contains: "That isn't a Transcribe invitation link.")
        app.waitFor(AX.Sharing.pasteSheet)

        field.press()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        field.typeText("Join me: https://www.icloud.com/share/0fake000001.")
        app.element(AX.Sharing.pasteAccept).press()
        app.waitForGone(AX.Sharing.pasteSheet, timeout: 20)
        Wait.label(app.waitFor(AX.Sharing.acceptedToast, timeout: 10),
                   contains: "Recordings from Sam appear under Shared with me.")
        app.waitFor(AX.SharedWithMe.screen)
        Wait.label(app.waitFor(AX.SharedWithMe.sender(0)), equals: "Sam")
        app.assertCount(3, of: AX.SharedWithMe.card)
    }

    /// An invitation waiting at launch asks first, naming Sam; nothing is shared before Accept. Accept fetches Sam's
    /// copies, closes the sheet, says where they are and opens Shared with me; the Library then has its entry row.
    @MainActor func testAcceptSheetFromAnInvitation() {
        let app = launch("recipientInvited", invite: "pending")
        app.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        XCTAssertTrue(app.staticTexts["Accept shared recordings?"].exists)
        Wait.label(app.element(AX.Sharing.acceptMessage),
                   contains: "Sam invited you to see recordings they share from Transcribe.")
        Wait.label(app.element(AX.Sharing.acceptMessage), contains: "and stay until Sam stops sharing.")
        XCTAssertFalse(app.element(AX.SharedWithMe.entry).exists, "nothing is shared before Accept")

        app.element(AX.Sharing.acceptButton).press()
        app.waitForGone(AX.Sharing.acceptSheet, timeout: 20)
        Wait.label(app.waitFor(AX.Sharing.acceptedToast, timeout: 10),
                   contains: "Recordings from Sam appear under Shared with me.")
        app.waitFor(AX.SharedWithMe.screen)
        Wait.label(app.waitFor(AX.SharedWithMe.sender(0)), equals: "Sam")
        app.assertCount(3, of: AX.SharedWithMe.card)
        app.goBack()
        Wait.label(app.waitFor(AX.SharedWithMe.entry), contains: "From Sam")
    }

    /// An accept whose fetch fails (offline once, `TRANSCRIBE_SHARING_FETCH_FAILS`) still says where the recordings
    /// will be, but stays on the Library with no sender yet (no empty Shared with me pushed); the backoff's fetch
    /// then brings Sam's entry row (M24 review).
    @MainActor func testAnAcceptWithNoSenderYetStaysOnTheLibrary() {
        let app = launch("recipientInvited", invite: "pending", fetchFails: true)
        app.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        app.element(AX.Sharing.acceptButton).press()
        app.waitForGone(AX.Sharing.acceptSheet, timeout: 20)
        Wait.label(app.waitFor(AX.Sharing.acceptedToast, timeout: 10),
                   contains: "Recordings from Sam appear under Shared with me.")
        XCTAssertFalse(app.element(AX.SharedWithMe.screen).exists, "no sender yet: the Library stays")
        let entry = app.waitFor(AX.SharedWithMe.entry, timeout: 20)
        Wait.label(entry, contains: "From Sam", timeout: 10)
        XCTAssertFalse(app.element(AX.SharedWithMe.screen).exists, "the sender's arrival opens nothing by itself")
        entry.press()
        app.waitFor(AX.SharedWithMe.screen)
        app.assertCount(3, of: AX.SharedWithMe.card)
    }

    /// The account's own share is refused in the sheet with its own words, and Not Now closes it with nothing
    /// shared. An invitation that has ended says so too.
    @MainActor func testOwnShareIsRefused() {
        let app = launch("recipientInvited", invite: "ownShare")
        app.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        app.element(AX.Sharing.acceptButton).press()
        let error = app.waitFor(AX.Sharing.acceptError, timeout: 15)
        Wait.label(error, contains: "Couldn't accept")
        Wait.label(error, contains: "This is your own share.")
        app.waitFor(AX.Sharing.acceptSheet)
        Wait.enabled(app.element(AX.Sharing.acceptButton), true)   // kept for a retry after an error
        app.element(AX.Sharing.acceptNotNow).press()
        app.waitForGone(AX.Sharing.acceptSheet)
        XCTAssertFalse(app.element(AX.SharedWithMe.entry).exists, "nothing was accepted")
        app.terminate()

        let ended = launch("recipientInvited", invite: "ended")
        ended.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        ended.element(AX.Sharing.acceptButton).press()
        Wait.label(ended.waitFor(AX.Sharing.acceptError, timeout: 15),
                   contains: "This invitation has ended, or it's for another Apple Account.")
    }

    /// Stop Receiving from Sam asks with the device's own words, then Sam's section goes and the notice is the
    /// user's own ("You stopped receiving…"), never the withdrawal wording ("Sam stopped sharing with you.").
    @MainActor func testStopReceivingRemovesTheSenderWithItsOwnWording() {
        let app = launch("recipient", route: "shared")
        app.waitFor(AX.SharedWithMe.screen, timeout: 30)
        Wait.label(app.waitFor(AX.SharedWithMe.sender(1), timeout: 20), equals: "Sam")
        app.assertCount(4, of: AX.SharedWithMe.card)

        app.element(AX.SharedWithMe.senderMenu(1)).press()
        let byID = app.element(AX.SharedWithMe.senderLeave(1))
        (byID.waitForExistence(timeout: 3) ? byID : app.buttons["Stop Receiving…"].firstMatch).press()
        // An identifier query is limited to 128 characters: the dialog's text is matched by its label.
        let question = "Stop receiving recordings from Sam? They're removed from this iPhone and your other devices, with any summaries you made of them."
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", question)).firstMatch
            .waitForExistence(timeout: 5), "the dialog names Sam and this iPhone")
        app.waitFor(AX.SharedWithMe.leaveConfirm).press()

        Wait.label(app.waitFor(AX.SharedWithMe.removedToast, timeout: 15),
                   contains: "You stopped receiving recordings from Sam.")
        XCTAssertFalse(app.staticTexts["Sam stopped sharing with you."].exists, "the user's own leave is no withdrawal")
        app.waitForGone(AX.SharedWithMe.sender(1))
        Wait.label(app.element(AX.SharedWithMe.sender(0)), equals: "Priya")
        app.assertCount(1, of: AX.SharedWithMe.card)
        app.goBack()
        Wait.label(app.waitFor(AX.SharedWithMe.entry), contains: "From Priya")
    }
}
