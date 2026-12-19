import XCTest

/// Contacts on the iPhone (release 2, tranches 4.1 and 4.2; `contact-sharing.md`; boards SH-iPhone-Linked,
/// SH-iPhone-Contacts, T-iPhone-Name, SH-iPhone-ShareSheet), on the canvas seed with the fake address book
/// (`TRANSCRIBE_CONTACTS`, `FakeContacts`: Dana White, Karan Mehta, Karan Singh, Karanjit Dhillon, Priya Nair, Sam
/// Carter; never the simulator's Contacts). The fake picks from Transcribe's own list, never Apple's pickers.
final class ContactsRedesignTests: FlowTestCase {
    @MainActor private func launchOnPeople(contacts: String) -> XCUIApplication {
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_CONTACTS": contacts, "TRANSCRIBE_TOAST_HOLD": "8"])
        app.waitFor(AX.Tabs.people, timeout: 20).press()
        app.waitFor(AX.People.screen, timeout: 20)
        return app
    }

    /// Opens the voice at `i` in the Voices list (Liam 0, Karan 1, Mei 2, Priya 3, Sam 4).
    @MainActor private func openVoice(_ i: Int, in app: XCUIApplication) {
        app.scrollTo(AX.People.voice(i)).press()
        app.waitFor(AX.Person.screen)
    }

    /// Karan's voice linked to Karan Mehta: People puts the organisation first; the page's title is the contact's full
    /// name with the job title and organisation under it, then the Contact card with the number and the address, read
    /// from Contacts. The fake has no Apple contact view, so no Edit in Contacts….
    @MainActor func testALinkedVoiceShowsItsContact() {
        let app = launchOnPeople(contacts: "canvas-linked")
        Wait.label(app.scrollTo(AX.People.voice(1)), contains: "Northside Build · In ")
        openVoice(1, in: app)
        Wait.label(app.element(AX.Person.name), contains: "Karan Mehta")
        Wait.label(app.waitFor(AX.Person.contactDetail), contains: "Site lead · Northside Build")
        app.waitFor(AX.Person.contact)
        Wait.label(app.waitFor(AX.Person.contactPhone(0)), contains: "+61 412 555 018")
        Wait.label(app.element(AX.Person.contactPhone(0)), contains: "mobile")
        Wait.label(app.waitFor(AX.Person.contactEmail(0)), contains: "karan@northside.build")
        XCTAssertFalse(app.element(AX.Person.contactEdit).exists, "the fake has no Apple contact view")
        // The "Voice" heading went with the glass build of 2026-12-19: the samples are inside Advanced.
        app.scrollTo(AX.Person.advanced)
    }

    /// Edit → Unlink Contact: the voice keeps its name and the Contact card goes; Link a Contact… opens the list with the
    /// voice's name searched, and picking Karan Mehta links it again.
    @MainActor func testUnlinkThenLinkAgain() {
        let app = launchOnPeople(contacts: "canvas-linked")
        openVoice(1, in: app)
        app.waitFor(AX.Person.contact)
        app.element(AX.Person.edit).press()
        app.waitFor(AX.Person.contactUseName)
        app.waitFor(AX.Person.contactUnlink).press()
        Wait.label(app.waitFor(AX.Person.toast), contains: "Contact unlinked")
        app.waitForGone(AX.Person.contact)

        app.waitFor(AX.Person.contactLink).press()
        app.waitFor(AX.Contacts.picker)
        Wait.label(app.waitFor(AX.Contacts.pickerRow(0)), contains: "Karan Mehta")
        Wait.label(app.waitFor(AX.Contacts.pickerRow(1)), contains: "Karan Singh")
        XCTAssertFalse(app.element(AX.Contacts.pickerMore).exists, "full access offers no Choose More")
        app.element(AX.Contacts.pickerRow(0)).press()
        app.waitForGone(AX.Contacts.picker)
        Wait.label(app.waitFor(AX.Person.toast), contains: "Linked to Karan Mehta")
        app.waitFor(AX.Person.contact)
        app.element(AX.Person.editCancel).press()
        Wait.label(app.element(AX.Person.name), contains: "Karan Mehta")
    }

    /// The Name sheet's From Contacts… on "Speaker 4": picking Karanjit Dhillon fills "Karanjit" (no saved voice has
    /// that name); Save names the voice and links the contact, so the new voice's page shows the contact.
    @MainActor func testNameFromContactsLinksTheNewVoice() {
        let app = launchOnPeople(contacts: "canvas")
        app.waitFor(AX.People.unnamedRowName(1)).press()
        app.waitFor(AX.NameSpeaker.sheet)
        app.openNameSheetMoreOptions()   // From Contacts… is inside More options (glass build of 2026-12-19)
        app.scrollTo(AX.NameSpeaker.fromContacts).press()
        app.waitFor(AX.Contacts.picker)
        // The fake's list, by name: Dana White, Karan Mehta, Karan Singh, Karanjit Dhillon, Priya Nair, Sam Carter.
        Wait.label(app.waitFor(AX.Contacts.pickerRow(3)), contains: "Karanjit Dhillon")
        // At the medium detent row 3 sits just above the list's floating Search bar, and a tap at its centre landed on
        // the bar (G5). Raise the sheet to its full height first.
        app.element(AX.Contacts.picker).swipeUp(velocity: .slow)
        app.element(AX.Contacts.pickerRow(3)).press()
        app.waitForGone(AX.Contacts.picker)
        Wait.value(app.waitFor(AX.NameSpeaker.nameField), equals: "Karanjit")
        app.element(AX.NameSpeaker.saveButton).press()
        app.waitForGone(AX.NameSpeaker.sheet, timeout: 15)

        // Voices by name: Liam (You), Karan, Karanjit, …
        let row = app.scrollTo(AX.People.voice(2))
        Wait.value(row, equals: "Karanjit")
        Wait.label(row, contains: "Harbour Physio · In ")
        row.press()
        app.waitFor(AX.Person.screen)
        Wait.label(app.element(AX.Person.name), contains: "Karanjit Dhillon")
        Wait.label(app.waitFor(AX.Person.contactEmail(0)), contains: "karanjit@harbourphysio.example")
    }

    /// With Karan's name in the field, From Contacts… searches it; Cancel changes nothing.
    @MainActor func testTheListSearchesTheNameAndCancelChangesNothing() {
        let app = launchOnPeople(contacts: "canvas")
        app.waitFor(AX.People.unnamedRowName(0)).press()   // "Priya?": the field holds "Priya"
        app.waitFor(AX.NameSpeaker.sheet)
        app.openNameSheetMoreOptions()   // From Contacts… is inside More options (glass build of 2026-12-19)
        app.scrollTo(AX.NameSpeaker.fromContacts).press()
        app.waitFor(AX.Contacts.picker)
        Wait.label(app.waitFor(AX.Contacts.pickerRow(0)), contains: "Priya Nair")
        XCTAssertFalse(app.element(AX.Contacts.pickerRow(1)).exists, "only the contacts the search finds")
        app.element(AX.Contacts.pickerCancel).press()
        app.waitForGone(AX.Contacts.picker)
        Wait.value(app.waitFor(AX.NameSpeaker.nameField), equals: "Priya")
    }

    /// Contacts access denied: the pick says so, with Open Settings and Not Now.
    @MainActor func testDeniedAccessSaysSo() {
        let app = launchOnPeople(contacts: "denied")
        app.waitFor(AX.People.unnamedRowName(1)).press()
        app.waitFor(AX.NameSpeaker.sheet)
        app.openNameSheetMoreOptions()   // From Contacts… is inside More options (glass build of 2026-12-19)
        app.scrollTo(AX.NameSpeaker.fromContacts).press()
        app.waitFor(AX.Contacts.deniedOpenSettings)
        XCTAssertTrue(app.staticTexts["Contacts access is off. You can turn it on in Settings."].firstMatch.exists)
        app.element(AX.Contacts.deniedNotNow).press()
        app.waitForGone(AX.Contacts.deniedOpenSettings)
        XCTAssertFalse(app.element(AX.Contacts.picker).exists)
    }

    /// Never asked: the first pick asks (the fake grants full access), then the list opens.
    @MainActor func testTheFirstPickAsksForAccess() {
        let app = launchOnPeople(contacts: "ask")
        app.waitFor(AX.People.unnamedRowName(1)).press()
        app.waitFor(AX.NameSpeaker.sheet)
        app.openNameSheetMoreOptions()   // From Contacts… is inside More options (glass build of 2026-12-19)
        app.scrollTo(AX.NameSpeaker.fromContacts).press()
        app.waitFor(AX.Contacts.picker)
        app.waitFor(AX.Contacts.pickerRow(0))
    }

    /// The share sheet on the iPhone with Contacts and invites (release 2, `TRANSCRIBE_CONTACT_INVITES=1`): "In this
    /// recording" lists Karan (not linked to a contact) with Invite…, and "Add from Contacts…" opens the list. Invite
    /// itself is tranche 4.3 (`InviteContactTests`).
    @MainActor func testTheShareSheetOffersContacts() {
        let app = UITestApp.launch(seed: "canvas", route: "transcript:1", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "canvas", "TRANSCRIBE_SUMMARIES": "off",
                                                      "TRANSCRIBE_CONTACTS": "canvas", "TRANSCRIBE_CONTACT_INVITES": "1"])
        app.waitFor(AX.Transcript.sharedLine, timeout: 20).press()
        app.waitFor(AX.Share.sheet, timeout: 10)
        let speaker = app.scrollTo(AX.Share.speaker(0))
        Wait.label(speaker, contains: "Karan")
        Wait.label(speaker, contains: "not linked to a contact")
        app.scrollTo(AX.Share.addFromContacts).press()
        app.waitFor(AX.Contacts.picker)
        app.waitFor(AX.Contacts.pickerRow(0))
        app.element(AX.Contacts.pickerCancel).press()
        app.waitForGone(AX.Contacts.picker)
        app.waitFor(AX.Share.sheet)

        app.scrollTo(AX.Share.speakerInvite(0)).press()
        app.waitFor(AX.Contacts.picker)
        Wait.label(app.waitFor(AX.Contacts.pickerRow(0)), contains: "Karan Mehta")
        app.element(AX.Contacts.pickerRow(0)).press()
        app.waitForGone(AX.Contacts.picker)
        app.waitFor(AX.Share.sheet)
    }

    /// What a Release build ships (2026-12-17, `contact-sharing.md` "What ships when"): Contacts on a person without
    /// invites. With a fake address book and no `TRANSCRIBE_CONTACT_INVITES`, the share sheet has no "In this
    /// recording" and no "Add from Contacts…". Every other test here but `testTheShareSheetOffersContacts` runs this way,
    /// so the person page's contact and the Name sheet's From Contacts… are tested in the Release shape.
    @MainActor func testContactsWithoutInvitesOfferNoInvite() {
        let app = UITestApp.launch(seed: "canvas", route: "transcript:1", now: "2026-12-16T15:30:00+11:00",
                                   extraEnvironment: ["TRANSCRIBE_SHARING": "canvas", "TRANSCRIBE_SUMMARIES": "off",
                                                      "TRANSCRIBE_CONTACTS": "canvas"])
        app.waitFor(AX.Transcript.sharedLine, timeout: 20).press()
        app.waitFor(AX.Share.sheet, timeout: 10)
        // The sheet is built once Sam reads paired (as in `ShareSheetRedesignTests`).
        Wait.value(app.waitFor(AX.Share.person(0)), equals: "paired, ticked", timeout: 30)
        XCTAssertFalse(app.element(AX.Share.speaker(0)).exists, "In this recording is an invite: release 2")
        XCTAssertFalse(app.element(AX.Share.addFromContacts).exists, "Add from Contacts is an invite: release 2")
    }

    /// Without `TRANSCRIBE_CONTACTS` the run has no Contacts: no From Contacts… and no contact rows.
    @MainActor func testNoContactsMeansNoContactControls() {
        let app = UITestApp.launch(seed: "canvas", now: "2026-12-16T15:30:00+11:00")
        app.waitFor(AX.Tabs.people, timeout: 20).press()
        app.waitFor(AX.People.unnamedRowName(1), timeout: 20).press()
        app.waitFor(AX.NameSpeaker.sheet)
        app.openNameSheetMoreOptions()
        XCTAssertFalse(app.element(AX.NameSpeaker.fromContacts).exists)
    }
}
