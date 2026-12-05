import XCTest

/// What others share with this account, on the iPhone (`sharing-ui.md` "Recipient screens"), over the fake iCloud's
/// sharing scenarios (`TRANSCRIBE_SHARING`; never CloudKit), with an empty library of the user's own.
/// - `recipient`: Sam shares A ("Planning the site visit", transcript, with Sam's summary), B (transcript, no summary),
///   C (summary only) and D (audio, its audio in iCloud; shown as older than C); Priya shares "Budget review"
///   (transcript). Both accepted before. The lists are by sender name, so cards are 0 Priya's "Budget review", then
///   Sam's 1 A, 2 B, 3 C, 4 D (newest first).
/// - `recipientBoth`: `recipient` with this account's own summary of B, and Sam's summary of B made after it.
/// - `recipientInvited`: Sam's share of the same three, invited and not accepted; `TRANSCRIBE_SHARE_INVITE` leaves an
///   invitation waiting, as the scene delegate would (`pending` from Sam, `ownShare`, `ended`).
/// The shared transcript's cases (M25) follow the lists'.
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
        app.assertCount(5, of: AX.SharedWithMe.card)
        Wait.label(app.element(AX.SharedWithMe.cardStatus(0)), contains: "Budget review")
        Wait.label(app.element(AX.SharedWithMe.cardLevel(0)), equals: "Transcript")
        let a = app.element(AX.SharedWithMe.cardStatus(1))
        Wait.label(a, contains: "Planning the site visit")
        Wait.label(a, contains: "Sam and Karan planned the site visit for next week.")
        Wait.value(a, equals: "new")
        Wait.label(app.element(AX.SharedWithMe.cardLevel(1)), equals: "Transcript")
        Wait.label(app.element(AX.SharedWithMe.cardLevel(3)), equals: "Summary")
        Wait.label(app.element(AX.SharedWithMe.cardStatus(3)), contains: "Sam shared the summary only.")
        Wait.label(app.element(AX.SharedWithMe.cardLevel(4)), equals: "Audio")

        // Opening A: its screen names the sender, and A is seen when the list shows again.
        app.element(AX.SharedWithMe.card(1)).press()
        Wait.label(app.waitFor(AX.SharedTranscript.title), equals: "Planning the site visit")
        Wait.label(app.element(AX.SharedTranscript.from), contains: "From Sam · ")
        app.goBack()
        Wait.value(app.waitFor(AX.SharedWithMe.cardStatus(1)), equals: "seen")
        Wait.value(app.element(AX.SharedWithMe.cardStatus(2)), equals: "new")
        app.goBack()
        Wait.value(app.waitFor(AX.SharedWithMe.entry), equals: "unseen", timeout: 10)

        // Opening the other four too: the entry row's dot goes once every item is seen.
        app.waitFor(AX.SharedWithMe.entry).press()
        for i in [0, 2, 3, 4] {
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

    /// Settings → Sharing → Paste Invite Link…: text with no link is refused in the sheet; Sam's link asks first
    /// ("Accept shared recordings?" in the sheet; Return never accepts), then Accept closes the sheet, says where the
    /// recordings are and opens Shared with me at Sam.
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
        XCTAssertFalse(app.element(AX.SharedWithMe.entry).exists, "nothing was accepted")
        app.terminate()

        let ended = launch("recipientInvited", invite: "ended")
        ended.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        Wait.label(ended.waitFor(AX.Sharing.acceptError, timeout: 15),
                   contains: "This invitation has ended, or it's for another Apple Account.")
        XCTAssertFalse(ended.element(AX.Sharing.acceptButton).exists, "nothing to accept")
        ended.waitFor(AX.Sharing.acceptClose)
    }

    /// Stop Receiving from Sam asks with the device's own words, then Sam's section goes and the notice is the
    /// user's own ("You stopped receiving…"), never the withdrawal wording ("Sam stopped sharing with you.").
    @MainActor func testStopReceivingRemovesTheSenderWithItsOwnWording() {
        let app = launch("recipient", route: "shared")
        app.waitFor(AX.SharedWithMe.screen, timeout: 30)
        Wait.label(app.waitFor(AX.SharedWithMe.sender(1), timeout: 20), equals: "Sam")
        app.assertCount(5, of: AX.SharedWithMe.card)

        app.element(AX.SharedWithMe.senderMenu(1)).press()
        let byID = app.element(AX.SharedWithMe.senderLeave(1))
        (byID.waitForExistence(timeout: 3) ? byID : app.buttons["Stop Receiving…"].firstMatch).press()
        // An identifier query is limited to 128 characters: the dialog's text is matched by its label.
        // The question is the dialog's title, the rest its message.
        let question = "Stop receiving recordings from Sam?"
        let detail = "They're removed from this iPhone and your other devices, with any summaries you made of them."
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", question)).firstMatch
            .waitForExistence(timeout: 5), "the dialog's title names Sam")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", detail)).firstMatch
            .waitForExistence(timeout: 5), "its message names this iPhone")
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

    // MARK: The shared transcript (M25)

    /// Opens card `i` of Shared with me (`shared` route) and waits for its transcript.
    @MainActor private func open(_ app: XCUIApplication, card i: Int) {
        app.waitFor(AX.SharedWithMe.screen, timeout: 30)
        app.waitFor(AX.SharedWithMe.card(i), timeout: 20).press()
        app.waitFor(AX.SharedTranscript.title)
    }

    /// C is shared at the summary level and Sam has made no summary yet: the level note, "Summary pending…", and no
    /// Summarise (whatever this device can do), no turns and no Copy.
    @MainActor func testSummaryOnlyShowsPendingAndNoSummarise() {
        let app = launch("recipient", route: "shared")
        open(app, card: 3)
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
        let app = launch("recipient", route: "shared")
        open(app, card: 1)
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
        let app = launch("recipient", route: "shared")
        open(app, card: 2)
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
        let app = launch("recipientBoth", route: "shared")
        open(app, card: 2)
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
        let app = launch("recipient", route: "shared", extra: ["TRANSCRIBE_NETWORK": "cellular"])
        open(app, card: 4)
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
        let app = launch("recipient", route: "shared", extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "playing"])
        open(app, card: 4)
        app.waitFor(AX.Player.playButton, timeout: 20).press()   // on Wi-Fi it downloads by itself
        Wait.label(app.waitFor(AX.SharedWithMe.removedToast, timeout: 30),
                   equals: "Recordings from Sam and Priya are no longer shared with you.")   // both senders, both named
        app.waitForGone(AX.SharedTranscript.screen)
        XCTAssertFalse(app.element(AX.Player.playButton).exists, "the player went with the copy")
        Wait.value(app.element(AX.Player.state), equals: "unloaded")
        XCTAssertFalse(app.staticTexts["Sam stopped sharing with you."].exists)
        app.waitForGone(AX.SharedWithMe.entry)
    }

    /// Sam un-shares only D while it is open and playing (`TRANSCRIBE_SHARING_WITHDRAW_ONE`): the screen closes, the
    /// root names the recording ("Sam stopped sharing “…”."), the player lets the file go, and Sam's other copies stay.
    @MainActor func testOneCopyWithdrawnWhileOpenNamesIt() {
        let app = launch("recipient", route: "shared",
                         extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "playing", "TRANSCRIBE_SHARING_WITHDRAW_ONE": "1"])
        open(app, card: 4)
        let title = app.element(AX.SharedTranscript.title).label
        XCTAssertFalse(title.isEmpty)
        app.waitFor(AX.Player.playButton, timeout: 20).press()   // the withdrawal follows a second after it plays
        Wait.label(app.waitFor(AX.SharedWithMe.removedToast, timeout: 30), equals: "Sam stopped sharing “\(title)”.")
        app.waitForGone(AX.SharedTranscript.screen)
        Wait.value(app.element(AX.Player.state), equals: "unloaded")
        app.waitFor(AX.SharedWithMe.screen)
        Wait.label(app.waitFor(AX.SharedWithMe.sender(1)), equals: "Sam")
        app.assertCount(4, of: AX.SharedWithMe.card)
    }

    /// A open with its chat when Sam lowers it to the summary level (`TRANSCRIBE_SHARING_WITHDRAW_WHEN=chat` with
    /// `TRANSCRIBE_SHARING_LOWER_ONE`: a second after the chat is made): the chat closes and is dropped with the
    /// transcript lines it held (the probe reads `noChat closed`), A stays on screen with Sam's summary and the level
    /// note, nothing is announced, and neither the summary nor ⋯ offers chat any more.
    @MainActor func testChatGoesWhenTheCopyIsLoweredWhileOpen() {
        let app = launch("recipient", route: "shared",
                         extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "chat", "TRANSCRIBE_SHARING_LOWER_ONE": "1"])
        open(app, card: 1)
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

    /// A withdrawal of copies the user is not looking at (here from the Library) removes them quietly: no notice.
    /// `TRANSCRIBE_SHARING_WITHDRAW_WHEN=listed` withdraws 8 s after the entry row shows a sender with copies, so the entry is
    /// always there first, however slow the launch (a fixed time after launch raced the first fetch).
    @MainActor func testWithdrawalOffScreenSaysNothing() {
        let app = launch("recipient", extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "listed"])
        Wait.label(app.waitFor(AX.SharedWithMe.entry, timeout: 30), contains: "From Priya and Sam", timeout: 20)
        app.waitForGone(AX.SharedWithMe.entry, timeout: 40)
        XCTAssertFalse(app.element(AX.SharedWithMe.removedToast).waitForExistence(timeout: 3),
                       "no notice for copies that were not on screen")
    }
}
