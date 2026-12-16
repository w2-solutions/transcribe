import XCTest

/// The redesigned share sheet (tranche 2.15; `contact-sharing.md` "The share sheet as built"), over the canvas seed
/// and the fake iCloud's `canvas` sharing scenario (never CloudKit), with the redesign's root (`-newHome`). The sheet
/// opens from the transcript's sharing line of "Site handover with Karan" (route `transcript:1`): Sam is paired and has
/// it at the summary level by its own rule and at the transcript level through Work; Dana is not invited and has
/// nothing. Without `-newHome` the old sheet shows (`LegacyShareWithSheet`), which `SharingFlowTests` and
/// `MacSharingTests` keep covering.
final class ShareSheetRedesignTests: FlowTestCase {
    @MainActor private func openSheet() -> XCUIApplication {
        // Automatic summaries off: the fake model would retitle the recording the rules name.
        let app = UITestApp.launch(seed: "canvas", route: "transcript:1", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "canvas", "TRANSCRIBE_SUMMARIES": "off"],
                                   extraArguments: ["-newHome"])
        app.waitFor(AX.Transcript.sharedLine, timeout: 20).press()
        app.waitFor(AX.Share.sheet, timeout: 10)
        // Sam reads paired once the owner's first pass has read his participant.
        Wait.value(app.waitFor(AX.Share.person(0)), equals: "paired, ticked", timeout: 30)
        return app
    }

    /// The sheet names the recording, opens at the level Sam's own rule has, and says each person's state; with nothing
    /// changed the button does nothing.
    @MainActor func testTheSheetShowsTheRecordingTheLevelAndThePeople() {
        let app = openSheet()
        Wait.label(app.element(AX.Share.title), contains: "Site handover with Karan")
        Wait.value(app.element(AX.Share.level), equals: "summary")
        Wait.label(app.element(AX.Share.levelLine), contains: "The summary only. Not the transcript or the audio.")

        let sam = app.element(AX.Share.person(0))
        Wait.label(sam, contains: "Sam")
        Wait.label(sam, contains: "Has the transcript through Work")
        let dana = app.element(AX.Share.person(1))
        Wait.label(dana, contains: "Dana")
        Wait.label(dana, contains: "Not invited · gets an invite when you share")
        Wait.value(dana, equals: "notInvited")

        Wait.value(app.element(AX.Share.button), equals: "Share")
        Wait.enabled(app.element(AX.Share.button), false)
        // Release 2 only: no Contacts row and no "In this recording" in release 1.
        XCTAssertFalse(app.element(AX.Share.addFromContacts).exists, "Add from Contacts is release 2")
        XCTAssertFalse(app.element(AX.Share.speaker(0)).exists, "In this recording is release 2")
    }

    /// Ticking Dana shares with her: the invitation comes first (the in-app fake sheet), then the sheet closes with
    /// "Shared with Dana" and the transcript's sharing line names her.
    @MainActor func testTickingSomeoneNotInvitedInvitesThemAndShares() {
        let app = openSheet()
        app.element(AX.Share.person(1)).press()
        let dana = app.element(AX.Share.person(1))
        Wait.value(dana, equals: "notInvited, ticked")
        Wait.label(dana, contains: "Not invited · gets the summary once invited")
        Wait.value(app.element(AX.Share.button), equals: "Share with Dana")
        Wait.label(app.element(AX.Share.note), contains: "Dana gets an invite first.")

        app.element(AX.Share.button).press()
        app.waitFor(AX.Sharing.fakeInviteSheet, timeout: 15)
        app.element(AX.Sharing.fakeInviteSendAndAccept).press()
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Shared with Dana")
        Wait.label(app.waitFor(AX.Transcript.sharedLine), contains: "Dana", timeout: 30)
    }

    /// Moving the level changes it for everyone ticked: Sam's row says what changes, and the button updates sharing
    /// without asking (nothing is taken away).
    @MainActor func testRaisingTheLevelUpdatesSharing() {
        let app = openSheet()
        app.element(AX.Share.levelOption("audio")).press()
        Wait.value(app.element(AX.Share.level), equals: "audio")
        Wait.label(app.element(AX.Share.levelLine), contains: "The audio, transcript and summary.")
        Wait.label(app.element(AX.Share.person(0)), contains: "changes to the audio when you share")
        Wait.value(app.element(AX.Share.button), equals: "Update Sharing")

        app.element(AX.Share.button).press()
        XCTAssertFalse(app.element(AX.Share.confirm).waitForExistence(timeout: 2), "a raise never asks")
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Sharing updated")
    }

    /// Unticking Sam removes his own rule; Work still gives him the transcript, so the row says so and Stop Sharing
    /// applies without asking.
    @MainActor func testUntickingSomeoneAWorkRuleStillCoversStopsWithoutAsking() {
        let app = openSheet()
        app.element(AX.Share.personCheck(0)).press()
        let sam = app.element(AX.Share.person(0))
        Wait.value(sam, equals: "paired")
        Wait.label(sam, contains: "keeps the transcript through Work")
        Wait.value(app.element(AX.Share.button), equals: "Stop Sharing")

        app.element(AX.Share.button).press()
        XCTAssertFalse(app.element(AX.Share.confirm).waitForExistence(timeout: 2), "Work keeps what Sam has")
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Sharing updated")
    }

    /// Add Person… (release 1: today's Add Person form) adds the new person to the list, ticked, without leaving the
    /// sheet.
    @MainActor func testAddPersonAddsATickedRow() {
        let app = openSheet()
        app.scrollTo(AX.Share.addPerson).press()
        let name = app.waitFor(AX.Sharing.AddPerson.name)
        name.press()
        name.typeText("Priya")
        // Asked only when no named voice is marked as the user.
        let sender = app.element(AX.Sharing.AddPerson.senderName)
        if sender.exists {
            sender.press()
            sender.typeText("Liam")
        }
        Wait.enabled(app.element(AX.Sharing.AddPerson.create), true)
        app.element(AX.Sharing.AddPerson.create).press()
        app.waitForGone(AX.Sharing.AddPerson.sheet, timeout: 10)

        app.waitFor(AX.Share.sheet)
        let priya = app.scrollTo(AX.Share.person(2))
        Wait.label(priya, contains: "Priya")
        Wait.value(priya, equals: "notInvited, ticked")
        Wait.value(app.element(AX.Share.button), equals: "Share with Priya")
    }

    /// The ⋯ menu's Manage People… closes the sheet and opens Settings → Sharing.
    @MainActor func testManagePeopleOpensSharingSettings() {
        let app = openSheet()
        app.element(AX.Share.options).press()
        app.waitFor(AX.Share.managePeople).press()
        app.waitForGone(AX.Share.sheet, timeout: 10)
        app.waitFor(AX.Sharing.section, timeout: 15)
    }
}
