import XCTest

/// What others share with this account, on the Mac (`sharing-ui.md` "Recipient screens", "Mac selection"; written and
/// compiled in M25, never run without Liam's OK), over the fake iCloud's `recipient` scenario (`TRANSCRIBE_SHARING`;
/// never CloudKit): Sam shares A ("Planning the site visit", transcript, with Sam's summary), B (transcript, no
/// summary), C (summary only) and D (audio, in iCloud); Priya shares "Budget review". The sidebar's senders are by
/// name (0 Priya, 1 Sam); the list's cards count across senders (0 Priya's, then Sam's 1 A, 2 B, 3 C, 4 D). Automatic
/// summaries are off, so titles stay as sent.
///
/// A Mac static text carries its words in `value` (`Wait.label` reads it there), so a line whose value is a slug
/// (`sharedTranscript.summariseNote`) is read with `Wait.value`; containers are read through their Debug probes.
final class MacSharedWithMeTests: FlowTestCase {
    @MainActor private func launch(_ scenario: String = "recipient", extra: [String: String] = [:]) -> XCUIApplication {
        var environment = ["TRANSCRIBE_SHARING": scenario, "TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_TOAST_HOLD": "8"]
        environment.merge(extra) { _, new in new }
        let app = UITestApp.launch(seed: "empty", extraEnvironment: environment)
        app.waitFor(AX.SharedWithMe.macSection, timeout: 30)
        return app
    }

    /// Sam in the sidebar, then card `i` in the list: its transcript in the detail column. With `waitForScreen` off
    /// (the withdrawal hooks, which take the transcript away a second after it shows: a Mac query under load can take
    /// longer than that, so the test would miss it) the caller waits for what follows instead.
    @MainActor private func openSams(_ app: XCUIApplication, card i: Int, waitForScreen: Bool = true) {
        app.waitFor(AX.SharedWithMe.macSender(1), timeout: 20).click()
        app.waitFor(AX.SharedWithMe.macList)
        app.waitFor(AX.SharedWithMe.card(i), timeout: 20).click()
        if waitForScreen { app.waitFor(AX.SharedTranscript.screen) }
    }

    /// C (summary only): the level note and "Summary pending…", no Summarise, no Copy, no turns.
    @MainActor func testSummaryOnlyShowsPendingAndNoSummarise() {
        let app = launch()
        openSams(app, card: 3)
        Wait.label(app.waitFor(AX.SharedTranscript.levelNote), equals: "Sam shared the summary only.")
        Wait.value(app.waitFor(AX.SharedTranscript.summariseNote), equals: "pending")
        Wait.value(app.waitFor(AX.SharedTranscript.summaryState), equals: "pending")
        XCTAssertFalse(app.element(AX.SharedTranscript.summarise).exists)
        XCTAssertFalse(app.element(AX.Transcript.copyButton).exists)
        XCTAssertFalse(app.element(AX.Transcript.turn(0)).exists)
    }

    /// A is read-only: Sam's summary alone, plain speaker chips, a turn's menu without Change Speaker, no tags line,
    /// title field or sharing line, and Tags… (⌘T) does nothing. Copy Transcript (⇧⌘C) copies the copy, with the toast.
    @MainActor func testSharedTranscriptIsReadOnlyAndCopies() {
        let app = launch()
        openSams(app, card: 1)
        Wait.label(app.element(AX.SharedTranscript.title), equals: "Planning the site visit")
        Wait.label(app.waitFor(AX.SharedTranscript.summarySender),
                   equals: "Sam and Karan planned the site visit for next week.")
        XCTAssertFalse(app.element(AX.SharedTranscript.summarise).exists)
        app.waitFor(AX.Transcript.turn(0))
        XCTAssertFalse(app.buttons[AX.Transcript.speaker(1)].exists, "plain chips")
        for gone in [AX.Transcript.titleField, AX.Transcript.tags, AX.Transcript.addTag, AX.Transcript.sharedLine,
                     AX.Transcript.moreButton, AX.Transcript.toolbarShareWith] {
            XCTAssertFalse(app.element(gone).exists, "\(gone) is not on a shared transcript")
        }
        app.waitFor(AX.Transcript.turnText(0)).rightClick()
        let copyTurn = app.menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@",
                                                          AX.Transcript.TurnMenu.copy(0), "Copy Turn")).firstMatch
        XCTAssertTrue(copyTurn.waitForExistence(timeout: 5))
        XCTAssertFalse(app.menuItems["Change Speaker…"].exists, "no Change Speaker on a shared transcript")
        app.typeKey(.escape, modifierFlags: [])

        app.shortcut("c", [.command, .shift])
        Wait.label(app.waitFor(AX.Transcript.copiedToast, timeout: 5), contains: "Copied with speakers and times")
        XCTAssertFalse(app.menuBars.menuItems["Tags…"].isEnabled, "nothing to tag")
    }

    /// A sender with copies and none chosen shows "Select a recording" in the detail column; after a click the list
    /// has the keyboard focus, and ↓ and ↑ move through Sam's copies, opening each and marking it seen (final review:
    /// only a click worked, and the column was blank).
    @MainActor func testArrowKeysMoveThroughASendersCopies() {
        let app = launch()
        app.waitFor(AX.SharedWithMe.macSender(1), timeout: 20).click()
        app.waitFor(AX.SharedWithMe.macList)
        Wait.label(app.waitFor(AX.Mac.detailEmpty), contains: "Select a recording")
        app.waitFor(AX.SharedWithMe.card(1), timeout: 20).click()
        let title = app.waitFor(AX.SharedTranscript.title)
        Wait.label(title, equals: "Planning the site visit")
        Wait.value(app.element(AX.SharedWithMe.cardStatus(2)), equals: "new")
        app.typeKey(.downArrow, modifierFlags: [])
        Wait.value(app.element(AX.SharedWithMe.cardStatus(2)), equals: "seen")
        Wait.check(app.element(AX.SharedTranscript.title), "B's transcript shows") {
            $0.textValue != "Planning the site visit"
        }
        app.typeKey(.upArrow, modifierFlags: [])
        Wait.label(app.element(AX.SharedTranscript.title), equals: "Planning the site visit")
    }

    /// Edit → Find (⌘F) after a click on a shared row (the list keeps the focus; a sender's list has no search field)
    /// opens the find bar of the copy on screen (final review: it did nothing).
    @MainActor func testFindOpensTheChosenCopysFindBar() {
        let app = launch()
        openSams(app, card: 1)
        app.waitFor(AX.Transcript.turn(0))
        app.shortcut("f")
        app.waitFor(AX.Transcript.searchField, timeout: 5)
    }

    /// B has no summary from Sam: Summarise makes this account's own with automatic summaries off; ⋯ then offers
    /// Summarise Again.
    @MainActor func testSummariseMakesYourOwn() {
        let app = launch()
        openSams(app, card: 2)
        Wait.value(app.waitFor(AX.SharedTranscript.summariseNote), equals: "noSummary")
        app.waitFor(AX.SharedTranscript.summarise).click()
        app.waitFor(AX.SharedTranscript.summaryOwn, timeout: 30)
        app.waitForGone(AX.SharedTranscript.summarise)
        app.chooseFromPlainMenu(AX.SharedTranscript.moreButton, item: "Summarise Again",
                                id: AX.SharedTranscript.Menu.summariseAgain)
    }

    /// `recipientBoth`: B's own summary first and open, Sam's later one collapsed under "Sam's summary".
    @MainActor func testBothSummariesShowYoursFirst() {
        let app = launch("recipientBoth")
        openSams(app, card: 2)
        let own = app.waitFor(AX.SharedTranscript.summaryOwn)
        Wait.label(own, equals: "My own overview of the budget talk.")
        let toggle = app.waitFor(AX.SharedTranscript.summarySenderToggle)
        XCTAssertFalse(app.element(AX.SharedTranscript.summarySender).exists)
        XCTAssertLessThan(own.frame.minY, toggle.frame.minY)
        toggle.click()
        let sams = app.waitFor(AX.SharedTranscript.summarySender)
        Wait.label(sams, equals: "Sam's overview of the budget talk.")
        XCTAssertLessThan(own.frame.minY, sams.frame.minY)
    }

    /// D on a mobile network: the banner waits for Wi-Fi or Ethernet; Download Now brings the player, and Space plays.
    @MainActor func testAudioDownloadNowAndSpacePlays() {
        let app = launch(extra: ["TRANSCRIBE_NETWORK": "cellular"])
        openSams(app, card: 4)
        let banner = app.waitFor(AX.Transcript.audioElsewhere)
        Wait.label(banner, contains: "It downloads on Wi-Fi or Ethernet.")
        app.button(AX.Transcript.audioBannerAction, title: "Download Now").click()
        let play = app.waitFor(AX.Player.playButton, timeout: 20)
        app.waitFor(AX.Transcript.turnText(0)).click()   // plays from the turn and gives the column the focus
        Wait.label(play, equals: "Pause")
        app.typeKey(" ", modifierFlags: [])
        Wait.label(play, equals: "Play")
    }

    /// Both senders stop sharing while A is open (`TRANSCRIBE_SHARING_WITHDRAW_WHEN=open`: a second after a shared
    /// transcript shows): the sidebar goes back to All Recordings and the notice is worded for a whole sender.
    @MainActor func testWithdrawnWhileOpenSaysSo() {
        let app = launch(extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "open"])
        openSams(app, card: 1, waitForScreen: false)
        Wait.label(app.waitFor(AX.SharedWithMe.removedToast, timeout: 30),
                   contains: "Recordings from Sam and Priya are no longer shared with you.")   // both senders, both named
        app.waitForGone(AX.SharedTranscript.screen)
        app.waitForGone(AX.SharedWithMe.macSection)
    }

    /// Sam un-shares only D while it is open (`TRANSCRIBE_SHARING_WITHDRAW_ONE`): the detail column says so in place
    /// (the list deselects the gone copy in the same update), Sam stays in the sidebar, and no toast shows. Choosing
    /// another copy ends the notice: back on Sam from another sidebar item, A (still chosen) shows, never the notice.
    @MainActor func testOneCopyWithdrawnWhileOpenSaysSoInPlace() {
        let app = withdrawDInPlace()
        app.waitFor(AX.SharedWithMe.card(1)).click()
        app.waitFor(AX.SharedTranscript.screen)
        app.waitForGone(AX.SharedTranscript.withdrawn)
        app.element(AX.Mac.sidebarAll).click()
        app.waitForGone(AX.SharedTranscript.screen)
        app.waitFor(AX.SharedWithMe.macSender(1)).click()
        app.waitFor(AX.SharedTranscript.screen)
        XCTAssertFalse(app.element(AX.SharedTranscript.withdrawn).waitForExistence(timeout: 2), "the notice has ended")
    }

    /// The notice for D belongs to that moment on Sam: moving the sidebar to All Recordings and back to Sam, with no
    /// copy chosen, shows an empty detail column, never the notice again (`WithdrawnNoticeReset`).
    @MainActor func testWithdrawnNoticeEndsWhenTheSidebarMovesAway() {
        let app = withdrawDInPlace()
        app.element(AX.Mac.sidebarAll).click()
        app.waitForGone(AX.SharedTranscript.withdrawn)
        app.waitFor(AX.SharedWithMe.macSender(1)).click()
        app.waitFor(AX.SharedWithMe.macList)
        app.waitFor(AX.SharedWithMe.card(1))
        XCTAssertFalse(app.element(AX.SharedTranscript.withdrawn).waitForExistence(timeout: 2), "the notice has ended")
        XCTAssertFalse(app.element(AX.SharedTranscript.screen).exists, "no copy chosen")
    }

    /// D open on Sam, then withdrawn alone (`TRANSCRIBE_SHARING_WITHDRAW_WHEN=open`, `_ONE`): the in-place notice.
    @MainActor private func withdrawDInPlace() -> XCUIApplication {
        let app = launch(extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "open", "TRANSCRIBE_SHARING_WITHDRAW_ONE": "1"])
        openSams(app, card: 4, waitForScreen: false)
        Wait.label(app.waitFor(AX.SharedTranscript.withdrawn, timeout: 30), equals: "Sam stopped sharing this recording.")
        app.waitForGone(AX.SharedTranscript.screen)
        XCTAssertTrue(app.element(AX.SharedWithMe.macSender(1)).exists, "Sam still shares A, B and C")
        XCTAssertFalse(app.element(AX.SharedWithMe.removedToast).exists, "said in place, not in a toast")
        return app
    }
}
