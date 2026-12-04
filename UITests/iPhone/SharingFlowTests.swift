import XCTest

/// Settings → Sharing on the iPhone (`sharing-ui.md` "Owner screens"), over the fake iCloud's sharing scenarios
/// (`TRANSCRIBE_SHARING`; never CloudKit). `owner`: the `library` seed with sync on, Sam accepted (💼 Work at the
/// transcript level, A at the audio level), Alex invited (B at the summary level). The invitation is the in-app fake
/// sheet: XCUITest cannot drive the system's sharing UI. M23 adds the share sheet, the markers and the prompts that
/// name who loses a copy. Cards in the `library` seed: 0 is A (Sam: its own rule at the audio level, and 💼 Work), 1 is
/// B (Sam through 💼 Work, Alex its own rule at the summary level), 2 is C (shared with nobody).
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

    /// The owner scenario on the Library (automatic summaries off, so the rows keep their seeded titles).
    @MainActor private func launchOwnerLibrary() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "owner", "TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.Library.card(2), timeout: 20)
        return app
    }

    /// Picks a level in an open level menu, by its identifier or its title.
    @MainActor private func pickLevel(_ app: XCUIApplication, _ raw: String, _ title: String,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let byID = app.element(AX.Sharing.level(raw))
        let option = byID.waitForExistence(timeout: 3) ? byID : app.buttons[title].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "The level menu offers \(title)", file: file, line: line)
        option.press()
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

    /// Opens a Library row's context menu and chooses an item by identifier or title.
    @MainActor private func rowMenu(_ app: XCUIApplication, card i: Int, _ id: String, _ title: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        app.waitFor(AX.Library.card(i), file: file, line: line).press(forDuration: 1.2)
        let byID = app.buttons.matching(identifier: id).firstMatch
        let item = byID.waitForExistence(timeout: 3) ? byID : app.buttons[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The row menu offers \(title)", file: file, line: line)
        item.press()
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

    /// The Library rows say who they are shared with (VoiceOver's ", shared with Sam", read from the row's summary
    /// element); Manage tags marks 💼 Work as shared and its Share… opens the share sheet for the tag, where a raise
    /// applies at once and Not shared asks, naming the one recording that goes (A stays through its own rule).
    @MainActor func testShareATagFromManageTags() {
        let app = launchOwnerLibrary()
        Wait.label(app.element(AX.Library.cardStatus(0)), contains: "shared with Sam.")
        Wait.label(app.element(AX.Library.cardStatus(1)), contains: "shared with Sam and Alex.")
        XCTAssertFalse(app.element(AX.Library.cardStatus(2)).label.contains("shared with"), "C is shared with nobody")

        app.openLibraryTitleMenu()
        let byID = app.element(AX.Library.TitleMenu.manageTags)
        (byID.waitForExistence(timeout: 3) ? byID : app.buttons["Manage tags…"].firstMatch).press()
        app.waitFor(AX.Tags.sheet)
        let (work, i) = tagOption(app, "Work")
        Wait.until(work, "value CONTAINS %@", "shared", timeout: 5, "💼 Work shares recordings")
        let (ideas, _) = tagOption(app, "Ideas")
        XCTAssertFalse((ideas.value as? String ?? "").contains("shared"), "💡 Ideas shares nothing")

        work.swipeLeft()
        let shareByID = app.buttons.matching(identifier: AX.Tags.optionShare(i)).firstMatch
        (shareByID.waitForExistence(timeout: 2) ? shareByID : app.buttons["Share…"].firstMatch).press()
        app.waitFor(AX.Sharing.sheet)
        XCTAssertTrue(app.navigationBars["Share “💼 Work”"].waitForExistence(timeout: 5), "The sheet names the tag")
        let sam = app.waitFor(AX.Sharing.sheetPerson(0))
        Wait.label(sam, contains: "Sam")
        Wait.value(sam, equals: "Transcript and summary")
        let alex = app.element(AX.Sharing.sheetPerson(1))
        Wait.label(alex, contains: "Alex")
        Wait.value(alex, equals: "Not shared")
        // Alex has not accepted: the owner's first pass reads that.
        Wait.label(app.waitFor(AX.Sharing.sheetPersonStatus(1), timeout: 30), contains: "Waiting for Alex to accept.")

        // A raise applies at once.
        alex.press()
        pickLevel(app, "summary", "Summary only")
        Wait.value(app.element(AX.Sharing.sheetPerson(1)), equals: "Summary only")
        XCTAssertFalse(app.element(AX.Sharing.unshareConfirm).exists, "a raise never asks")

        // Not shared for Sam asks: B goes, A stays through its own rule at the audio level.
        app.element(AX.Sharing.sheetPerson(0)).press()
        pickLevel(app, "none", "Not shared")
        XCTAssertTrue(app.staticTexts["Stop sharing “💼 Work” with Sam?"].waitForExistence(timeout: 5), "Not shared asks")
        XCTAssertTrue(app.staticTexts["1 of the 2 recordings tagged 💼 Work is removed from Sam's devices. The other is still shared another way."].exists)
        Wait.value(app.element(AX.Sharing.sheetPerson(0)), equals: "Transcript and summary")
        confirm(app, AX.Sharing.unshareConfirm, "Stop Sharing")
        Wait.value(app.element(AX.Sharing.sheetPerson(0)), equals: "Not shared", timeout: 10)

        app.element(AX.Sharing.sheetDone).press()
        app.waitForGone(AX.Sharing.sheet)
    }

    /// Taking 💼 Work off B asks first (Sam gets B only through it) in all three untag paths: the tag picker and the row
    /// menu's Tags submenu (Cancel keeps it) and the transcript's tag chip (Remove Tag takes it off). Taking it off A
    /// asks nothing: A's own rule keeps Sam's copy.
    @MainActor func testUntaggingASharedRecordingAsks() {
        let app = launchOwnerLibrary()
        app.openTagPicker(fromCard: 1)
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
        app.openTagPicker(fromCard: 0)
        let (aWork, _) = tagOption(app, "Work")
        aWork.press()
        Wait.until(tagOption(app, "Work").0, "isSelected == false", timeout: 5, "No question for A")
        XCTAssertFalse(text(app, beginningWith: "Removing 💼 Work").exists)
        app.waitFor(AX.Tags.done).press()
        app.waitForGone(AX.Tags.sheet)

        // The row menu's Tags submenu: taking Work off B asks too (Cancel keeps it).
        app.waitFor(AX.Library.card(1)).press(forDuration: 1.2)
        let tagsMenu = app.buttons["Tags"].firstMatch
        XCTAssertTrue(tagsMenu.waitForExistence(timeout: 5), "The row menu offers Tags")
        tagsMenu.press()
        let workToggle = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Work")).firstMatch
        XCTAssertTrue(workToggle.waitForExistence(timeout: 5), "The Tags submenu lists Work")
        workToggle.press()
        XCTAssertTrue(text(app, beginningWith: "Removing 💼 Work stops sharing “").waitForExistence(timeout: 5),
                      "The row menu's toggle asks first")
        app.alerts.buttons["Cancel"].firstMatch.press()
        Wait.label(app.element(AX.Library.cardStatus(1)), contains: "Work")

        // The transcript's tag chip: Remove Tag asks, then takes it off.
        app.openCard(1)
        app.waitFor(AX.Transcript.screen)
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

    /// The row menu's Share with… on C (shared with nobody) opens the sheet; Add Person… there makes Priya, gives her
    /// "Transcript and summary" for C, and starts her invitation (the fake sheet); once she accepts, the owner's pass
    /// sends C and her row says Sent. C's row then says it is shared with Priya.
    @MainActor func testShareOneRecordingFromTheRowMenuAddingANewPerson() {
        let app = launchOwnerLibrary()
        rowMenu(app, card: 2, AX.Library.rowMenuShareWith, "Share with…")
        app.waitFor(AX.Sharing.sheet)
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", "Share “")).firstMatch
            .waitForExistence(timeout: 5), "The sheet names the recording")
        Wait.value(app.waitFor(AX.Sharing.sheetPerson(0)), equals: "Not shared")
        Wait.value(app.element(AX.Sharing.sheetPerson(1)), equals: "Not shared")

        app.element(AX.Sharing.sheetAddPerson).press()
        let name = app.waitFor(AX.Sharing.AddPerson.name)
        name.press()
        name.typeText("Priya")
        app.element(AX.Sharing.AddPerson.create).press()
        app.waitFor(AX.Sharing.fakeInviteSheet, timeout: 15)
        app.element(AX.Sharing.fakeInviteSendAndAccept).press()
        app.waitForGone(AX.Sharing.fakeInviteSheet)

        let priya = app.waitFor(AX.Sharing.sheetPerson(2))
        Wait.label(priya, contains: "Priya")
        Wait.value(priya, equals: "Transcript and summary")
        Wait.label(app.waitFor(AX.Sharing.sheetPersonStatus(2), timeout: 30), equals: "Sent", timeout: 30)
        XCTAssertFalse(app.element(AX.Sharing.sheetPersonInvite(2)).exists, "Priya is invited")

        app.element(AX.Sharing.sheetDone).press()
        app.waitForGone(AX.Sharing.sheet)
        Wait.label(app.element(AX.Library.cardStatus(2)), contains: "shared with Priya.")
    }

    /// A's sharing line names Sam; a tap opens the sheet, where Sam's own rule shows with "Also shared through 💼
    /// Work"; lowering it asks, saying only the audio goes, and applies after Share Less.
    @MainActor func testTranscriptSharedLineOpensTheSheetAndLoweringAsks() {
        let app = launchOwnerLibrary()
        app.openCard(0)
        app.waitFor(AX.Transcript.screen)
        let line = app.waitFor(AX.Transcript.sharedLine)
        Wait.label(line, contains: "Shared with Sam")
        XCTAssertFalse(line.label.contains("Alex"), "Alex gets B only")
        line.press()

        app.waitFor(AX.Sharing.sheet)
        let sam = app.waitFor(AX.Sharing.sheetPerson(0))
        Wait.value(sam, equals: "Audio, transcript and summary")
        Wait.label(app.waitFor(AX.Sharing.sheetPersonVia(0)), equals: "Also shared through 💼 Work: Transcript and summary")
        Wait.value(app.element(AX.Sharing.sheetPerson(1)), equals: "Not shared")
        XCTAssertFalse(app.element(AX.Sharing.sheetPersonVia(1)).exists, "Alex has no tag sharing A")

        sam.press()
        pickLevel(app, "transcript", "Transcript and summary")
        XCTAssertTrue(app.staticTexts["Share less with Sam?"].waitForExistence(timeout: 5), "lowering asks first")
        XCTAssertTrue(app.staticTexts["Sam's copy loses the audio."].exists)
        Wait.value(app.element(AX.Sharing.sheetPerson(0)), equals: "Audio, transcript and summary")
        confirm(app, AX.Sharing.unshareConfirm, "Share Less")
        Wait.value(app.element(AX.Sharing.sheetPerson(0)), equals: "Transcript and summary", timeout: 10)

        app.element(AX.Sharing.sheetDone).press()
        app.waitForGone(AX.Sharing.sheet)
        Wait.label(app.waitFor(AX.Transcript.sharedLine), contains: "Shared with Sam")
    }

    /// With sync off the entries still open the sheet, which says why and still shows who has what: the level menus
    /// and Add Person… are disabled under the sync-needed line. Its Open iCloud Settings shows the iCloud page, also
    /// from a tag's sheet over Manage Tags (the tag picker closes too, so the page is not pushed under it).
    @MainActor func testShareSheetWithSyncOffIsReadOnly() {
        let app = UITestApp.launch(seed: "library",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "ownerSyncOff", "TRANSCRIBE_SUMMARIES": "off"])
        app.waitFor(AX.Library.card(2), timeout: 20)
        rowMenu(app, card: 0, AX.Library.rowMenuShareWith, "Share with…")
        app.waitFor(AX.Sharing.sheet)
        Wait.label(app.waitFor(AX.Sharing.sheetSyncNeeded), contains: "Turn on Sync with iCloud to share recordings.")
        let sam = app.waitFor(AX.Sharing.sheetPerson(0))
        Wait.value(sam, equals: "Audio, transcript and summary")
        Wait.enabled(sam, false)
        Wait.enabled(app.element(AX.Sharing.sheetPerson(1)), false)
        Wait.enabled(app.element(AX.Sharing.sheetAddPerson), false)
        XCTAssertTrue(app.element(AX.Sharing.sheetOpenICloud).exists, "the way to turn sync on")
        app.element(AX.Sharing.sheetDone).press()
        app.waitForGone(AX.Sharing.sheet)

        app.openLibraryTitleMenu()
        let manage = app.element(AX.Library.TitleMenu.manageTags)
        (manage.waitForExistence(timeout: 3) ? manage : app.buttons["Manage tags…"].firstMatch).press()
        app.waitFor(AX.Tags.sheet)
        let (work, i) = tagOption(app, "Work")
        work.swipeLeft()
        let shareByID = app.buttons.matching(identifier: AX.Tags.optionShare(i)).firstMatch
        (shareByID.waitForExistence(timeout: 2) ? shareByID : app.buttons["Share…"].firstMatch).press()
        app.waitFor(AX.Sharing.sheet)
        app.waitFor(AX.Sharing.sheetOpenICloud).press()
        app.waitForGone(AX.Sharing.sheet)
        app.waitForGone(AX.Tags.sheet)
        app.waitFor(AX.Sync.master)
        XCTAssertTrue(app.navigationBars["iCloud"].exists, "the iCloud page is in front")
    }

    /// Deleting B asks with the people who lose their copy; deleting C, shared with nobody, does not name anyone.
    @MainActor func testDeleteConfirmationNamesWhoLosesIt() {
        let app = launchOwnerLibrary()
        func swipeDelete(_ i: Int) {
            app.waitFor(AX.Library.card(i)).swipeLeft()
            let byID = app.element(AX.Library.cardDelete(i))
            (byID.waitForExistence(timeout: 2) ? byID : app.buttons["Delete"].firstMatch).press()
        }
        swipeDelete(2)
        let plain = text(app, beginningWith: "The transcript and its audio are removed")
        XCTAssertTrue(plain.waitForExistence(timeout: 5))
        XCTAssertFalse(plain.label.contains("It's also removed"), "C is shared with nobody: \(plain.label)")
        app.waitFor(AX.Library.deleteConfirm).press()
        app.assertCount(2, of: AX.Library.card)

        swipeDelete(1)
        let message = text(app, beginningWith: "The transcript and its audio are removed")
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(message.label.hasSuffix(" It's also removed from Sam and Alex's devices."), message.label)
        app.waitFor(AX.Library.deleteConfirm).press()
        app.assertCount(1, of: AX.Library.card)
    }

    /// Remove iCloud Copy names how many people lose what they were sent (Sam and Alex: both invited, so both have
    /// a zone; someone never invited would not count).
    @MainActor func testRemoveICloudCopyNamesThePeople() {
        let app = launchSharing("owner")
        // The count reads the people's zones, which the owner's first pass records.
        Wait.value(app.waitFor(AX.Sharing.person(0)), equals: "Accepted", timeout: 30)
        Wait.value(app.element(AX.Sharing.person(1)), equals: "Invited", timeout: 20)
        app.goBack()
        app.waitFor(AX.Settings.syncRow).press()
        Wait.label(app.waitFor(AX.Sync.status, timeout: 20), contains: "Up to date", timeout: 30)
        app.scrollTo(AX.Sync.removeCloud).press()
        let message = text(app, beginningWith: "Transcripts, summaries, audio and voices are deleted from iCloud")
        XCTAssertTrue(message.waitForExistence(timeout: 5), "The remove dialog")
        XCTAssertTrue(message.label.hasSuffix(" This also stops sharing with 2 people. They lose the recordings you shared."),
                      message.label)
    }
}
