import XCTest

/// Settings → Sharing on the iPhone (`sharing-ui.md` "Owner screens"), over the fake iCloud's sharing scenarios
/// (`TRANSCRIBE_SHARING`; never CloudKit). `owner`: the `library` seed with sync on, Sam accepted (💼 Work at the
/// transcript level, A at the audio level), Alex invited (B at the summary level). The invitation is the in-app fake
/// sheet: XCUITest cannot drive the system's sharing UI. M23 adds the share sheet and the prompts that name who loses a
/// copy. Home's rows in the `library` seed: 0 is A (Sam: its own rule at the audio level, and 💼 Work), 1 is B (Sam
/// through 💼 Work, Alex its own rule at the summary level), 2 is C (shared with nobody).
///
/// Ported by tranche 3.2b: the M23 cases run on home and the redesign's share sheet (`AX.Share`: one level for everyone
/// ticked, people to tick; `contact-sharing.md`), which every entry opens; `ShareSheetRedesignTests` covers the sheet
/// itself on the canvas seed, so these keep to the owner scenario's rules (a tag, a recording under a tag and its own
/// rule, a person added from the sheet, sync off).
final class SharingFlowTests: FlowTestCase {
    @MainActor private func launchSharing(_ scenario: String) -> XCUIApplication {
        // Automatic summaries off: the fake model would retitle the recordings the rules name.
        let app = UITestApp.launch(seed: "library", route: "settings:sharing",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": scenario, "TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_TOAST_HOLD": "8"])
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
        // The `library` seed marks Liam's voice as the user, so "Your name" is not asked (the kit pins the rule both
        // ways: `FakeSharingScenarioTests.yourNameIsAskedOnlyWithoutANamedVoiceMarkedAsTheUser`).
        XCTAssertFalse(app.element(AX.Sharing.AddPerson.senderName).exists, "Your name comes from the voice marked as you")
        Wait.enabled(app.element(AX.Sharing.AddPerson.create), true)
        app.element(AX.Sharing.AddPerson.create).press()

        // The invite step starts by itself in the new person's detail.
        app.waitFor(AX.Sharing.PersonDetail.screen, timeout: 15)
        XCTAssertTrue(app.navigationBars["Priya"].waitForExistence(timeout: 5))
        app.waitFor(AX.Sharing.fakeInviteSheet, timeout: 15)
        app.element(AX.Sharing.fakeInviteSendAndAccept).press()
        app.waitForGone(AX.Sharing.fakeInviteSheet)
        Wait.value(app.waitFor(AX.Sharing.PersonDetail.status), equals: "Accepted", timeout: 30)
        // Anyone invited: the link can be copied, and the button says Manage Invitation… (board S-iPhone-Person).
        app.waitFor(AX.Sharing.PersonDetail.copyLink)
        Wait.label(app.element(AX.Sharing.PersonDetail.invite), contains: "Manage Invitation")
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

    /// In Sam's detail a higher level applies at once, with no dialog; a lower one asks first, saying what Sam really
    /// loses (A at the audio level, with 💼 Work keeping it at the transcript level: only the audio), and changes the
    /// value only after Share Less. Not shared on A is a "share less" too, never "Stop sharing", since Work keeps it:
    /// the view words its prompt from Sam's effective levels (`ShareLevelPrompt`), not from the rule's own drop.
    @MainActor func testLoweringAsksAndRaisingAppliesAtOnce() {
        let app = launchSharing("owner")
        Wait.value(app.waitFor(AX.Sharing.person(0)), equals: "Accepted", timeout: 30)
        app.element(AX.Sharing.person(0)).press()
        app.waitFor(AX.Sharing.PersonDetail.screen)
        let a = app.waitFor(AX.Sharing.PersonDetail.item(1))
        Wait.value(a, equals: "Audio, transcript and summary")
        func choose(_ raw: String, _ title: String) {
            app.element(AX.Sharing.PersonDetail.item(1)).press()
            let byID = app.element(AX.Sharing.level(raw))
            let option = byID.waitForExistence(timeout: 3) ? byID : app.buttons[title].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5), "The level menu offers \(title)")
            option.press()
        }

        // Lower: asks, naming only what goes.
        choose("transcript", "Transcript and summary")
        XCTAssertTrue(app.staticTexts["Share less with Sam?"].waitForExistence(timeout: 5), "lowering asks first")
        XCTAssertTrue(app.staticTexts["Sam's copy loses the audio."].exists)
        Wait.value(app.element(AX.Sharing.PersonDetail.item(1)), equals: "Audio, transcript and summary")
        let confirm = app.element(AX.Sharing.PersonDetail.lowerConfirm)
        (confirm.waitForExistence(timeout: 3) ? confirm : app.buttons["Share Less"].firstMatch).press()
        Wait.value(app.element(AX.Sharing.PersonDetail.item(1)), equals: "Transcript and summary", timeout: 10)

        // Raise: applies at once.
        choose("audio", "Audio, transcript and summary")
        Wait.value(app.element(AX.Sharing.PersonDetail.item(1)), equals: "Audio, transcript and summary", timeout: 10)
        XCTAssertFalse(app.staticTexts["Share less with Sam?"].exists, "a raise never asks")
        XCTAssertFalse(app.element(AX.Sharing.PersonDetail.lowerConfirm).exists)

        // Not shared on A: Work keeps it at the transcript level, so only the audio goes ("Share less", never "Stop
        // sharing"). After Share Less, A's own rule is gone and Work is Sam's only rule.
        choose("none", "Not shared")
        XCTAssertTrue(app.staticTexts["Share less with Sam?"].waitForExistence(timeout: 5), "Work keeps A: shared less")
        XCTAssertTrue(app.staticTexts["Sam's copy loses the audio. Still shared through 💼 Work."].exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Stop sharing'")).firstMatch.exists,
                       "nothing is removed from Sam's devices")
        let lessAgain = app.element(AX.Sharing.PersonDetail.lowerConfirm)
        (lessAgain.waitForExistence(timeout: 3) ? lessAgain : app.buttons["Share Less"].firstMatch).press()
        app.waitForGone(AX.Sharing.PersonDetail.item(1))
        Wait.label(app.element(AX.Sharing.PersonDetail.item(0)), contains: "💼 Work")
        Wait.value(app.element(AX.Sharing.PersonDetail.item(0)), equals: "Transcript and summary")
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
    // MARK: M23: the share sheet, markers and removal prompts

    /// The owner scenario on home (automatic summaries off, so the rows keep their seeded titles).
    @MainActor private func launchOwnerHome(_ scenario: String = "owner") -> XCUIApplication {
        let app = UITestApp.launch(seed: "library",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": scenario, "TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_TOAST_HOLD": "8"])
        app.portBWaitForHome()
        app.waitFor(AX.Home.rowStatus(2), timeout: 20)
        return app
    }

    /// A confirmation dialog's or alert's button, by identifier or title (iOS 27 does not always carry the id).
    @MainActor private func confirm(_ app: XCUIApplication, _ id: String, _ title: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let byID = app.buttons.matching(identifier: id).firstMatch
        let button = byID.waitForExistence(timeout: 3) ? byID : app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "No button \(title)", file: file, line: line)
        button.press()
    }

    /// A static text that begins with `prefix` (dialogs and alerts with a recording's title in them).
    @MainActor private func text(_ app: XCUIApplication, beginningWith prefix: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// The tag picker's row for a tag, by its title (the rows read the title; the emoji is drawn).
    @MainActor private func tagOption(_ app: XCUIApplication, _ title: String,
                                      file: StaticString = #filePath, line: UInt = #line) -> (XCUIElement, Int) {
        for i in 0..<10 {
            let row = app.element(AX.Tags.option(i))
            guard row.waitForExistence(timeout: i == 0 ? 5 : 1) else { break }
            if row.label == title { return (row, i) }
        }
        XCTFail("No tag row \(title)", file: file, line: line)
        return (app.element(AX.Tags.option(0)), 0)
    }

    /// The share sheet's row for a person, by the name its label starts with ("Sam, Paired · …"); the rows are
    /// ordered paired, invited, not invited, paused, so a person's index moves when they accept.
    @MainActor private func sharePerson(_ app: XCUIApplication, _ name: String,
                                        file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        for i in 0..<8 {
            let row = app.element(AX.Share.person(i))
            guard row.waitForExistence(timeout: i == 0 ? 10 : 2) else { break }
            if row.label.hasPrefix("\(name), ") { return row }
        }
        XCTFail("No \(name) in the share sheet", file: file, line: line)
        return app.element(AX.Share.person(0))
    }

    /// From an open Manage tags, Work's Share… (its swipe action), and waits for the share sheet.
    @MainActor private func shareWork(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let (work, i) = tagOption(app, "Work", file: file, line: line)
        work.swipeLeft()
        let shareByID = app.buttons.matching(identifier: AX.Tags.optionShare(i)).firstMatch
        (shareByID.waitForExistence(timeout: 2) ? shareByID : app.buttons["Share…"].firstMatch).press()
        app.waitFor(AX.Share.sheet, file: file, line: line)
    }

    /// Home's rows say who they are shared with (VoiceOver's ", shared with Sam." on A, ", shared with Sam and
    /// Alex." on B, nothing on C), read from the row's summary element (`sharing-ui.md` "Markers"; restored in tranche
    /// 3b). No row draws a shared glyph.
    @MainActor func testRowsSayWhoTheyAreSharedWith() {
        let app = launchOwnerHome()
        Wait.label(app.element(AX.Home.rowStatus(0)), contains: "shared with Sam.", timeout: 20)
        Wait.label(app.element(AX.Home.rowStatus(1)), contains: "shared with Sam and Alex.")
        XCTAssertFalse(app.element(AX.Home.rowStatus(2)).label.contains("shared with"), "C is shared with nobody")
    }

    /// Manage tags (home's ⋯) marks 💼 Work as shared and its Share… opens the share sheet for the tag: Sam has it at
    /// the transcript level, Alex nothing yet (waiting to accept). Unticking Sam asks, naming the one recording that
    /// goes (A stays through its own rule); ticking Alex shares the tag with him without asking. (The old sheet's
    /// per-person level menu is the new sheet's ticks and one level: `contact-sharing.md` "The share sheet".)
    @MainActor func testShareATagFromManageTags() {
        let app = launchOwnerHome()
        app.portBManageTags()
        let (work, _) = tagOption(app, "Work")
        Wait.until(work, "value CONTAINS %@", "shared", timeout: 5, "💼 Work shares recordings")
        let (ideas, _) = tagOption(app, "Ideas")
        XCTAssertFalse((ideas.value as? String ?? "").contains("shared"), "💡 Ideas shares nothing")

        shareWork(app)
        Wait.label(app.waitFor(AX.Share.title), contains: "💼 Work")
        Wait.value(app.element(AX.Share.level), equals: "transcript")
        // Alex has not accepted: the owner's first pass reads that.
        let sam = sharePerson(app, "Sam")
        Wait.value(sam, equals: "paired, ticked", timeout: 30)
        Wait.label(sam, contains: "Has the transcript")
        let alex = sharePerson(app, "Alex")
        Wait.value(alex, equals: "invited", timeout: 30)
        Wait.label(alex, contains: "Invited · gets it once Alex accepts")

        // Unticking Sam asks: B goes, A stays through its own rule at the audio level.
        app.element(AX.Share.personCheck(0)).press()
        Wait.value(sharePerson(app, "Sam"), equals: "paired")
        Wait.label(sharePerson(app, "Sam"), contains: "removed when you share")
        Wait.value(app.element(AX.Share.button), equals: "Stop Sharing")
        app.element(AX.Share.button).press()
        XCTAssertTrue(app.staticTexts["Stop sharing “💼 Work” with Sam?"].waitForExistence(timeout: 5),
                      "Taking Work from Sam asks")
        XCTAssertTrue(app.staticTexts["1 of the 2 recordings tagged 💼 Work is removed from Sam's devices. The other is still shared another way."].exists)
        XCTAssertTrue(app.element(AX.Share.sheet).exists, "nothing changes before Stop Sharing")
        confirm(app, AX.Share.confirm, "Stop Sharing")
        app.waitForGone(AX.Share.sheet, timeout: 15)

        // Opened again: Sam no longer has Work; ticking Alex shares it with him at once, without asking.
        shareWork(app)
        Wait.value(sharePerson(app, "Sam"), equals: "paired", timeout: 10)
        sharePerson(app, "Alex").press()
        Wait.value(sharePerson(app, "Alex"), equals: "invited, ticked")
        Wait.value(app.element(AX.Share.button), equals: "Share with Alex")
        Wait.label(app.waitFor(AX.Share.note), contains: "Alex gets it after accepting the invitation.")
        app.element(AX.Share.button).press()
        XCTAssertFalse(app.element(AX.Share.confirm).waitForExistence(timeout: 2), "a share never asks")
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Shared with Alex")
        shareWork(app)
        Wait.value(sharePerson(app, "Alex"), equals: "invited, ticked", timeout: 10)
        Wait.label(sharePerson(app, "Alex"), contains: "Invited · gets the transcript once Alex accepts")
        app.element(AX.Share.cancel).press()
        app.waitForGone(AX.Share.sheet)
    }

    /// Taking 💼 Work off B asks first (Sam gets B only through it) in all three untag paths: the tag picker from the
    /// row's swipe and from its menu's Tags… (Cancel keeps it) and the transcript's tag chip (Remove Tag takes it off).
    /// Taking it off A asks nothing: A's own rule keeps Sam's copy. (The old row menu's Tags submenu toggled tags in
    /// the menu itself; home's menu opens the same picker.)
    @MainActor func testUntaggingASharedRecordingAsks() {
        let app = launchOwnerHome()
        app.portBOpenTagPicker(row: 1)
        let (work, _) = tagOption(app, "Work")
        Wait.until(work, "isSelected == true", timeout: 5, "B carries Work")
        work.press()
        let question = text(app, beginningWith: "Removing 💼 Work stops sharing “")
        XCTAssertTrue(question.waitForExistence(timeout: 5), "Untagging asks first")
        XCTAssertTrue(question.label.hasSuffix("” with Sam."), "Only Sam loses B: \(question.label)")
        app.alerts.buttons["Cancel"].firstMatch.press()
        Wait.until(tagOption(app, "Work").0, "isSelected == true", timeout: 5, "Cancel keeps the tag")
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)

        // A: Sam keeps it through A's own rule, so its tag comes off at once.
        app.portBOpenTagPicker(row: 0)
        let (aWork, _) = tagOption(app, "Work")
        aWork.press()
        Wait.until(tagOption(app, "Work").0, "isSelected == false", timeout: 5, "No question for A")
        XCTAssertFalse(text(app, beginningWith: "Removing 💼 Work").exists)
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)

        // The row menu's Tags…: taking Work off B asks too (Cancel keeps it).
        app.portBRowMenu(1, choose: AX.Home.RowMenu.tags, title: "Tags…")
        app.waitFor(AX.Tags.sheet)
        tagOption(app, "Work").0.press()
        XCTAssertTrue(text(app, beginningWith: "Removing 💼 Work stops sharing “").waitForExistence(timeout: 5),
                      "The row menu's picker asks first")
        app.alerts.buttons["Cancel"].firstMatch.press()
        Wait.until(tagOption(app, "Work").0, "isSelected == true", timeout: 5, "Cancel keeps the tag")
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)
        // B still carries Work, and is still shared (the row's summary goes on to say with whom).
        Wait.label(app.element(AX.Home.rowStatus(1)), contains: ", tagged Ideas, Work, shared with Sam and Alex.")

        // The transcript's tag chip: Remove Tag asks, then takes it off.
        app.portBOpenRow(1)
        // The chips are in display order (💡 Ideas before 💼 Work): find Work's by its label.
        app.waitFor(AX.Transcript.tag(0))
        let workChip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@",
                                                        "transcript.tag.", "Tag, Work")).firstMatch
        XCTAssertTrue(workChip.waitForExistence(timeout: 5), "B's header shows 💼 Work")
        workChip.press(forDuration: 1.2)
        let remove = app.buttons["Remove tag"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "The chip's menu offers Remove tag")
        remove.press()
        XCTAssertTrue(text(app, beginningWith: "Removing 💼 Work stops sharing “").waitForExistence(timeout: 5))
        confirm(app, AX.Sharing.untagConfirm, "Remove Tag")
        Wait.check(app.element(AX.Transcript.tags), "Work is off B") { _ in
            !workChip.exists
        }
        // Only Alex's own rule shares B now.
        Wait.label(app.waitFor(AX.Transcript.sharedLine), contains: "Shared with Alex")
        XCTAssertFalse(app.element(AX.Transcript.sharedLine).label.contains("Sam"))
    }

    /// The row menu's Share… on C (shared with nobody) opens the sheet, Sam and Alex unticked; Add Person… there makes
    /// Priya, ticked; Share starts her invitation (the fake sheet) and gives her C at the transcript level; once she
    /// accepts, the sheet shows her paired with the transcript. (The old sheet's "Sent" and the row's "shared with
    /// Priya." have no counterpart: see `testRowsSayWhoTheyAreSharedWith`.)
    @MainActor func testShareOneRecordingFromTheRowMenuAddingANewPerson() {
        let app = launchOwnerHome()
        let c = app.waitFor(AX.Home.rowTitle(2)).label
        app.portBRowMenu(2, choose: AX.Home.RowMenu.share, title: "Share…")
        app.waitFor(AX.Share.sheet)
        Wait.label(app.waitFor(AX.Share.title), contains: c)
        Wait.value(app.element(AX.Share.level), equals: "transcript")
        Wait.value(sharePerson(app, "Sam"), equals: "paired", timeout: 30)
        Wait.value(sharePerson(app, "Alex"), equals: "invited", timeout: 30)
        Wait.enabled(app.element(AX.Share.button), false)

        app.scrollTo(AX.Share.addPerson).press()
        let name = app.waitFor(AX.Sharing.AddPerson.name)
        name.press()
        name.typeText("Priya")
        app.element(AX.Sharing.AddPerson.create).press()
        app.waitForGone(AX.Sharing.AddPerson.sheet, timeout: 10)

        let priya = sharePerson(app, "Priya")
        Wait.value(priya, equals: "notInvited, ticked")
        Wait.value(app.element(AX.Share.button), equals: "Share with Priya")
        Wait.label(app.element(AX.Share.note), contains: "Priya gets an invite first.")
        app.element(AX.Share.button).press()
        app.waitFor(AX.Sharing.fakeInviteSheet, timeout: 15)
        app.element(AX.Sharing.fakeInviteSendAndAccept).press()
        app.waitForGone(AX.Sharing.fakeInviteSheet)
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Shared with Priya")

        // Opened again once the owner's pass has read her acceptance: Priya has C at the transcript level.
        app.portBRowMenu(2, choose: AX.Home.RowMenu.share, title: "Share…")
        app.waitFor(AX.Share.sheet)
        Wait.value(sharePerson(app, "Priya"), equals: "paired, ticked", timeout: 30)
        Wait.label(sharePerson(app, "Priya"), contains: "Has the transcript")
    }

    /// A's sharing line names Sam; a tap opens the sheet at Sam's own level, the audio; moving it to the transcript
    /// asks, saying only the audio goes, and applies after Share Less. (The old sheet's "Also shared through 💼 Work:
    /// Transcript and summary" under Sam has no counterpart: the new sheet names a tag only for someone who has the
    /// recording through it alone.)
    @MainActor func testTranscriptSharedLineOpensTheSheetAndLoweringAsks() {
        let app = launchOwnerHome()
        app.portBOpenRow(0)
        let line = app.waitFor(AX.Transcript.sharedLine)
        Wait.label(line, contains: "Shared with Sam")
        XCTAssertFalse(line.label.contains("Alex"), "Alex gets B only")
        line.press()

        app.waitFor(AX.Share.sheet)
        Wait.value(app.waitFor(AX.Share.level), equals: "audio")
        let sam = sharePerson(app, "Sam")
        Wait.value(sam, equals: "paired, ticked", timeout: 30)
        Wait.label(sam, contains: "Has the audio")
        Wait.value(sharePerson(app, "Alex"), equals: "invited")

        app.element(AX.Share.levelOption("transcript")).press()
        Wait.value(app.element(AX.Share.level), equals: "transcript")
        Wait.label(sharePerson(app, "Sam"), contains: "changes to the transcript when you share")
        Wait.value(app.element(AX.Share.button), equals: "Update Sharing")
        app.element(AX.Share.button).press()
        XCTAssertTrue(app.staticTexts["Share less with Sam?"].waitForExistence(timeout: 5), "lowering asks first")
        XCTAssertTrue(app.staticTexts["Sam's copy loses the audio."].exists)
        XCTAssertTrue(app.element(AX.Share.sheet).exists, "nothing changes before Share Less")
        confirm(app, AX.Share.confirm, "Share Less")
        app.waitForGone(AX.Share.sheet, timeout: 15)
        Wait.label(app.waitFor(AX.Share.toast, timeout: 10), contains: "Sharing updated")
        Wait.label(app.waitFor(AX.Transcript.sharedLine), contains: "Shared with Sam")

        // Opened again: Sam's own rule is at the transcript level now.
        app.element(AX.Transcript.sharedLine).press()
        app.waitFor(AX.Share.sheet)
        Wait.value(app.waitFor(AX.Share.level), equals: "transcript", timeout: 10)
        Wait.label(sharePerson(app, "Sam"), contains: "Has the transcript")
    }

    /// With sync off the entries still open the sheet, which says why and still shows who has what: the level, the
    /// ticks and Add Person… are disabled under the sync-needed line. Its Open iCloud Settings shows the iCloud page,
    /// also from a tag's sheet over Manage tags (the tag picker closes too, so the page is not pushed under it).
    @MainActor func testShareSheetWithSyncOffIsReadOnly() {
        let app = launchOwnerHome("ownerSyncOff")
        app.portBRowMenu(0, choose: AX.Home.RowMenu.share, title: "Share…")
        app.waitFor(AX.Share.sheet)
        Wait.label(app.waitFor(AX.Share.syncNeeded), contains: "Turn on Sync with iCloud to share recordings.")
        let sam = sharePerson(app, "Sam")
        Wait.value(sam, equals: "paused, ticked")
        Wait.label(sam, contains: "Paused · has the audio")
        Wait.enabled(sam, false)
        Wait.enabled(sharePerson(app, "Alex"), false)
        Wait.enabled(app.element(AX.Share.levelOption("summary")), false)
        Wait.enabled(app.element(AX.Share.addPerson), false)
        Wait.enabled(app.element(AX.Share.button), false)
        XCTAssertTrue(app.element(AX.Share.openICloud).exists, "the way to turn sync on")
        app.element(AX.Share.cancel).press()
        app.waitForGone(AX.Share.sheet)

        app.portBManageTags()
        shareWork(app)
        app.waitFor(AX.Share.openICloud).press()
        app.waitForGone(AX.Share.sheet)
        app.waitForGone(AX.Tags.sheet)
        app.waitFor(AX.Sync.master)
        XCTAssertTrue(app.navigationBars["iCloud"].exists, "the iCloud page is in front")
    }

    /// Deleting B asks with the people who lose their copy; deleting C, shared with nobody, does not name anyone.
    @MainActor func testDeleteConfirmationNamesWhoLosesIt() {
        let app = launchOwnerHome()
        app.portBSwipeDelete(row: 2)
        let plain = text(app, beginningWith: "The transcript and its audio are removed")
        XCTAssertTrue(plain.waitForExistence(timeout: 5))
        XCTAssertFalse(plain.label.contains("It's also removed"), "C is shared with nobody: \(plain.label)")
        app.waitFor(AX.Home.deleteConfirm).press()
        app.assertCount(2, of: AX.Home.rowStatus)

        app.portBSwipeDelete(row: 1)
        let message = text(app, beginningWith: "The transcript and its audio are removed")
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(message.label.hasSuffix(" It's also removed from Sam and Alex's devices."), message.label)
        app.waitFor(AX.Home.deleteConfirm).press()
        app.assertCount(1, of: AX.Home.rowStatus)
    }

    /// Remove iCloud Copy names how many people lose what they were sent (Sam and Alex: both invited, so both have
    /// a zone; someone never invited would not count).
    @MainActor func testRemoveICloudCopyNamesThePeople() {
        let app = launchSharing("owner")
        // The count reads the people's zones, which the owner's first pass records.
        Wait.value(app.waitFor(AX.Sharing.person(0)), equals: "Accepted", timeout: 30)
        Wait.value(app.element(AX.Sharing.person(1)), equals: "Invited", timeout: 20)
        app.portBBackToSettingsRoot()
        app.portBOpenSettingsStep("icloud")
        Wait.label(app.waitFor(AX.Sync.status, timeout: 20), contains: "Up to date", timeout: 30)
        app.scrollTo(AX.Sync.removeCloud).press()
        let message = text(app, beginningWith: "Transcripts, summaries, audio and voices are deleted from iCloud")
        XCTAssertTrue(message.waitForExistence(timeout: 5), "The remove dialog")
        XCTAssertTrue(message.label.hasSuffix(" This also stops sharing with 2 people. They lose the recordings you shared."),
                      message.label)
    }
}
