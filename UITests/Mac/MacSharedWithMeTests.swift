import XCTest

/// What others share with this account, on the Mac (`sharing-ui.md` "Recipient screens"), over the fake iCloud's
/// `recipient` scenario (`TRANSCRIBE_SHARING`; never CloudKit): Sam shares A ("Planning the site visit", transcript,
/// with Sam's summary), B (transcript, no summary), C (summary only) and D (audio, in iCloud); Priya shares "Budget
/// review". Automatic summaries are off, so titles stay as sent. Ported to the home of 2026-12-16 in tranche 3.3a:
/// shared copies are rows of the timeline under All (contracts decision 4), each read "From Sam, <title>, …"
/// (`TimelineRow.accessibilitySummary`), so a row is found by that label; an untitled copy's title is its date ("Wed 18
/// Nov · 2:24 pm" for B, "Tue 17 Nov · 9:02 am" for C, "Mon 16 Nov · 9:02 am" for D).
///
/// A Mac static text carries its words in `value` (`Wait.label` reads it there), so a line whose value is a slug
/// (`sharedTranscript.summariseNote`) is read with `Wait.value`; containers are read through their Debug probes.
final class MacSharedWithMeTests: FlowTestCase {
    /// The start of each of Sam's rows' labels.
    private static let samA = "From Sam, Planning the site visit"
    private static let samB = "From Sam, Wed 18 Nov"
    private static let samC = "From Sam, Tue 17 Nov"
    private static let samD = "From Sam, Mon 16 Nov"

    @MainActor private func launch(_ scenario: String = "recipient", extra: [String: String] = [:]) -> XCUIApplication {
        var environment = ["TRANSCRIBE_SHARING": scenario, "TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_TOAST_HOLD": "8"]
        environment.merge(extra) { _, new in new }
        let app = UITestApp.launch(seed: "empty", extraEnvironment: environment)
        app.waitFor(AX.MacHome.screen, timeout: 30)
        _ = app.homeRow(labelBeginning: Self.samA, timeout: 30)
        return app
    }

    /// The timeline row of one of Sam's copies (its label begins `prefix`), clicked on its title: its transcript in the
    /// pane. With `waitForScreen` off (the withdrawal hooks, which take the transcript away a second after it shows: a
    /// Mac query under load can take longer than that, so the test would miss it) the caller waits for what follows.
    @MainActor private func openSams(_ app: XCUIApplication, _ prefix: String, waitForScreen: Bool = true) {
        let row = app.homeRow(labelBeginning: prefix, timeout: 20)
        // The last rows can sit below the column's foot (under the record area): macOS XCUITest does not scroll
        // before a click, so scroll until the title can take it.
        let title = app.waitFor(AX.Home.rowTitle(app.homeRowIndex(of: row)))
        // The record area floats over the column's foot, and `isHittable` alone let D's title (the last row) be
        // clicked under it, so D never opened (G4): scroll until the title is clear of the record control too (T5).
        let recordTop = app.waitFor(AX.MacHome.recordControl).frame.minY - 8
        for _ in 0..<8 where !title.isHittable || title.frame.maxY > recordTop {
            app.element(AX.MacHome.column).scroll(byDeltaX: 0, deltaY: -300)
        }
        title.click()
        if waitForScreen { app.waitFor(AX.SharedTranscript.screen) }
    }

    /// C (summary only): the level note and "Summary pending…", no Summarise, no Copy, no turns.
    @MainActor func testSummaryOnlyShowsPendingAndNoSummarise() {
        let app = launch()
        openSams(app, Self.samC)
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
        openSams(app, Self.samA)
        Wait.label(app.element(AX.SharedTranscript.title), equals: "Planning the site visit")
        Wait.label(app.waitFor(AX.SharedTranscript.summarySender),
                   equals: "Sam and Karan planned the site visit for next week.")
        XCTAssertFalse(app.element(AX.SharedTranscript.summarise).exists)
        app.waitFor(AX.Transcript.turn(0))
        XCTAssertFalse(app.buttons[AX.Transcript.speaker(1)].exists, "plain chips")
        for gone in [AX.Transcript.titleField, AX.Transcript.tags, AX.Transcript.addTag, AX.Transcript.sharedLine,
                     AX.Transcript.moreButton, AX.Transcript.shareMenu] {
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

    /// With copies and none chosen the pane shows "Select a recording"; after a click on a row the timeline has the
    /// keyboard focus, and ↓ and ↑ move through the rows, opening each shared copy and marking it seen (a row's status
    /// reads new until then, ready after).
    @MainActor func testArrowKeysMoveThroughASendersCopies() {
        let app = launch()
        Wait.label(app.waitFor(AX.MacHome.detailEmpty), contains: "Select a recording")
        let a = app.homeRowIndex(of: app.homeRow(labelBeginning: Self.samA))
        let b = app.homeRowIndex(of: app.homeRow(labelBeginning: Self.samB))
        XCTAssertEqual(b, a + 1, "B is the row after A")
        app.waitFor(AX.Home.rowTitle(a)).click()
        let title = app.waitFor(AX.SharedTranscript.title)
        Wait.label(title, equals: "Planning the site visit")
        Wait.value(app.element(AX.Home.rowStatus(b)), equals: "new")
        app.typeKey(.downArrow, modifierFlags: [])
        Wait.value(app.element(AX.Home.rowStatus(b)), equals: "ready")
        Wait.check(app.element(AX.SharedTranscript.title), "B's transcript shows") {
            $0.textValue != "Planning the site visit"
        }
        app.typeKey(.upArrow, modifierFlags: [])
        Wait.label(app.element(AX.SharedTranscript.title), equals: "Planning the site visit")
    }

    /// Edit → Find (⌘F) after a click on a shared row (the timeline keeps the focus) opens the find bar of the copy on
    /// screen, not the header's search (final review: it did nothing).
    @MainActor func testFindOpensTheChosenCopysFindBar() {
        let app = launch()
        openSams(app, Self.samA)
        app.waitFor(AX.Transcript.turn(0))
        app.shortcut("f")
        app.waitFor(AX.Transcript.searchField, timeout: 5)
        XCTAssertFalse(app.element(AX.MacHome.search).hasKeyboardFocusValue, "Not the header's search")
    }

    /// B has no summary from Sam: Summarise makes this account's own with automatic summaries off; ⋯ then offers
    /// Summarise Again.
    @MainActor func testSummariseMakesYourOwn() {
        let app = launch()
        openSams(app, Self.samB)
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
        // Sam's later summary titles B (`FakeCloud.samSummaryOfBTitle`), so its row no longer reads the date.
        openSams(app, "From Sam, Sam's notes on the budget")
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
        openSams(app, Self.samD)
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
    /// transcript shows): the timeline has nothing left and the notice is worded for a whole sender.
    @MainActor func testWithdrawnWhileOpenSaysSo() {
        let app = launch(extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "open"])
        openSams(app, Self.samA, waitForScreen: false)
        Wait.label(app.waitFor(AX.SharedWithMe.removedToast, timeout: 30),
                   contains: "Recordings from Sam and Priya are no longer shared with you.")   // both senders, both named
        app.waitForGone(AX.SharedTranscript.screen)
        app.waitForGone(AX.Home.row(0))
        Wait.value(app.macState(AX.MacHome.timelineEmpty), equals: "empty")
    }

    /// Sam un-shares only D while it is open (`TRANSCRIBE_SHARING_WITHDRAW_ONE`): the pane says so in place (the
    /// timeline deselects the gone copy in the same update), Sam's other rows stay, and no toast shows. Choosing
    /// another copy ends the notice: back on Recordings from People, A (still chosen) shows, never the notice.
    @MainActor func testOneCopyWithdrawnWhileOpenSaysSoInPlace() {
        let app = withdrawDInPlace()
        openSams(app, Self.samA)
        app.waitForGone(AX.MacHome.withdrawn)
        app.openMacPeople()
        app.waitForGone(AX.SharedTranscript.screen)
        app.openMacRecordings()
        app.waitFor(AX.SharedTranscript.screen)
        XCTAssertFalse(app.element(AX.MacHome.withdrawn).waitForExistence(timeout: 2), "the notice has ended")
    }

    /// The notice for D belongs to that moment: moving to People and back to Recordings, with no copy chosen, shows
    /// "Select a recording" in the pane, never the notice again.
    @MainActor func testWithdrawnNoticeEndsWhenTheSidebarMovesAway() {
        let app = withdrawDInPlace()
        app.openMacPeople()
        app.waitForGone(AX.MacHome.withdrawn)
        app.openMacRecordings()
        _ = app.homeRow(labelBeginning: Self.samA)
        XCTAssertFalse(app.element(AX.MacHome.withdrawn).waitForExistence(timeout: 2), "the notice has ended")
        XCTAssertFalse(app.element(AX.SharedTranscript.screen).exists, "no copy chosen")
        app.waitFor(AX.MacHome.detailEmpty)
    }

    /// D open, then withdrawn alone (`TRANSCRIBE_SHARING_WITHDRAW_WHEN=open`, `_ONE`): the in-place notice.
    @MainActor private func withdrawDInPlace() -> XCUIApplication {
        let app = launch(extra: ["TRANSCRIBE_SHARING_WITHDRAW_WHEN": "open", "TRANSCRIBE_SHARING_WITHDRAW_ONE": "1"])
        openSams(app, Self.samD, waitForScreen: false)
        Wait.label(app.waitFor(AX.MacHome.withdrawn, timeout: 30), equals: "Sam stopped sharing this recording.")
        app.waitForGone(AX.SharedTranscript.screen)
        XCTAssertTrue(app.homeRow(labelBeginning: Self.samA).exists, "Sam still shares A, B and C")
        XCTAssertFalse(app.element(AX.SharedWithMe.removedToast).exists, "said in place, not in a toast")
        return app
    }
}
