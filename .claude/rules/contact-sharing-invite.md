---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Sharing/InviteLink.swift"
  - "TranscribeKit/Sources/TranscribeKit/Sharing/InviteAddress.swift"
  - "TranscribeKit/Sources/TranscribeKit/Sharing/ShareOwnerCoordinator+Invite.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/InviteContactModel*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/InviteRecipient.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Invite.swift"
  - "TranscribeKit/Sources/TranscribeFakes/FakeCloud+Invites.swift"
  - "TranscribeKit/Sources/TranscribeCloudKit/CloudKitShareTransport+Invite.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/InviteLinkTests.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/InviteContactModelTests.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/ShareOwnerInviteTests.swift"
  - "Apps/Shared/Sources/Sharing/InviteContactView.swift"
  - "Apps/Shared/Sources/Sharing/InviteComposer.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Invite.swift"
  - "UITests/iPhone/InviteContactTests.swift"
---

# Invite a contact as built (release 2, tranche 4.3)

Built 2026-12-16 on the branch `rd/t4-invite` (off `claude/project-thread-s7gsb5`). **Never compiled and never run.** No compiler was available, so every API was read before it was called, but nothing has built and no test has run. It is tested with fakes only. The spec it follows is `contact-sharing.md` "Release 2: Invite a contact" (board SH-iPhone-Invite) and the lead's `contracts.md` decision 5: "The link works only for the people you invited." The zones, rules, levels and acceptance underneath are unchanged (`sharing.md`, `sharing-transport.md`).

## The link (`Sharing/InviteLink.swift`, pure, tested)

- `InviteLink.make(shareURL:)` gives `https://w2solutions.ai/transcribe/invite#<token>`. The token is the `CKShare` URL, base64url encoded with no padding. This is the form the website's draft invite page reads (`w2-solutions/w2-website` #55). The fragment never reaches the server.
- `InviteLink.shareURL(inviteLink:)` reads the fragment, or else a `?t=<token>` query item (the form an earlier task brief named; it costs nothing to accept). It accepts only `https`, host `w2solutions.ai`, no user or port, and the path `/transcribe/invite` (a trailing slash is allowed).
- `InviteLink.shareURL(token:)` refuses a token over 4,096 characters, characters outside base64url and a length that is 1 more than a multiple of 4. It then re-pads the token, and the decoded URL must pass `isShareURL`.
- `InviteLink.isShareURL`: `https`, host `www.icloud.com`, and a path `/share/` with something after it. Nothing else is ever encoded or decoded, so the link cannot carry another site's address.
- Wiring the decoded URL into `invitation(forLink:)`, Paste Invite Link… and the universal link belongs to tranche 4.4. `ShareInvitation.link(in:)` should call `InviteLink.shareURL(inviteLink:)` first.

## Addresses and the transport

- `InviteAddress` (`.phone`, `.email`) has these members:
  - `display`.
  - `lookupValue`: an email is trimmed and lowercased; a phone keeps its digits and a leading "+".
  - `isUsable`: an email has one "@" with a dot after it; a phone has at least 6 digits.
  - `isPhone`.
  - `sameAddress(as:)`.
- `ShareTransport` gained two requirements. The CloudKit schema is unchanged, and so is the environment guard.
  - `lookUpAppleAccount(_:) -> Bool`.
  - `inviteParticipant(_ zoneName:, address:) -> ShareInviteResult`, which returns `.added(ShareStatus)`, `.noAppleAccount` or `.alreadyAccepted(ShareStatus)`.
- `CloudKitShareTransport+Invite.swift` (log group `share-invite`; it never logs addresses, URLs, identities or names):
  - It looks the address up with `CKFetchShareParticipantsOperation` (`LookupInfo(emailAddress:)` or `(phoneNumber:)`). A participant whose `userIdentity.hasiCloudAccount` is false, and a `notFound` error, both mean no Apple Account.
  - It fetches the zone's share. If there is none it throws `.notFound`; the coordinator always makes the share first.
  - If the same identity is already on the share, nothing changes and it returns `.added`. If anyone has accepted, it returns `.alreadyAccepted`, and nobody accepted is ever replaced from here.
  - Otherwise it removes every pending participant, adds the new participant with read-only permission (inside `TRCatchException`, as `addParticipant` is elsewhere) and saves with `.ifServerRecordUnchanged`. It retries once on `serverRecordChanged`, then throws `.retryable(retryAfter: nil)`. One person per zone stays the rule.
- `FakeShareTransport` and `FakeCloud+Invites.swift` behave the same way:
  - `FakeCloud.registerAppleAccount(_:account:)` says which addresses Apple "finds", and `FakeSharingState.appleAccounts` is keyed by `lookupValue`.
  - The owner's own account counts as not found.
  - New `ShareOp` cases: `lookUpAppleAccount` and `inviteParticipant`.

## The coordinator (`ShareOwnerCoordinator+Invite.swift`, tested)

`inviteContact(_ ContactInvite) async throws -> ContactInviteOutcome`. The outcome is `.invited(personID:link:)`, `.noAppleAccount` or `.alreadyPaired(personID:)`. In order:

1. It refuses with `.noAccount` unless sync may run, there is a scope and the account matches.
2. An address that is not usable, or that Apple can't find, returns `.noAppleAccount` **before anything is created**: no person, no rule, no zone, no share and no link (decision 5).
3. It creates the `SharePerson`, or reuses `personID` and updates its sender name if that changed. `LibraryStore.linkInvitedPerson` (in `Store/LibraryStore+Invite.swift`) sets `SharePerson.voiceProfileID`. It sets `VoiceProfile.contactIdentifier` only when the voice has none, and a missing voice is skipped.
4. It writes the rule at the level with `setShare`, when there is a target.
5. It runs `ensureZone` and `ensureZoneShare`. The share's `publicPermission` stays `.none`.
6. It calls `inviteParticipant`. On `.added` it records the participants, marks the person's participants due and pumps, then returns the link made from the share's URL. With no URL it throws `.retryable`.

A rare race remains: the lookup finds the address, then the invite finds no account. That leaves the person created but not invited. The person page shows "Not invited" and the user can invite again.

## The model (`Features/InviteContactModel.swift`, `+Copy.swift`, pure, tested)

`InviteContactModel.make(recipient:more:subtitle:givenName:voice:level:senderName:target:targetTitle:personID:canEdit:)`.

- **Addresses:** phones first, then emails, each listed once, with unusable addresses dropped. The first mobile is chosen first (a label containing mobile, iPhone or cell), else the first email, else the first phone.
- **Title:** "Invite Karan". `personLabel` is the voice's name, else the given name, else the first word of the name.
- **Buttons:** Send is "Send Invite in Messages" or "Send Invite in Mail", following the chosen address.
- **Sending:** `request()` locks the screen. `handle(_:)` maps the coordinator's outcome to one of three steps:
  - `.compose(link:)`.
  - `.stay`: Apple found no account. The address row is marked not found and the screen stays editable.
  - `.done(toast:)`: they had already accepted.
- **After the composer:** `composerFinished(sent:)` either closes with "Invite sent to Karan." or stays.
- **Errors:** `failed(_:)` sets the error line: offline, sync needed, "Your iCloud is full…" or "Couldn't invite Karan. Try again.".
- **Wording:** as `contact-sharing.md` gives it, plus these lines:
  - "Copy Invite Link", and its toast "Invite link copied. It opens only for Karan.".
  - "Inviting…".
  - "Karan has already accepted. Shares reach Karan straight away.".
  - "Karan has no phone number or email address in Contacts. Add one there, then try again.".
  - When no composer is available: "Invite copied. Paste it in a message to Karan. The link opens only for Karan.".
- **Message and subject:** the message is "Liam shared “Title” with you in Transcribe: <link>", or "Liam shares recordings with you in Transcribe: <link>" with no title. The subject is "… shared a recording with you" for a recording, "… shared recordings with you" for a tag, and "… shares recordings with you" with no target.

## The views (`Sharing/InviteContactView.swift`, `Sharing/InviteComposer.swift`)

- `InviteContactView(request:leading:onBack:onDone:)` follows the board: header, contact card, Voice row with the speaker chip, address radio rows (not found in `warningText` amber), the level control (`ShareSheetModel`'s titles and lines), the sender-name field, Send (accent) and Copy Invite Link (secondary).
- `InviteContactRequest` carries: recipient, more addresses with labels, subtitle, given name, voice, target and title, level and person id.
- **Entry points:**
  - `.inviteContact($request, onDone:)` is the share sheet's pushed screen. It is an overlay that hides the sheet's content from accessibility, with "Back".
  - `.inviteContactSheet($request, onDone:)` is a standalone sheet for the person page's Invite, with "Cancel".
  - `ShareSheetView.presentInvite(_:more:subtitle:givenName:voiceProfileID:)` is what the share sheet's "Add from Contacts…" and a speaker's invite call. Tranche 4.1 wires the button.
- **The composer:** `InviteComposer.present(channel:to:subject:body:)`.
  - iPhone: `MFMessageComposeViewController` or `MFMailComposeViewController`, falling back to `UIActivityViewController` with the same text.
  - Mac: `NSSharingService(.composeMessage / .composeEmail)` with recipients and subject.
  - When neither works, the message is copied to the clipboard and the toast says so. Nothing is sent unless the user sends it.
- **The gate:** `ContactInvitesRelease.isOn` (`ContactsRelease.invites`): on in iPhone Release builds (release 2 ships whole, Liam 2026-12-17: `contact-sharing.md` "What ships when") and, since 2026-12-18 (Liam), Mac Release builds; on in DEBUG runs, except UI-test runs without `TRANSCRIBE_CONTACT_INVITES=1` (a fake address book alone no longer turns it on, so those runs show the Release shape). Release 1's share sheet (and `ShareSheetRedesignTests`, which expects no `share.addFromContacts`) is unchanged. Turned on 2026-12-17 with the usage string's invite clause ("…and helps you invite people to recordings you share.").

## Test hooks and ids

- In UI-test runs with a fake sharing scenario, `FakeInviteComposer` stands in for Messages and Mail: a sheet with the recipient, the message, Send and Cancel.
- `TRANSCRIBE_INVITE_CONTACT` was removed at G4 (2026-12-17): after the tranche 4 merge a speaker's Invite… goes through Contacts, so `InviteContactTests` run with `TRANSCRIBE_CONTACTS=canvas-linked` (the voice Karan linked to the fake Karan Mehta) instead.
- The canvas sharing seed adds these constants: `FakeCloud.canvasKaranPhone` ("+61 412 555 018"), `canvasKaranEmail` ("karan@northside.build") and `canvasKaranAccount`. Only the email is registered with "Apple", so the phone shows not found.
- Ids (`AX.Invite`):
  - `invite.screen`, `invite.back`, `invite.title`, `invite.contact`, `invite.voice`.
  - `invite.address.<i>`, whose value is `selected`, `notFound`, both, or empty.
  - `invite.notFound`.
  - `invite.level`, `invite.level.<raw>`, `invite.levelLine`.
  - `invite.senderName`, `invite.send`, `invite.copyLink`, `invite.progress`, `invite.error`.
  - `invite.fakeComposer` and its `.to`, `.body`, `.send` and `.cancel`.

## Tests

- Swift Testing suites:
  - `InviteLink` (7 tests) and `InviteAddress` (3), in `InviteLinkTests.swift`.
  - `InviteContactModel` (13), in `InviteContactModelTests.swift`.
  - "Sync: invite a contact" (9), in `ShareOwnerInviteTests.swift` on `OwnerFixture`. These cover:
    - Not found creates nothing.
    - An unusable address is never looked up.
    - The invite is read-only, the link holds the share, and the copies reach the zone.
    - A second address replaces the pending participant.
    - An accepted participant is never replaced.
    - The same address twice changes nothing.
    - Offline changes nothing.
    - Sync off refuses.
    - A voice already linked to a contact keeps its contact.
- iPhone UI tests (`UITests/iPhone/InviteContactTests.swift`, on the fake transport with the canvas seed), 3 tests:
  - The screen shows the contact, the voice and the addresses.
  - Not found, then another address, then Send through the fake composer.
  - Cancel the message, then Back.

## Not yet verified

- None of it has compiled. None of these tests has run.
- On real iCloud:
  - `CKFetchShareParticipantsOperation` by phone number.
  - What `hasiCloudAccount` reports for an address with no account.
  - Whether a pending participant removed and replaced in one save gets Apple's invitation, which Transcribe never sends itself.
- On devices: the composers' delegates, `NSSharingService` with recipients on the Mac, and the fallback when Mail is not set up.
- The Mac's invite (2026-12-18: the share sheet's In this recording and Add from Contacts…, the person page's invite) has never run on a real Mac: Transcribe's own contact list over the open share sheet, Invite pushed over it, and `NSSharingService` (`composeMessage`, `composeEmail`) with recipients.
- Open: whether a not-found address should stay selected. As built it stays selected and marked, so the user picks another. Copy Invite Link is a secondary button for people who want to send the link another way.
