import XCTest

/// Invite a contact (release 2, tranche 4.3; board SH-iPhone-Invite; `contact-sharing-invite.md`), over the canvas seed
/// and the fake iCloud's `canvas` sharing scenario (never CloudKit). Release 2 is switched on for the run
/// (`TRANSCRIBE_CONTACT_INVITES=1`), and `TRANSCRIBE_INVITE_CONTACT` stands in for the contact Apple's picker would give
/// for the speaker Karan. The fake Apple directory finds an Apple Account for Karan's work email only.
final class InviteContactTests: FlowTestCase {
    static let karan = "Karan Mehta;+61 412 555 018;karan@northside.build;Site lead · Northside Build"

    @MainActor private func openInvite() -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", route: "transcript:1", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "canvas", "TRANSCRIBE_SUMMARIES": "off",
                                                      "TRANSCRIBE_TOAST_HOLD": "8", "TRANSCRIBE_CONTACT_INVITES": "1",
                                                      "TRANSCRIBE_INVITE_CONTACT": Self.karan])
        app.waitFor(AX.Transcript.sharedLine, timeout: 20).press()
        app.waitFor(AX.Share.sheet, timeout: 10)
        Wait.value(app.waitFor(AX.Share.person(0)), equals: "paired, ticked", timeout: 30)
        XCTAssertTrue(app.waitFor(AX.Share.addFromContacts).exists, "release 2 shows Add from Contacts…")
        var karan: Int?
        for i in 0..<4 where app.element(AX.Share.speaker(i)).exists {
            if app.element(AX.Share.speaker(i)).label.contains("Karan") { karan = i; break }
        }
        guard let karan else {
            XCTFail("no speaker Karan under In this recording")
            return app
        }
        app.element(AX.Share.speakerInvite(karan)).press()
        app.waitFor(AX.Invite.screen, timeout: 10)
        return app
    }

    /// The board: the contact, the voice, the addresses with the first mobile chosen, the level the sheet had, and
    /// "Send Invite in Messages".
    @MainActor func testInviteShowsTheContactTheVoiceAndTheAddresses() {
        let app = openInvite()
        Wait.label(app.element(AX.Invite.title), contains: "Invite Karan")
        Wait.label(app.element(AX.Invite.contact), contains: "Karan Mehta")
        Wait.label(app.element(AX.Invite.contact), contains: "Site lead · Northside Build")
        Wait.label(app.element(AX.Invite.voice), contains: "Same person as the speaker Karan")
        let phone = app.element(AX.Invite.address(0))
        Wait.label(phone, contains: "+61 412 555 018")
        Wait.label(phone, contains: "mobile · Messages")
        Wait.value(phone, equals: "selected")
        Wait.label(app.element(AX.Invite.address(1)), contains: "work · Mail")
        Wait.value(app.element(AX.Invite.level), equals: "summary")
        Wait.value(app.element(AX.Invite.send), equals: "Send Invite in Messages")
        Wait.enabled(app.element(AX.Invite.send), true)
    }

    /// Apple finds no Apple Account for the mobile number: the row turns amber, the hint offers the other address, and
    /// nothing is sent. The email works: Messages' stand-in shows the w2solutions.ai link, Send closes everything with
    /// "Invite sent to Karan.", and the sharing line names Karan.
    @MainActor func testNotFoundThenAnotherAddressThenSend() {
        let app = openInvite()
        app.element(AX.Invite.send).press()
        let phone = app.element(AX.Invite.address(0))
        Wait.value(phone, equals: "selected, notFound", timeout: 15)
        Wait.label(phone, contains: "No Apple Account found for +61 412 555 018.")
        Wait.label(app.waitFor(AX.Invite.notFound), contains: "Try another of Karan’s addresses")
        Wait.enabled(app.element(AX.Invite.send), false)
        XCTAssertFalse(app.element(AX.Invite.fakeComposer).exists, "nothing is sent")

        app.element(AX.Invite.address(1)).press()
        Wait.value(app.element(AX.Invite.address(1)), equals: "selected")
        Wait.value(app.element(AX.Invite.send), equals: "Send Invite in Mail")
        app.element(AX.Invite.send).press()
        app.waitFor(AX.Invite.fakeComposer, timeout: 15)
        Wait.label(app.element(AX.Invite.fakeComposerTo), contains: "karan@northside.build")
        Wait.label(app.element(AX.Invite.fakeComposerBody), contains: "“Site handover with Karan”")
        Wait.label(app.element(AX.Invite.fakeComposerBody), contains: "https://w2solutions.ai/transcribe/invite#")
        app.element(AX.Invite.fakeComposerSend).press()
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Invite sent to Karan.")
        Wait.label(app.waitFor(AX.Transcript.sharedLine), contains: "Karan", timeout: 30)
    }

    /// Cancelling the message keeps Invite open (Karan stays invited; Send opens it again); Back returns to the share
    /// sheet as it was.
    @MainActor func testCancelTheMessageThenBack() {
        let app = openInvite()
        app.element(AX.Invite.address(1)).press()
        app.element(AX.Invite.send).press()
        app.waitFor(AX.Invite.fakeComposer, timeout: 15)
        app.element(AX.Invite.fakeComposerCancel).press()
        app.waitForGone(AX.Invite.fakeComposer, timeout: 10)
        Wait.enabled(app.element(AX.Invite.send), true)
        app.element(AX.Invite.back).press()
        app.waitForGone(AX.Invite.screen, timeout: 10)
        app.waitFor(AX.Share.sheet)
    }
}
