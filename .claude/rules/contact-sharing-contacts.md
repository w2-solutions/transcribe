---
paths:
  - "Apps/Shared/Sources/Contacts/**"
  - "Apps/Shared/Sources/People/PersonContactCard.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Contacts.swift"
  - "TranscribeKit/Sources/TranscribeKit/Contacts/**"
  - "TranscribeKit/Sources/TranscribeKit/Features/ContactRules.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/InviteRecipient.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Contacts.swift"
  - "TranscribeKit/Sources/TranscribeFakes/FakeContacts.swift"
  - "TranscribeKit/Sources/TranscribeFakes/Seeds+Contacts.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/Contact*Tests.swift"
  - "UITests/iPhone/ContactsRedesignTests.swift"
---

# Contacts on a person, as built (release 2, tranches 4.1 and 4.2)

Built on 2026-12-16 on the branch `rd/t4-contacts` (off `claude/project-thread-s7gsb5`), written without a Swift compiler: nothing here has compiled or run. The decisions and the boards are in `contact-sharing.md` ("Release 2: Contacts", "Release 2: the person page with a contact"); Invite (tranche 4.3, `InviteContactView`) is built beside it by another agent and starts from the `inviteContact` seam below. Split out of `contact-sharing.md` because that file was near 31,000 characters with 4.3 still to add.

## What stays private

- A voice's contact is `VoiceProfile.contactIdentifier` only (V11, device only: in no sync group, the projector or the codec, so writing it queues nothing; pinned by `SyncSpaceFieldsTests.aVoicesContactIdentifierNeverSyncs` and `CKRecordCodecV11Tests`). Nothing else of a contact is ever stored: every name, organisation, job title, number and address on screen is read from Contacts when the view draws, through `ContactBook`, and dropped. Claude access reads none of it (nothing in `TranscribeMCP` reads `contactIdentifier`).
- Contacts is asked for access only at the user's first pick, never at launch. `NSContactsUsageDescription` (iPhone, `project.yml`): "Transcribe shows the name, company, phone numbers and email addresses of the contacts you link to voices, and helps you invite them to recordings you share. Contact details are read from Contacts each time and are never synced." It does not say "never sent": Invite (4.3) gives Apple an address to look up an Apple Account.
- The Mac has no Contacts (decision 6): `AppEnvironment.contacts` is nil there and every contact control is hidden.

## Kit (`TranscribeKit`)

- `Contacts/ContactsAccess.swift`: `ContactsAuthorization` (`notDetermined`, `limited`, `full`, `denied`), `ContactAddress` (label in words, value), `ContactCard` (identifier, given and family name, organisation, job title, phones, emails, thumbnail; never stored), and the main-actor protocol `ContactsAccess` (`authorization`, `requestAccess()`, `contact(identifier:)` (nil when deleted or outside a limited grant), `contacts(matching:)` (sorted by name), `usesSystemPicker`, `onChange`).
- `Contacts/ContactBook.swift`: `@Observable` `ContactBook` on `AppEnvironment.contacts`, over the access and the concrete `LibraryStore` (so `LibraryStoring` did not change). `revision` is bumped by `onChange` (Contacts changed), `requestAccess`, `link`, `unlink`; every read touches it, so a view that read a contact draws again when Contacts changes. `pickStep(query:)`, `card(identifier:)`, `card(for:)`, `contacts(matching:)`, `contactNames(for:)` (voice id → full name, for the share sheet's "Karan Mehta · in Contacts"), `profileID(forContact:)`, `link(_:toProfile:)`, `unlink(profile:)`, `contactsChanged()`.
- `Store/LibraryStore+Contacts.swift`: `setContact(_:forProfile:)` (nil or "" unlinks; **one contact per voice on a device**: another voice holding the identifier lets it go in the same save; saves only on a change) and `profileID(linkedTo:)`.
- `Features/InviteRecipient.swift`: the type agreed with 4.3, exactly `InviteRecipient { name, phone?, email?, contactIdentifier? }` (`Sendable, Hashable`, a memberwise public init with nil defaults).
- `Features/ContactRules.swift` (pure):
  - `ContactCard.fullName` (given + family, else organisation, else the first email, else the first phone), `shortName` (given name, else full), `detailLine` ("Site lead · Northside Build"; an organisation that is the full name is not repeated), `company`, `preferredPhone` (the first labelled mobile or iPhone, else the first).
  - `InviteRecipient.make(card:voiceName:)`: the voice's name when given, else the given name; `preferredPhone`; the first email; the identifier.
  - `ContactPickStep.decide(authorization:usesSystemPicker:accessibleMatches:)`: never asked → `askAccess`; denied → `denied`; full → `systemPicker` (the fake: `list`); limited → Transcribe's own `list(offersMore: true)` when contacts already chosen for Transcribe match the search, else Apple's `accessPicker` (the fake: `list(offersMore: false)`). `ContactPickOutcome.afterAccessPicker`: none → nothing, one → picked, several → chosen from the list.
  - `ContactNaming.fieldName(for:voices:)`: a saved voice already linked to the contact → its name (it is that person); else the given name, or the full name when another saved voice has that given name (case and accents aside). `voiceToLink(savedProfileID:fieldName:pickedName:)`: the voice Save named, only while the field still holds the picked name.
  - `PersonContactSection.make(card:voiceName:)`: title (full name, else the voice's), subtitle (`detailLine`), rows (phones then emails, indexed per kind, `spoken` "+61 412 555 018, mobile"), `useAsName` (the full name when it differs from the voice's name).
  - `PersonSharingSection.make(personID:name:status:items:acceptedOn:)`: items with `SharingCopy.level` and a state (Waiting, Not sent, Paused; none once paired), the line (`ContactCopy.waitingLine`, `pairedLine` with "since 2 Dec" only when a date is known (never today), `SharingCopy.inviteLine`, `pausedLine`), the action (`sendAgain` "Send Invite Again…" while invited, `invite` "Invite Karan…" when never invited).
  - `ContactCopy`: every string of this file.

## Fakes and seed

- `TranscribeFakes/FakeContacts.swift`: `FakeContacts` (`usesSystemPicker` false, so a pick shows Transcribe's own list; `edit`, `delete` and `onChange` as Contacts would; `requests` counted), the address book `canvasPeople` with ids `FakeContacts.ID.*` (Karan Mehta, Site lead at Northside Build, mobile +61 412 555 018, work karan@northside.build; Karan Singh; Karanjit Dhillon at Harbour Physio; Priya Nair, Physiotherapist at Harbour Physio, work then mobile; Sam Carter; Dana White), and `FakeContactsScenario` from **`TRANSCRIBE_CONTACTS`**: `canvas` (full access), `canvas-linked` (also the canvas voice Karan linked to Karan Mehta, by `Seeds.linkCanvasContacts` in `Seeds+Contacts.swift` after the seed), `ask` (not asked; asking grants full), `limited` (Karan Mehta only), `denied`.
- `Composition.contactsAccess(config:)`: iPhone only; in a DEBUG UI-test or fake-engine run the scenario's fake, or **no contacts at all when `TRANSCRIBE_CONTACTS` is unset** (so release 1's tests see no contact controls and the simulator's Contacts are never read); otherwise `SystemContacts`. The seeder links Karan for `canvas-linked`.

## App (`Apps/Shared/Sources/Contacts/`, `People/PersonContactCard.swift`)

- `SystemContacts` (`#if os(iOS)`): `CNContactStore`, the keys shown only, `CNContactStoreDidChange` → `onChange`, labels through `CNLabeledValue.localizedString(forLabel:)`, `.limited` read as limited, restricted as denied; an empty search lists at most 500 contacts.
- `ContactPicker.swift`: `View.contactPicker(_ request: Binding<ContactPickRequest?>, onPick:)`, one modifier for every pick. Never asked: iOS asks, then the pick goes on. Limited: Transcribe's list of the contacts already chosen that match, with "Choose More Contacts…" (Apple's `contactAccessPicker`, its search prefilled), or Apple's access picker at once; what it adds is picked (one) or chosen from the list (several). Full: Apple's `CNContactPickerViewController`, presented from the topmost view controller. Denied: the alert "Contacts access is off" / "Contacts access is off. You can turn it on in Settings." with Open Settings and Not Now. `onPick` runs after any sheet the pick showed has gone (0.35 s). `ContactPresenter.show(identifier:contacts:)` is "Edit in Contacts…": Apple's `CNContactViewController` in a navigation controller with Done.
- **Person page** (`PersonView`): with a contact that reads, the title is its full name ("Karan Mehta") with its detail line under it, then the Contact card ("Contact", "From Contacts · kept up to date", phones then emails with labels, "Edit in Contacts…" with real Contacts only). Edit adds a card: "Use “Karan Mehta” as the name" (puts it in the name field; Done renames as usual), "Unlink Contact" (toast "Contact unlinked"), or "Link a Contact…" (the picker, searched by the voice's name; toast "Linked to Karan Mehta"). With a `SharePerson` linked to the voice: "Sharing" with each recording (by title) and tag the person gets, its level and state, the line, and "Send Invite Again…"/"Invite Karan…", which open Settings' person page with the invitation (`SharingNavigation.inviteOnOpen`, `.sharePerson`). A linked page puts "Voice" with "5 samples · 12 recordings" over Auto-label. A deleted contact reads as none: the page is as before, and Edit offers Link a Contact….
- **People**: a voice whose contact reads puts its organisation first ("Northside Build · In 12 recordings", `PeopleListModel.Person.company`).
- **Name sheet**: "From Contacts…" at the name field's right (iPhone with Contacts), searched by what the field holds; the pick fills the field (`ContactNaming.fieldName`); Save then links the contact to the voice it named (`voiceToLink`; a failed link only leaves the voice unlinked).
- **Share sheet** (`ShareSheetView`): `contactInvites` is true on the iPhone with Contacts; `speakers(of:contactNames:)` gets the contact names. A speaker's Invite…: a voice whose contact reads goes straight to `inviteContact`; else the picker searched by the speaker's name, the picked contact linked to that voice, then `inviteContact(InviteRecipient.make(card:voiceName: speaker.name))`. Add from Contacts…: the picker, then `inviteContact` under the linked voice's name if the contact has one. **`inviteContact(_:)` only stores the recipient in `@State inviting`**: tranche 4.3 presents `InviteContactView` from it. The model is not rebuilt after a link, so the speaker's line keeps "not linked to a contact" until the sheet opens again.
- Ids (`AX+Contacts.swift`): `contacts.picker`, `contacts.picker.row.<i>`, `.more`, `.cancel`, `.empty`, `contacts.denied.openSettings`, `contacts.denied.notNow`; `person.contact`, `person.contact.detail`, `person.contact.phone.<i>`, `person.contact.email.<i>`, `person.contact.edit`, `.link`, `.useName`, `.unlink`, `person.sharing`, `person.sharing.item.<i>`, `person.sharing.line`, `person.sharing.sendAgain` (also "Invite Karan…"), `person.voiceSummary` (the Voice heading). `nameSpeaker.fromContacts` and `share.addFromContacts` were already there.

## Tests

- `ContactRulesTests` (11): names and lines, the mobile number first, invite recipients, every pick step, the access picker's outcome, From Contacts' field name and when Save links, the Contact section, the Sharing section's four states, words, the fake's scenarios.
- `ContactBookTests` (10, `WP3Harness` with the `library` seed): links keep only the identifier and read live (an edit in Contacts bumps `revision`), a deleted contact reads as none and changes nothing, unlink, one contact per voice, "" unlinks and an unknown voice throws, contact names by voice, limited access, asking only when never asked, the fake's search, the canvas link seed.
- `UITests/iPhone/ContactsRedesignTests.swift` (canvas seed): a linked voice's page and People row; Unlink then Link a Contact…; Name sheet From Contacts… naming and linking a new voice; the search and Cancel; denied; asking first; the share sheet's In this recording and Add from Contacts… (with `TRANSCRIBE_SHARING=canvas`); no controls without `TRANSCRIBE_CONTACTS`.

## Not yet verified

- Compiled at G4 (2026-12-17), after one fix: the iOS 27 SDK's `contactAccessPicker(isPresented:completionHandler:)` has no `queryString:`, so Apple's access picker opens with no search. APIs used from memory of the SDK and not otherwise checked against Xcode 27: SwiftUI's `contactAccessPicker` (ContactsUI) and whether its handler is main-actor; `CNAuthorizationStatus.limited`; `CNContactPickerDelegate`'s isolation (the coordinator calls back through `MainActor.assumeIsolated`); `CNContactViewController.descriptorForRequiredKeys()`, `contactStore` and `allowsActions`; `UIBarButtonItem(systemItem:primaryAction:)`.
- Ran at G4 (2026-12-17, fake contacts): the kit suites pass; `ContactsRedesignTests` 7 of 8 in the simulator. `testNameFromContactsLinksTheNewVoice` fails: picking a row in Transcribe's own list over the Name sheet (from People's unnamed row) leaves the list up past the wait and the Name sheet then gone with the voice unnamed; not diagnosed. G5 (2026-12-17): a test fault: the test's tap on row 3 of the unfiltered list landed on the list's floating Search bar; the test now raises the list to full height first, and all 8 pass (`redesign-status.md` "G5 part 1"). Not on a device. Unseen: Apple's limited access picker on iOS 27 (does its handler give only the contacts just added?), Apple's contact picker and contact view presented over a SwiftUI sheet from the topmost view controller, the "Edit in Contacts…" round trip updating the page through `CNContactStoreDidChange`, two `.sheet` modifiers on one view (the picker's list beside the share sheet's Add Person), VoiceOver on the address rows.
- `PersonView` reads the voice's contact on every draw (one `unifiedContact` fetch); fine for one page, not measured.

## Open (picked for now)

- One contact per voice on a device (picked: yes; linking a contact to a second voice unlinks the first). A merge keeps the survivor's own contact, else takes the merged voice's (`carryV11Links`).
- The Sharing card shows the first `SharePerson` linked to the voice (picked: the first; two people on one voice only happen after a merge).
- Send Invite Again… opens Settings' person page with the invitation, rather than the Invite screen of 4.3 (picked: Settings, until 4.3 says otherwise).
- Invite… on a speaker links the contact to the voice at the pick, before anything is sent (picked: at the pick, as the spec says the invite "links the contact to that voice"; a cancelled Invite leaves the link).
- A contact link syncs to the user's other devices: no (unchanged, Liam's call).
