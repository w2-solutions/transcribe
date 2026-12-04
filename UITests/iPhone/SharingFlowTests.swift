import XCTest

/// Settings → Sharing on the iPhone (`sharing-ui.md` "Owner screens"), over the fake iCloud's sharing scenarios
/// (`TRANSCRIBE_SHARING`; never CloudKit). `owner`: the `library` seed with sync on, Sam accepted (💼 Work at the
/// transcript level, A at the audio level), Alex invited (B at the summary level). The invitation is the in-app fake
/// sheet: XCUITest cannot drive the system's sharing UI. M23 adds the share sheet, markers and removal prompts here.
final class SharingFlowTests: FlowTestCase {
    @MainActor private func launchSharing(_ scenario: String) -> XCUIApplication {
        // Automatic summaries off: the fake model would retitle the recordings the rules name.
        let app = UITestApp.launch(seed: "library", route: "settings:sharing",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": scenario, "TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.Sharing.section, timeout: 20)
        XCTAssertTrue(app.navigationBars["Sharing"].exists, "The Sharing page")
        return app
    }

    /// Add Person, the fake invitation's Send and Accept, then the person reads "Accepted" in the detail and on the
    /// Sharing page; the scenario's people read "Accepted" (Sam) and "Invited" (Alex).
    @MainActor func testAddPersonInviteAndAccept() {
        let app = launchSharing("owner")
        // The owner's first pass reads Sam's and Alex's participants once sync has settled.
        Wait.value(app.waitFor(AX.Sharing.person(0)), equals: "Accepted", timeout: 30)
        Wait.label(app.element(AX.Sharing.person(0)), contains: "Sam")
        Wait.label(app.element(AX.Sharing.person(0)), contains: "2 recordings · 💼 Work")
        Wait.value(app.element(AX.Sharing.person(1)), equals: "Invited", timeout: 20)
        Wait.label(app.element(AX.Sharing.person(1)), contains: "Alex")

        app.scrollTo(AX.Sharing.addPerson).press()
        let name = app.waitFor(AX.Sharing.AddPerson.name)
        Wait.enabled(app.element(AX.Sharing.AddPerson.create), false)
        name.press()
        name.typeText("Priya")
        let sender = app.element(AX.Sharing.AddPerson.senderName)
        if sender.exists {
            // No voice is marked as the user in this seed: "Your name" is asked, and required.
            Wait.enabled(app.element(AX.Sharing.AddPerson.create), false)
            sender.press()
            sender.typeText("Liam")
        }
        Wait.enabled(app.element(AX.Sharing.AddPerson.create), true)
        app.element(AX.Sharing.AddPerson.create).press()

        // The invite step starts by itself in the new person's detail.
        app.waitFor(AX.Sharing.PersonDetail.screen, timeout: 15)
        XCTAssertTrue(app.navigationBars["Priya"].waitForExistence(timeout: 5))
        app.waitFor(AX.Sharing.fakeInviteSheet, timeout: 15)
        app.element(AX.Sharing.fakeInviteSendAndAccept).press()
        app.waitForGone(AX.Sharing.fakeInviteSheet)
        Wait.value(app.waitFor(AX.Sharing.PersonDetail.status), equals: "Accepted", timeout: 30)
        // Anyone invited: the link can be copied, and the button says Send Invite Again….
        app.waitFor(AX.Sharing.PersonDetail.copyLink)
        Wait.label(app.element(AX.Sharing.PersonDetail.invite), contains: "Send Invite Again")
        XCTAssertFalse(app.element(AX.Sharing.PersonDetail.statusLine).exists, "no waiting line once accepted")

        app.goBack()
        let priya = app.scrollTo(AX.Sharing.person(2))
        Wait.label(priya, contains: "Priya")
        Wait.label(priya, contains: "Nothing shared yet")
        Wait.value(priya, equals: "Accepted")
    }

    /// Stop Sharing with a person asks with their name and what they lose, then removes them and goes back.
    @MainActor func testStopSharingWithAPersonWording() {
        let app = launchSharing("owner")
        Wait.value(app.waitFor(AX.Sharing.person(0)), equals: "Accepted", timeout: 30)
        app.element(AX.Sharing.person(0)).press()
        app.waitFor(AX.Sharing.PersonDetail.screen)
        XCTAssertTrue(app.navigationBars["Sam"].waitForExistence(timeout: 5))
        // Sam's rules: the tag first, then the recording.
        Wait.label(app.waitFor(AX.Sharing.PersonDetail.item(0)), contains: "💼 Work")
        Wait.value(app.element(AX.Sharing.PersonDetail.item(0)), equals: "Transcript and summary")
        Wait.value(app.element(AX.Sharing.PersonDetail.item(1)), equals: "Audio, transcript and summary")

        let stop = app.scrollTo(AX.Sharing.PersonDetail.stopSharing)
        Wait.label(stop, contains: "Stop Sharing with Sam…")
        stop.press()
        XCTAssertTrue(app.staticTexts["Stop sharing with Sam?"].waitForExistence(timeout: 5), "the dialog names Sam")
        XCTAssertTrue(app.staticTexts["Sam loses everything you shared, with any summaries Sam made of it. What Sam has already seen or copied can't be taken back."].exists)
        app.waitFor(AX.Sharing.PersonDetail.stopSharingConfirm).press()

        app.waitForGone(AX.Sharing.PersonDetail.screen)
        app.waitFor(AX.Sharing.section)
        Wait.label(app.waitFor(AX.Sharing.person(0)), contains: "Alex")
        app.waitForGone(AX.Sharing.person(1))
    }

    /// With sync off: the sync-needed and paused lines, Open iCloud Settings, Add Person… disabled, the people
    /// "Paused", and invitations and level menus disabled in the detail; Stop Sharing still works.
    @MainActor func testSharingNeedsSyncOn() {
        let app = launchSharing("ownerSyncOff")
        Wait.label(app.waitFor(AX.Sharing.syncNeeded), contains: "Turn on Sync with iCloud to share recordings.")
        Wait.label(app.waitFor(AX.Sharing.paused), contains: "Sharing is paused while Sync with iCloud is off.")
        Wait.value(app.waitFor(AX.Sharing.person(0)), equals: "Paused")
        Wait.value(app.element(AX.Sharing.person(1)), equals: "Paused")
        Wait.enabled(app.scrollTo(AX.Sharing.addPerson), false)

        app.element(AX.Sharing.person(1)).press()
        app.waitFor(AX.Sharing.PersonDetail.screen)
        Wait.enabled(app.waitFor(AX.Sharing.PersonDetail.invite), false)
        Wait.enabled(app.element(AX.Sharing.PersonDetail.item(0)), false)
        app.scrollTo(AX.Sharing.PersonDetail.stopSharing).press()
        app.waitFor(AX.Sharing.PersonDetail.stopSharingConfirm).press()
        app.waitForGone(AX.Sharing.PersonDetail.screen)
        Wait.label(app.waitFor(AX.Sharing.person(0)), contains: "Sam")
        app.waitForGone(AX.Sharing.person(1))

        // Open iCloud Settings goes to the iCloud page.
        app.scrollTo(AX.Sharing.openICloud, up: false).press()
        app.waitFor(AX.Sync.master)
        XCTAssertTrue(app.navigationBars["iCloud"].exists)
    }
}
