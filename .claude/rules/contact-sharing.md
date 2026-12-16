---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Features/ShareSheetModel*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*ShareSheetModel*.swift"
  - "Apps/Shared/Sources/Sharing/ShareWithSheet.swift"
  - "Apps/Shared/Sources/Sharing/InviteContactView.swift"
  - "Apps/Shared/Sources/Sharing/AcceptShareSheet.swift"
  - "Apps/Shared/Sources/Sharing/ShareInvitation*.swift"
  - "Apps/Shared/Sources/Contacts/**"
  - "Apps/Shared/Sources/People/PersonContactCard.swift"
  - "Apps/iPhone/Sources/App/ShareSceneDelegate.swift"
  - "TranscribeKit/Sources/TranscribeCloudKit/CloudKitShareTransport*.swift"
  - "TranscribeKit/Sources/TranscribeFakes/FakeShareTransport*.swift"
  - "TranscribeKit/Sources/TranscribeFakes/FakeCloud+CanvasSharing.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Sharing.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Contacts.swift"
---

# The share sheet, and sharing through Contacts (release 2)

Two parts. **Release 1** (tranche 1.7 and 2.15): the new share sheet on both apps: one "They get" level, people to tick, one Share button, with paired and invited people. **Release 2** (tranche 4): sharing with someone in the user's Contacts: link a contact to a voice, invite them by Messages or Mail with a w2solutions.ai link that installs or opens Transcribe, and accept there. Decided 2026-12-16 (Liam: "go with your recommendations"; the lead's `contracts.md`, decisions 1, 5 and 6; Liam earlier: contact sync is a nice-to-have, the level is one segmented control with people ticked and Share, and the invite link installs the app when it is missing and otherwise opens it at Accept). Boards: SH-iPhone-ShareSheet, SH-iPhone-Paired, SH-iPhone-Contacts, SH-iPhone-Invite, SH-iPhone-InvitePage, SH-iPhone-Accept, SH-iPhone-Linked, S-iPhone-Person, S-Mac-Sharing. Status: specified 2026-12-16, not built. Everything about zones, rules, levels, projection and acceptance underneath is unchanged: `sharing.md`, `sharing-transport.md`, `sharing-ui.md`, `sharing-recipient.md`.

## Decisions

- **One level per share action** (release 1). The sheet's "They get" control sets one level for everyone ticked when the user presses Share; people keep their own levels in the data (`ShareRule` per person, as today), and the sheet shows when a ticked person's current level differs.
- **Paired and invited.** A person is *paired* when their share zone's participant has accepted (`sharing.people[id]` "Accepted"); *invited* when invited and not yet accepted; a person never invited is "Not invited". A share to a paired person reaches them straight away; to an invited person, once they accept; to a never-invited person, the sheet invites them first (release 1: the existing system invitation; release 2 on the iPhone: Messages or Mail).
- **Mac (decision 6):** the same sheet with paired and invited people and "Add Person…" (the existing Add Person and system invitation). "Add from Contacts…" and the "In this recording" contact rows are iPhone only.
- **A person you share with can be linked to a voice** (`SharePerson.voiceProfileID`, V11, synced). Linked people show in People through their voice (`people.md`), the share sheet shows their colour, and the timeline uses their colour for "From Sam" when they share back. Linking never renames anything.
- **Contacts stay on the device** (release 2). A voice's contact is `VoiceProfile.contactIdentifier` (Apple's `CNContact.identifier`), device only, never synced, never sent to anyone, never read by Claude access. The contact's details (name, organisation, job title, phone numbers, email addresses, photo) are read live from Contacts each time they are shown and never stored or synced. Whether a contact link should sync to the user's other devices is open (Liam called contact sync a nice-to-have; nothing syncs until he decides).
- **The link works only for the people you invited** (decision 5). An invite adds the person as a participant of their share zone's `CKShare` by the address the user picked (`publicPermission` stays none); the link opens nothing for anyone else. If Apple can't find an Apple Account for that address, the sheet says so and offers the contact's other addresses; it never falls back to a public link.

## The share sheet (release 1; `ShareWithSheet.swift`, model `Features/ShareSheetModel.swift`)

Opened from everywhere the old sheet was (`sharing-ui.md` "Share sheet": the row menu, Copy menu, the Mac's Share ▾, the transcript's "Shared with Sam" line, a tag's Share…) and from a space's "Share all of Work with" (`spaces.md`). iPhone: a sheet (medium and large detents) over the transcript; Mac: a sheet 440 wide.

1. Top: "Cancel" (left), the title "Share" with the target under it ("Site handover with Karan", a tag's or space's name), and an options button (right; ⋯: "Manage People…" opens Settings → Sharing).
2. **"They get"**: a segmented control (role radiogroup, label "What they get"): "Summary", "Transcript", "Audio". Under it one line: Summary "The summary only. Not the transcript or the audio."; Transcript "The transcript and summary. Not the audio."; Audio "The audio, transcript and summary." Starts at the highest level any ticked person already has for this target, else Transcript.
3. **"People"**: one row per person you share with (`SharePerson`), paired first, then invited, then not invited, each by name: a 32 pt disc (the linked voice's colour, else grey), the name, a state line and a checkbox at the right (the whole row toggles it):
   - paired: "Paired · gets it straight away";
   - invited: "Invited · gets it once Priya accepts";
   - not invited: "Not invited · gets an invite when you share";
   - already has it: "Has the transcript" (its level's short form) or "Has the summary through Work" (a tag or space rule; such a row is ticked and cannot be unticked here; "Change in Work’s sharing" opens that rule).
   People who already have this target directly start ticked.
4. Release 2 on the iPhone only: **"In this recording"** (recordings only): one row per named speaker who is not the user and not linked to a person you share with: the speaker's disc, the name, "Speaker · not linked to a contact" or "Karan Mehta · in Contacts", and "Invite…" (opens Invite, below); then "Add from Contacts…".
5. Release 1, and the Mac in release 2: "Add Person…" at the foot of People (the existing Add Person sheet; the new person starts ticked).
6. A note over the button when it helps: "No invite needed: Sam accepted on 2 Dec." (every ticked person paired; the date is when they accepted, from the share's participant, else nothing); "Priya gets it after accepting the invitation." (one invited); "Dana gets an invite first." (one not invited, release 1: the system invitation opens after Share).
7. The button (full width, accent): "Share" disabled while nobody is ticked and nothing changes; "Share with Sam", "Share with Sam and Priya", "Share with 3 people"; "Update Sharing" when the only change is a level or an untick; "Stop Sharing" (red) when everyone was unticked (asks first, with today's wording that names who loses a copy).

- Sync off: the sheet shows the existing sync-needed line and "Open iCloud Settings", with the level and the ticks disabled (`sharing-ui.md`).
- What Share does: for each ticked person, write or change the rule for this target at the level (the existing `ShareOwnerCoordinator` calls); for each unticked person who had a direct rule, delete it after the confirmation; then invite anyone not invited (release 1: the existing `prepareInvite` and system presenter; release 2 iPhone: Invite). The sheet closes after the writes, with the toast "Shared with Sam" or "Sharing updated".
- `ShareSheetModel` (pure): rows and their state lines, start ticks and level, the note, the button title and role, what to write and delete. Tests (`ShareSheetModelTests`): every state line, the note's three cases, the button titles, the start level, a rule through a tag kept ticked, unticking everyone.
- Ids: `share.sheet`, `share.cancel`, `share.title`, `share.level` (value summary | transcript | audio), `share.level.summary|transcript|audio`, `share.levelLine`, `share.person.<i>` (value paired | invited | notInvited, plus ", ticked"), `share.person.<i>.check`, `share.speaker.<i>`, `share.speaker.<i>.invite`, `share.addFromContacts`, `share.addPerson`, `share.note`, `share.button` (value its title).

## Release 2: Contacts (iPhone; `Apps/Shared/Sources/Contacts/`, tranche 4.1)

- `ContactsAccess` protocol with a real implementation over `CNContactStore` and a fake (`FakeContacts`, seeded people such as "Karan Mehta", "Karan Singh", "Karanjit Dhillon"). Reads only the keys shown: given and family name, organisation, job title, phone numbers with labels, email addresses with labels, thumbnail.
- Picking (SH-iPhone-Contacts is Apple's sheet): the first time, iOS asks for Contacts access. With limited access, Apple's contact access picker opens ("Choose contacts to share with “Transcribe”. You can change this later in Settings."), with the search prefilled with the speaker's name when it opens from Invite…; Transcribe sees only the contacts ticked there, and they stay up to date. With full access, Apple's contact picker opens instead (one contact). Denied: "Contacts access is off. You can turn it on in Settings." with "Open Settings".
- Linking: picking a contact for a voice sets its `contactIdentifier` on this device. "Unlink Contact" on the person page clears it. A contact deleted from Contacts reads as no contact (nothing else changes).
- The Name sheet's "From Contacts…" (`people.md`) opens the picker; picking fills the name field with the contact's given name (or the full name when another saved voice has that given name) and links the contact to the voice when Save creates or names it.

## Release 2: the person page with a contact (SH-iPhone-Linked; `People/PersonContactCard.swift`, tranche 4.2)

On a linked voice the person page (`people.md` "A person") shows, in order:

- Header: the contact's full name as the title ("Karan Mehta"; the voice's own name "Karan" stays the label in transcripts), "Site lead · Northside Build" (job title and organisation, either alone), and the status line ("Recognised automatically").
- **"Contact"** with "From Contacts · kept up to date": each phone number and email with its label ("+61 412 555 018" / "mobile", "karan@northside.build" / "work"), then "Edit in Contacts…" (opens the contact in Apple's contact view). The person page's Edit adds "Use “Karan Mehta” as the name" and "Unlink Contact".
- **"Sharing"** (when a `SharePerson` is linked to this voice): each shared item with its level and state ("Site handover with Karan" / "Transcript and summary" / "Waiting"), "Send Invite Again…", and the line "Waiting for Karan to accept. After that, Karan is paired and the next share is one tap." (paired: "Paired since 2 Dec. Shares reach Karan straight away.").
- **"Voice"**: "5 samples · 12 recordings" (opens the samples list of `people.md`) and "Auto-label in new recordings".
- Then the spaces, Appears in, Merge and Forget as on every person page.
- Ids: `person.contact`, `person.contact.phone.<i>`, `person.contact.email.<i>`, `person.contact.edit`, `person.contact.unlink`, `person.sharing`, `person.sharing.item.<i>`, `person.sharing.sendAgain`, `person.voiceSummary`.

## Release 2: Invite a contact (SH-iPhone-Invite; `Sharing/InviteContactView.swift`, tranche 4.3)

Pushed inside the share sheet ("Back"), title "Invite Karan" (the voice's name).

1. The contact card: disc, "Karan Mehta", "Site lead · Northside Build".
2. A row "Voice" / "Same person as the speaker Karan · 12 recordings" with the voice's chip, when the invite starts from a speaker (it links the contact to that voice and the new person to the voice). From "Add from Contacts…" there is no voice row unless the contact is already linked to one.
3. **"Send the invite to"**: radio rows for each phone number ("+61 412 555 018" / "mobile · Messages") and each email address ("karan@northside.build" / "work · Mail"); the first mobile number is chosen first, else the first email.
4. **"Karan gets"**: the same level control as the sheet.
5. "Your name as Karan sees it" field (the existing `senderName`, prefilled from the user's own voice name).
6. The button: "Send Invite in Messages" or "Send Invite in Mail" (following the chosen address).

What it does: creates the `SharePerson` (label: the voice's name, else the contact's given name; `voiceProfileID` set), writes the rule at the level, creates the person's zone share with `publicPermission` none, and adds the participant by looking the address up with Apple (`CKFetchShareParticipantsOperation` with an email or phone lookup; in `CloudKitShareTransport`, and in `FakeShareTransport` for tests). Then it opens Apple's message or mail composer prefilled with the invite: "Liam shared “Site handover with Karan” with you in Transcribe: https://w2solutions.ai/transcribe/invite#…" (mail subject "Liam shared a recording with you"). Nothing is sent unless the user sends it in the composer.

- **Apple can't find them** (decision 5): when the lookup finds no Apple Account for the address, the sheet stays, the address row shows in amber "No Apple Account found for +61 412 555 018.", and a line under the section: "Try another of Karan’s addresses, or ask Karan which one their Apple Account uses." The other addresses stay selectable; with none left: "Apple can't find an Apple Account for any of Karan’s addresses. Ask Karan which one to use, then add it to the contact." Nothing is shared or sent; no public link is made.
- One person per zone stays the rule (`sharing.md`: a zone with more than one participant besides the owner is paused as changed outside). Inviting again at another address first removes the earlier pending participant of that zone, then adds the new one, in one share save; an accepted participant is never replaced from here.
- Offline: "You're offline. Try again when you're connected." Sync off: the share sheet's sync-needed state.
- Ids: `invite.screen`, `invite.voice`, `invite.address.<i>` (value: selected, notFound), `invite.notFound`, `invite.level`, `invite.senderName`, `invite.send`.

## Release 2: the link, the invite page and accepting (tranche 4.4 and 4.5)

- **The link:** `https://w2solutions.ai/transcribe/invite#<token>`, where the token is the person's `CKShare` URL, base64url encoded. The fragment never reaches the server, so the website never sees which share it is. The app's `ShareInvitation.link(in:)` accepts both this form and a plain `icloud.com/share/…` URL, so Paste Invite Link… keeps working with either.
- **Universal link:** the iPhone app (`ai.w2solutions.transcribe`) and the Mac app (`ai.w2solutions.transcribe.mac`) claim `applinks:w2solutions.ai` for `/transcribe/invite*` (Associated Domains: lead, `project.yml` and the entitlements, with the App IDs' capability in the developer portal). With Transcribe installed, tapping the link opens it straight away on iPhone or Mac: the iPhone's `ShareSceneDelegate` (`scene(_:continue:)` with a browsing-web activity, and on a cold launch the connection options' user activity) or the Mac app delegate (`application(_:continue:restorationHandler:)`) decodes the token, reads the invitation with the existing `invitation(forLink:)`, and shows Accept.
- **The invite page** (SH-iPhone-InvitePage; repo `w2-solutions/w2-website`, a route `/transcribe/invite` in `src/index.js` and its HTML beside `src/transcribe.html`): "Liam shared a recording with you" and "Site handover with Karan · Transcript and summary" are not known to the server (the fragment is private), so the page reads them from nothing and shows the general form: "Someone shared recordings with you in Transcribe". Steps: "1 Get Transcribe" / "Free. Recordings stay on your devices and in your own iCloud." / "Get it on the App Store"; "2 Open the invitation" / "After installing, come back and tap here. Transcribe opens and asks you to accept." / "Open in Transcribe" (the same URL, so the universal link opens the app); "On a Mac? Download Transcribe for Mac" (`/transcribe/download`). The page keeps the fragment in "Open in Transcribe" with script, and works without script except that button. The board's personalised heading would need the sender's name and title in the link itself; that leaks them to anyone holding the link and is not done (open, below).
- **apple-app-site-association** at `/.well-known/apple-app-site-association` (same repo; JSON, no redirect, `application/json`): `applinks.details` with both app IDs (team `53FBF5CS9U`) and the component `{"/": "/transcribe/invite*"}`.
- **Accept** (SH-iPhone-Accept; `AcceptShareSheet.swift`): the sender's disc, "Accept shared recordings?", "Liam invited you to see recordings they share from Transcribe. They appear in your timeline, marked From Liam, on every device signed in to your Apple Account, and stay until Liam stops sharing." (this replaces "They appear under Shared with me…" in `SharingCopy`), the shared items when known ("Site handover with Karan" / "Transcript and summary"), "Accept" and "Not Now". After Accept the timeline shows the copies under All (`home-timeline.md`) and the toast "Recordings from Liam appear in your timeline." Errors are today's.
- Ids: `sharing.accept.*` as today; new `sharing.accept.items`, `sharing.accept.item.<i>`.

## Settings → Sharing and the person page

Release 1 (S-iPhone-Sharing, S-Mac-Sharing, S-iPhone-Person) is in `settings-redesign.md`. Release 2 adds to the person page: the linked contact's name and organisation under the title, and under "Manage Invitation…" the address the invite went to ("Invited at +61 412 555 018"); "Copy Invite Link" copies the w2solutions.ai form.

## Seed

`TRANSCRIBE_SEED=canvas` with `-uiTesting -useFakeEngine` and `TRANSCRIBE_SHARING=canvas` (`FakeCloud+CanvasSharing.swift`): Sam (`Seeds.ID.canvasSamPerson`, linked to the voice Sam) has accepted, with all of Work at Transcript and the site handover at Summary; Dana (`canvasDanaPerson`) is not invited; Sam shares "Quote for the deck" back. Priya as "Invited" (the boards' second row) is not in the seed: release 2's tests add her through the fake invite. No contacts are seeded (`FakeContacts` will hold them).

## Not yet verified

- Nothing here is built. Release 1's sheet will be tested with fakes only (`ShareSheetModelTests`, the iPhone simulator and, when scheduled, the Mac UI tests).
- Release 1 on the Mac invites a not-invited person through the existing `NSSharingService(.cloudSharing)` window, which on real iCloud (2026-12-05) ended every invitation with an error and confused Liam (`sharing-status.md` "First run on real iCloud"). The new sheet does not fix that; on the Mac, prefer people already paired, and the note for a not-invited person reads "Dana gets an invite first. If the invitation window fails on this Mac, invite Dana from your iPhone." (`inviteOnIPhone` wording).
- Release 2 has open points that only real devices settle: whether `CKFetchShareParticipantsOperation` finds people by phone number reliably; how Apple's limited contact access picker behaves on iOS 27; universal links opening a Developer ID Mac app (the existing paste path stays as the fallback); the composers on a device without Mail set up (fall back to the system share sheet with the same text).
- Open for Liam: whether a contact link syncs (recommended: no, until asked); whether the invite page may show the sender's name (recommended: no, it would travel in the link); "Get it on the App Store" while the iPhone app is on TestFlight only (until it is in the App Store, the button needs a TestFlight public link, which does not exist yet).
