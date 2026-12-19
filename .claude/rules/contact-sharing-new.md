---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Contacts/NewContactDraft.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/NewContactDraftTests.swift"
  - "Apps/Shared/Sources/Contacts/NewContactForm.swift"
  - "Apps/Shared/Sources/Sharing/SharingSettingsSection.swift"
---

# Contacts first in Settings → Sharing, and New Contact…

Built 2026-12-19 on the branch `claude/project-thread-fp7itt` (on top of 0.15.0) at Liam's request: Settings → Sharing's Add Person… should be "fully integrated with contacts … like on the phone and how it works when sharing a transcript to someone. it should be highly encouraged for people to share via a contact in apple, and allow them to create someone and add their number, name, company easily." Not released.

## Decisions

- **Contacts leads** wherever invites are on with Contacts (`env.contacts != nil && ContactInvitesRelease.isOn`, iPhone and Mac): Settings → Sharing's People card ends with "Add from Contacts…" and "New Contact…", with the line "Add people from Contacts so invites go to the right number or email and stay up to date." under it. Without Contacts or invites (a UI-test run in the Release shape, Contacts off), the card keeps "Add Person…" as before.
- **The name-only form stays as a quiet link** (Liam chose on a decision card, 2026-12-19, "Keep it as a small link"): "Add Without a Contact…" under that line, in secondary text, opening the existing `AddPersonForm` and its iCloud invitation. It keeps the id `sharing.addPerson`, so release-shape tests are unchanged.
- **Both paths end on Invite** (`InviteContactView`, as a sheet with Cancel, no target): the person is created at the address picked, with no rule (`ShareOwnerCoordinator.inviteContact` with `target` nil); the invite text is the general one. What they get is chosen when something is shared.
- **New Contact…** (`NewContactForm`, kit rules `NewContactDraft`): First name, Last name, Company; Mobile, Email; footer "Saved to your Contacts. Next, choose what they get and send the invite." Save needs a first or last name and a mobile or email (a company alone is no address); a number needs 6 or more digits and only digits, spaces, `+ - ( ) .`; an email one `@`, something before it and a dot inside the part after it. Problems show only after the first Save ("Add a first or last name.", "Add a mobile number or email, so the invite has somewhere to go.", "That mobile number doesn't look right.", "That email address doesn't look right."). Save asks for Contacts access first when it was never asked; denied shows the usual "Contacts access is off" alert; a failed save says "Couldn't save the contact. Try again." The contact goes to Apple Contacts' default container (`CNSaveRequest`; number labelled mobile, email work with a company, else home) and is read back; Transcribe stores nothing of it.
- **The share sheet** gets the same: with contact invites on, its last card is "Add from Contacts…", "New Contact…" (`share.newContact`) and "Add Without a Contact…" (`share.addPerson`), and People no longer ends with Add Person…. A new contact goes to Invite like a picked one, with the sheet's target and level.
- `InviteContactRequest.forContact(_:book:profiles:target:targetTitle:level:)` builds Invite for a contact in one place (the share sheet's picks and Settings); `ShareSheetView.presentInvite` was removed.
- Usage string (both apps): "…and helps you invite people to recordings you share, adding someone new to Contacts when you ask." iOS needs no other key to write; the Mac's address-book entitlement covers writing.

## No name is asked for a picked contact (2026-12-19, Liam: "i shouldn't be asked to type their name if i am selecting them from my contacts list on mac or iphone")

- The name comes from the contact (`ContactCard.ownName`): given and family name, else nickname (new on `ContactCard`, read by `SystemContacts`), else organisation. The person is saved under that whole name (`InviteContactModel.savedName`, "Karan Mehta"); the screen's words keep the given name (`personLabel`, "Invite Karan"). A linked voice's name still wins for both.
- Only a contact with none of those shows an optional "Their name" field (`asksForTheirName`, id `sharing.addPerson.name`); left empty, the chosen number or address stands in. "Add Without a Contact…" asks as before.
- What had looked like being asked for the contact's name was the empty, required "Your name as Karan sees it". Transcribe now fills the user's own name in (their voice, the last person's, on the Mac the account's full name) and shows it as a line, "Karan sees you as Liam", with Change (`invite.senderName.change`). Only when no name is known (the iPhone's first invite) is there a field, "Your own name", "So Karan knows who the invite is from. Asked once." (`invite.senderName`).
- Tests: `InviteContactModelTests` (`aNamedContactNeedsNoTypedName`, `aContactWithNoNameGoesByItsAddressAndMayBeNamed`), `ContactRulesTests.namesAndLines`.

## Ids

`sharing.addFromContacts`, `sharing.newContact`, `sharing.contactsNote`, `sharing.addPerson` (Add Without a Contact… when Contacts leads); `share.newContact`; the form `contacts.new` with `.givenName`, `.familyName`, `.organisation`, `.phone`, `.email`, `.error`, `.cancel`, `.save`.

## Tests

- `NewContactDraftTests` (7): what Save needs, number and email checks, the card's trimming and labels, words for every problem, saving through `ContactBook` and reading it back as an invite recipient, never asked asks first and a limited grant reads what it made, denied saves nothing. `ContactsReleaseTests`: Settings reads the invite switch for Contacts first; the usage strings mention adding to Contacts.
- `FakeContacts.createContact` (adds to the book, and to a limited grant; `created` counts).

## Not yet verified

- No UI test covers Settings' Contacts rows or the form (Liam: no UI tests). Never run with real Contacts: `CNSaveRequest` under iOS 27's limited access (assumed: an app's own new contact joins its grant) and in the Mac sandbox, the Invite sheet opening 0.35 s after the form's sheet closes, two `.sheet`s plus the picker's on Settings' section.
