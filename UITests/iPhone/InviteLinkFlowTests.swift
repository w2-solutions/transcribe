import XCTest

/// A w2solutions.ai invite link opening Transcribe at Accept (`contact-sharing.md` "Release 2: the link, the invite
/// page and accepting"), over the fake iCloud's `recipientInvited` scenario (Sam's share, this account invited and not
/// accepted). `TRANSCRIBE_INVITE_LINK` hands the app a link at launch through the same path a universal link takes
/// (`ShareInviteInbox.receive(link:)`, then the root reads the share link with `sharedWithMe.invitation(forLink:)`):
/// `pending` is Sam's share link as `InviteLink` makes it, `notAnInvite` the invite page with a token that is no share
/// link. Tranche 4.4.
final class InviteLinkFlowTests: FlowTestCase {
    @MainActor private func launch(_ link: String) -> XCUIApplication {
        UITestApp.launch(seed: "empty", extraEnvironment: [
            "TRANSCRIBE_SHARING": "recipientInvited", "TRANSCRIBE_INVITE_LINK": link,
            "TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_TOAST_HOLD": "8",
        ])
    }

    /// Sam's invite link asks first, naming Sam, and nothing is shared before Accept; Accept closes the sheet and says
    /// where Sam's recordings are, and Sam's copies are then on home.
    @MainActor func testAnInviteLinkOpensAccept() {
        let app = launch("pending")
        app.waitFor(AX.Sharing.acceptSheet, timeout: 30)
        XCTAssertTrue(app.staticTexts["Accept shared recordings?"].exists)
        Wait.label(app.element(AX.Sharing.acceptMessage),
                   contains: "Sam invited you to see recordings they share from Transcribe.")
        XCTAssertFalse(app.element(AX.Sharing.acceptedToast).exists, "nothing is accepted before Accept")

        app.element(AX.Sharing.acceptButton).press()
        app.waitForGone(AX.Sharing.acceptSheet, timeout: 20)
        Wait.label(app.waitFor(AX.Sharing.acceptedToast, timeout: 10),
                   contains: "Sam's recordings now show in Recordings.")
        app.portBOpenRecordings()
        XCTAssertTrue(app.element(AX.Home.row(0)).waitForExistence(timeout: 30), "Sam's copies are on home")
    }

    /// The invite page with no share link in its token says why under "Couldn't accept", and shows no accept sheet.
    @MainActor func testAnInviteLinkWithNoShareSaysSo() {
        let app = launch("notAnInvite")
        let alert = app.alerts["Couldn't accept"]
        XCTAssertTrue(alert.waitForExistence(timeout: 30), "Couldn't accept")
        XCTAssertTrue(alert.staticTexts["That isn't a Transcribe invitation link."].exists, "says why")
        XCTAssertFalse(app.element(AX.Sharing.acceptSheet).exists, "nothing to accept")
        alert.buttons["OK"].tap()
        app.portBWaitForHome()
        XCTAssertFalse(app.element(AX.Home.row(0)).waitForExistence(timeout: 3), "nothing was accepted")
    }
}
