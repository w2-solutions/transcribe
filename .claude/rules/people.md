---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Discard.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/PeopleListModel*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/RowAsk*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*Discard*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*PeopleList*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*RowAsk*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*MergeV11*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+MergeV11.swift"
  - "Apps/Shared/Sources/People/**"
  - "Apps/Shared/Sources/NameSpeaker/**"
  - "Apps/Mac/Sources/People/**"
  - "Apps/Shared/AccessibilityIDs/AX+People.swift"
  - "Apps/Shared/AccessibilityIDs/AX+NameSpeaker.swift"
  - "Apps/Shared/AccessibilityIDs/AX+NameSpeaker2.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/NameSpeakerModel*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*NameSpeaker*.swift"
  - "UITests/iPhone/NameSpeaker*.swift"
---

# People, a person, naming a speaker (redesign of 2026-12-16)

People replaces Voices: one tab (iPhone) or header section (Mac) for the voices the user has named, the voices still unnamed, the people they share with and the people who share with them. Decided 2026-12-16 (Liam: "go with your recommendations"; the lead's `contracts.md`, decisions 4, 5 and 9; Discard Voice drawn on 2026-12-15). Boards: P-iPhone-People, P-iPhone-Person, P-Mac-People, T-iPhone-Name. Status: specified 2026-12-16; the logic built on 2026-12-16 (tranche 1.6, branch `rd/t1-voices`, without a compiler: see "As built (tranche 1.6)"); the screens are tranche 2.4, 2.5 and 2.13. Matching, sound groups and what each naming teaches are unchanged (`voice-matching.md` and CLAUDE.md "Speech stack"); spaces are `spaces.md`; contacts on a person are release 2 (`contact-sharing.md`).

## Decisions

- **Nothing about matching changes.** The screens call the existing store paths (name, confirm, correct, reject, merge, forget, sample curation, group labels). The only new data is `RecordingSpeaker.discardedAt` (Discard Voice) and the people a space holds (`VoiceProfile.tagIDs`, `spaces.md`).
- **#86's tag screens are not shipped** (decision 9): the person page shows the spaces a voice is in, never its tags. Tags a voice already carries stay in its data and keep syncing; nothing shows or edits them. The old Voices screens (`VoicesView`, `MacVoiceList`, `VoiceTagViews`) go at the swap (tranche 3.1) and are not edited before it.
- **No nagging** (`ui-redesign.md` "Unnamed voices stay quiet"): unnamed voices are listed, never counted on a tab or badge. The section's count ("Unnamed voices · 3") is the only number.
- **"You" is a voice like any other** in the list (first, marked "You"), with its samples and appearances, but it is never asked about, never filed by, and cannot be discarded or forgotten from People (Forget is in its menu only after a confirmation, as today).

## Discard Voice (`LibraryStore+Discard.swift`, tranche 1.6)

- What it does: sets `discardedAt` on one `RecordingSpeaker` (one voice in one recording), clears its `suggestedProfileID`, and leaves its label `unnamed`. The transcript keeps "Speaker 3"; nothing is learned (no sample, no negative); the voice leaves the Unnamed voices list and is never asked about again: no inline ask on its row, no "Priya?" chip, no suggestion from any later rematch (every pass that suggests or auto-labels skips a speaker with `discardedAt`). It still counts in the matching cohort, as every unnamed voice does (that only protects other people from a wrong label).
- Naming it later from the transcript (tapping its chip, which still opens the Name sheet) clears `discardedAt` and names it as usual.
- Undo: a toast "Discarded “Speaker 3”" with "Undo" for 5 s (iPhone above the tab bar, Mac at the bottom of the list); Undo clears `discardedAt` and restores the suggestion it had. `discardedAt` syncs (a new field of the `Speaker` record, to deploy with the other V11 fields), so a discard on one device holds on every device.
- Where: the Unnamed voices row's swipe left (iPhone, a red "Discard" action) and its "Discard" button (shown on the row on the Mac and in the board's open swipe state), the Name sheet's "Discard Voice", and the transcript chip's menu "Discard Voice…".
- Only a voice without a name can be discarded (a named, auto-labelled or remember-off-named speaker throws `StoreError.invariant`); "You" is never an unnamed voice, so it can never be discarded.
- Tests (`DiscardVoiceTests`, `DiscardVoiceWiringTests`, `SyncSuites.SyncDiscardVoiceTests`): discard, undo, rename after discard, no sample or negative written, the ask and the suggestion gone, a rematch not suggesting it, the field syncing.

## People (iPhone tab; P-iPhone-People; `Apps/Shared/Sources/People/PeopleView.swift`, model `Features/PeopleListModel.swift`)

Top to bottom:

1. The space switcher without "+" (`spaces.md`). Under a space: unnamed voices from that space's recordings and the people in it ("You" included when the user put themselves in it); the Sharing with and Shared with you sections are hidden (shared things are under All only, decision 4).
2. **"Unnamed voices · 3"**: a button heading that collapses and expands the section (expanded by default; remembered per device). Rows, newest recording first, suggested voices before plain unnamed ones of the same recording:
   - a dashed "?" disc in the voice's slot colour; the title "Priya?" for a suggested voice or "Speaker 3"; the subtitle "Today · 27 min recording" (the recording's day as on the timeline and its duration); a "Name" pill (opens the Name sheet for that speaker, over People); on the Mac and in the swipe state also "Discard" (label "Discard this voice").
   - Tapping the row (not the pill) opens the transcript scrolled to that speaker's first turn.
   - Which voices: unnamed or suggested speakers, not discarded, with at least 3 s of speech, in the library's finished recordings (never shared copies). At most 5 rows, then "Show all 12".
   - Footnote under the section: "Swipe an unnamed voice left to discard it: it leaves this list, nothing is learned and it is never asked about again. The recording keeps “Speaker 3”. Undo shows for a few seconds." (the board says "Its recordings keep": one voice is one recording's speaker, so the text says "The recording"). Shown until the user has discarded once (`AppSettings.discardHintSeen`).
   - With no unnamed voices the section is not there.
3. **"Voices"** with "5 voices" at the right: the named voices, "You" first, then by name. A row: the filled disc (initial, the person's colour), the name, and a subtitle:
   - "You · In 61 recordings" for the user (the board draws "You" as a small label before the count);
   - "Needs a new sample on this iPhone" (or Mac) when `needsResample` (existing `DeviceCopy.needsSample`), in amber;
   - "Auto-label off · In 4 recordings" when auto-label is off;
   - else "In 12 recordings" ("In 1 recording"); release 2 puts the contact's organisation first ("Northside Build · In 12 recordings").
   - Tap opens the person page.
4. **"Sharing with"**: the people the user shares with (`SharePerson`) that are not linked to a voice (`voiceProfileID == nil`; a linked person is reached through their voice). Row: a grey disc with the initial, the label, and "Nothing shared yet", "3 recordings · Work", "Invited" or "Waiting for Dana" (the same state text as Settings → Sharing, `settings-redesign.md`). Tap opens Settings' person page.
5. **"Shared with you"**: one row per sender of shared copies: the sender's disc and name and "2 recordings". Tap opens the timeline under All with Whose → Shared with me, filtered to that sender.
6. **Footer:** "Voice profiles sync with iCloud. Each device learns how a voice sounds through its own microphone." and a link "Speaker settings" (opens Settings → Recording). With sync off: "Voice profiles stay on this iPhone. Each device learns how a voice sounds through its own microphone." (`DeviceCopy`).

Ids: `people.screen`, `people.unnamed` (the heading button; value: expanded | collapsed), `people.unnamed.row.<i>`, `.name`, `.discard`, `people.unnamed.showAll`, `people.voices`, `people.voice.<i>` (value: the name), `people.sharingWith.<i>`, `people.sharedWithYou.<i>`, `people.speakerSettings`, `people.discardToast`, `people.discardUndo`.

## A person (P-iPhone-Person; `People/PersonView.swift`, shared by both apps)

- Top bar: back "People", "Edit" (rename: the name becomes a field; Done saves; the existing rename and merge-on-same-name rules).
- Header: a 64 pt disc in the person's colour with the initial, a button labelled "Colour" (the existing `SpeakerColourPicker`); the name (28 pt bold); release 2: the contact's organisation under it ("Northside Build"); the status line ("Recognised automatically · named 18 Nov", the existing profile status copy, "Auto-label off · named 18 Nov" when off).
- **Spaces:** a pill per space the person is in ("Work"; tap: a menu "Open Work" / "Remove from Work"), then a dashed "+ Add to a space" pill (a menu of the spaces the person is not in, then "New Space…"). For "You": the same, with a footnote "Recordings are never filed by your own voice."
- "Auto-label in new recordings" switch (existing).
- **"Voice samples"** with "5 samples" at the right: the existing sample groups, each a header row ("Close · 2", "On this iPhone · from “Site handover with Karan” and “Weekly sync”", play, and "Edit" for a labelled group or "Label" for "Group 2"), then its samples ("“Thanks for coming out. I want to go down the checklist”", "Named by you", "Confirmed by you · short sample", "Added automatically", the clip length "0:14", play, "Sample options"). The iPhone shows the first group's samples and the other groups' headers; tapping a group header expands it. The Mac shows all, with the explainer "Samples that sound alike are grouped. Each group is recognised on its own, and Transcribe keeps at least one sample from every group." Then "Add a sample from a recording".
- **"Appears in"** with "12 recordings": the 2 newest (iPhone) or 5 newest (Mac) as title and duration rows that open the transcript, then "Show all 12" (opens the timeline under All filtered to this person through Search).
- Bottom: "Merge with another voice" and "Forget this voice" (red) on the iPhone; "Merge with Another Voice…" and "Forget This Voice…" with "Past transcripts keep the name." on the Mac. Their sheets and confirmations are today's.
- Release 2 adds the Contact card and the Sharing section (`contact-sharing.md`, board SH-iPhone-Linked).
- Ids: `person.screen`, `person.edit`, `person.colour`, `person.name`, `person.status`, `person.space.<i>`, `person.addToSpace`, `person.autoLabel`, `person.samples`, `person.group.<i>`, `person.group.<i>.edit`, `person.sample.<i>`, `person.addSample`, `person.appearsIn.<i>`, `person.showAll`, `person.merge`, `person.forget`.

## Mac People (P-Mac-People; `Apps/Mac/Sources/People/`)

- Header as Mac home (`home-timeline.md`), with "People" selected and the search field "Search People" (filters the list by name, organisation and sample quotes; no menus).
- Left column (384 wide): the space switcher, "Unnamed voices · 3" (each row with "Name"; "Discard" on hover and in the context menu), "Voices" with "5 voices", "Sharing With", "Shared With You", and at the bottom the same record control and footer as home.
- Right pane: the person page above for the selected voice; for an unnamed voice, the Name sheet's content inline (Listen, Name, Saved voices, Remember, Save and label, Discard Voice); for a person you share with, Settings' person page content.
- Keys: ↑/↓ move through the list, Return names the selected unnamed voice, ⌫ discards it (with Undo), ⌘F focuses the search.

## Name a speaker (T-iPhone-Name; `NameSpeaker/NameSpeakerSheet.swift`)

A sheet over the transcript (iPhone, medium and large detents) or a sheet 440 wide (Mac); opened from a dashed or suggested chip, the Unnamed voices row's "Name", and a turn's speaker name.

1. Header: "Speaker 2 · spoke for 0:13" (secondary, the speaker's `totalSeconds`), the title "Who is this?", and a Close button.
2. **"Listen"**: two clips, the speaker's two longest clean turns, each with a play disc ("Play clip"), the quoted words (one line, cut with an ellipsis) and its length ("0:08"). Without audio on this device (audio sync), the clips show without play disc and the line "Audio is in iCloud. It plays once it's downloaded." 
3. **"Name"**: a field (label "Name"), prefilled with the suggestion's name for a suggested voice, else empty and focused; release 2 adds "From Contacts…" at its right (`contact-sharing.md`; not shown in release 1).
4. **"Saved voices"**: pills of the saved voices (the suggestion first and pressed, then by the most recent appearance, "You" last), then a dashed "+ New person" (clears the field and focuses it). Picking a pill fills the field. Typing a saved name selects its pill.
5. "Remember this voice" switch (on by default) with its subtitle: "Adds this recording to Priya’s voice." for a saved person, "Saves Priya’s voice, so Transcribe recognises them next time." for a new name. Off: names the speaker in this recording only (existing remember-off naming).
6. Primary button "Save and label 14 turns" (the speaker's `turnCount`; "Save and label 1 turn"), disabled while the field is empty.
7. "Not now" (closes; nothing changes) and "Discard Voice" (red; discards as above, closes, shows the Undo toast). Footnote: "Discard keeps “Speaker 2” in this transcript, learns nothing and never asks about this voice again."

- What Save does is today's naming (name, confirm or correct; negatives for a rejected suggestion when another name is chosen; Remember off stores nothing). After Save the sheet closes and the transcript's chips update; the row's inline ask is gone.
- Ids: the existing `AccessibilityID.NameSpeaker` ids stay (`nameSpeaker.sheet`, `.subtitle`, `.title`, `.closeButton`, `.clip.<i>`, `.nameField`, `.savedVoice.<slug>`, `.newPerson`, `.rememberToggle`, `.saveButton` with the button title as value, `.notNowButton`); new: `nameSpeaker.discardButton`, `nameSpeaker.discardNote`, `nameSpeaker.fromContacts` (release 2).

## Seed

`TRANSCRIBE_SEED=canvas` gives People three unnamed voices (Priya? from Physio appointment today; Speaker 4 from Weekly sync yesterday; Speaker 3 from Footy club committee six days ago), five voices (Liam as You, Karan with two sample groups, Mei, Priya needing a new sample, Sam), Dana under Sharing with, and in a `-uiTesting` run with `TRANSCRIBE_SHARING=canvas` Sam under Shared with you with one recording (`home-timeline.md` "Seed"). Karan is in Work, Priya and Mei too, Sam in Renovation.

## As built (tranche 1.6, 2026-12-16)

Kit logic only (`TranscribeKit`), written without a Swift compiler; screens use these names.

- **`LibraryStore+Discard.swift`:** `discardSpeaker(recordingID:key:) -> DiscardedVoice` sets `discardedAt` to the store clock's now, clears `suggestedProfileID`, `matchScore` and `matchMargin`, makes a suggested label `unnamed`, and saves once (the speaker's `discard` and `label` groups sync). It writes no sample or negative and leaves `rejectedProfileIDs`. Discarding an already discarded voice keeps its date and returns no suggestion. `DiscardedVoice` carries the suggestion and its `matchScore`. `undoDiscardSpeaker(_:)` writes `discardUndone` and puts the suggestion back only while it still holds (the speaker still unnamed with no suggestion and no name, the person still here and not rejected since, nobody else in the recording that person or suggested as them); nothing when the voice is not discarded any more; `StoreError.notFound` when the recording or speaker is gone.
- **Who skips a discarded voice:** `Recording.speakersNeedingName` (the old Voices list's waiting rows, the Name sheet), `TranscriptSpeaker.needsName` and `.isAskable` (the transcript's banner and ask), `Rematcher` (never suggested again), `RowAsk`, `PeopleListModel`; naming a discarded voice clears the discard (`nameSpeaker` calls `undoDiscard()`). The first four and naming are one-line changes in lead-owned or other files, handed to the lead with workstream 1.6 (`DiscardVoiceWiringTests` fails until they are in). Matching's cohort still counts the voice.
- **`Features/RowAsk.swift`:** `RowAsk.resolve(recordingID:speakers:isDismissed:)` (pure) and `RowAsk.resolve(recording:profileNames:isDismissed:)` (main actor, finished recordings only): among speakers that are `suggested` with a suggested id and a non-blank name, not discarded, not `mixed` (a voice heard on both streams is asked in the transcript only), and not dismissed (`AskDismissals`, per device), the one with the most `totalSeconds`, the first on a tie. `Candidate.init(_:suggestedName:)` reads a `RecordingSpeaker`. Answers: `call(for: .yes)` is `nameSpeaker(… .existing(profileID: <the person shown>), remember: true)` (what `confirmSuggestion` does, by the id the row showed, as `NameSpeakerModel` saves a confirmation); `call(for: .no)` is `rejectSuggestion`. `answer(_:using:)` makes the call only while the speaker is still suggested as the person shown and not discarded (else nil and nothing changes, so No never rejects someone the user did not see). `toast(for:)`: "Saved as Priya" / "Not Priya". Undo of an answer is not built (the store has no un-name; open below).
- **`Features/PeopleListModel.swift`:** `content(unnamed:people:spaceID:showAllUnnamed:sharingWith:sharedWithYou:)` (the last two added with defaults). `Content` adds `sharingWith`, `sharedWithYou`, `showsShowAll`, `unnamedHeading` ("Unnamed voices · 3", nil when none), `voicesCount` ("5 voices"), `showAllTitle`, `isEmpty`. `UnnamedVoice.title` ("Priya?" / "Speaker 3"). `Person` adds `autoLabel` and `company` (release 2, from Contacts, never stored) and `subtitle(platform:)`: needs a sample (amber, `isWarning`), "Auto-label off · In 4 recordings" (never for "You"), "Northside Build · In 12 recordings", "In 12 recordings"; "You" is drawn by the row from `isMe`. `needsResample` here means `needsSampleHere`: the profile's `needsResample`, or no trusted sample (not automatic, 10 s or more) on this device's channel, so the voice can be asked about here but never recognised. `SharingPerson` (subtitle `SharingCopy.personSubtitle`, `statusText` "Invited"/"Accepted"/"Paused", nil when not invited) and `Sender` (from a `SharedSection`; "2 recordings", "Nothing shared yet"). Sharing with lists people not linked to a voice that is here (a person linked to a voice not here is listed); Shared with you is by name. Both are empty under a space. Readers (main actor): `unnamedVoices(in:profileNames:)`, `person(_:spaceIDs:localChannel:)`, `sharingPerson(_:person:status:)`. The section's subtitle date ("Today · 27 min recording") is the screen's, with the timeline's day form.
- **`Store/LibraryStore+MergeV11.swift`:** `carryV11Links(from:into:)`, called by `mergeProfiles` before it deletes the merged voice: the survivor takes the merged voice's `contactIdentifier` when it has none; every `SharePerson` linked to the merged voice is linked to the survivor (a person already linked to the survivor stays, so two people may share a voice). Tests `MergeV11Tests` (`mergeProfilesCarriesTheLinks` needs the lead change).
- Tests: `DiscardVoiceTests`, `DiscardVoiceWiringTests`, `SyncSuites.SyncDiscardVoiceTests`, `RowAskTests`, `PeopleListModelTests`, `MergeV11Tests`.

## As built (tranche 2.5, 2026-12-16, the Name a speaker sheet)

Branch `rd/t2-name`, written without a Swift compiler. The sheet is restyled in place to T-iPhone-Name and serves the old and new roots, on iPhone and Mac; `NameSpeakerModel.swift` is unchanged and every old id stays, so `NameSpeakerFlowTests` and `MacNameSpeakerTests` are meant to keep passing.

- **`Features/NameSpeakerModel+Redesign.swift` (kit):** `DiscardUndo` (`voice: DiscardedVoice`, `speakerName`, `toast` "Discarded “Speaker 2”"). `NameSpeakerCopy`: `discardTitle`, `notNowTitle`, `undoTitle`, `undoSeconds` (5), `discardNote(_:)`, `discardedToast(_:)`, `audioLine(_:copy:)` (nil with local audio; "Audio is in iCloud. It plays once it's downloaded." while downloading, in iCloud or failed; otherwise the transcript's audio banner text), `discardMessage(for:)` (plain words for `notFound`, `invariant` and anything else). On `NameSpeakerModel`: `offersDiscard(hasName:isDiscarded:)` (only in `.name` mode, for an unnamed or suggested voice with no name, not already discarded; never when correcting a turn), `discardNote`, `discard(using:) -> DiscardUndo` (calls `discardSpeaker`), `savedVoicesInSheetOrder(lastHeard:)` and the pure `sheetOrder(_:suggested:lastHeard:)` (the suggestion first, then the most recently heard, never-heard after, then by name; "You" last), `lastHeard(_:)` (each voice's newest recording date).
- **`NameSpeaker/NameSpeakerSheet.swift`:** `NameSpeakerSheet(context:onDiscard:)`; `NameSpeakerInline(context:onFinish:onDiscard:)` for the Mac People pane (the same form, no close button); `NameSpeakerLookup.recording(_:env:)`. Layout as above: header, Listen card with the audio line, Name field (focused only when empty), Saved voices pills and "+ New person" (in correct mode the recording's other speakers too, as before), scope picker and remember card as before, then a bottom bar with Save (accent, as drawn), "Not now" and "Discard Voice" side by side with the footnote, or "Not now" alone. Discard reports the `DiscardUndo` (to `onDiscard`, else the environment's `showDiscardUndo`), then moves to the walk's next speaker or closes, as Not now does. A failed discard shows its message under Save (`nameSpeaker.discardError`).
- **`NameSpeaker/DiscardUndoToast.swift`:** the environment value `showDiscardUndo` and `View.discardUndoHost(bottomInset:toastID:undoID:)`, which the root applies outside its `.sheet` so the toast outlives the sheet: a glass capsule "Discarded “Speaker 2”" with Undo (`undoDiscardSpeaker`), for at least 5 s (longer under `TRANSCRIBE_TOAST_HOLD`), announced to VoiceOver. People's swipe (2.4) and the transcript chip's "Discard Voice…" can call `showDiscardUndo` too.
- **Lead wiring (handed back):** `.discardUndoHost(...)` on RootView's and MacRootView's sheet host. Without it the discard still works but no toast or Undo shows.
- Ids (`AX+NameSpeaker2.swift`): `nameSpeaker.audioLine`, `.discardError`, `.discardToast`, `.discardUndo`, besides 1.6's `discardButton` and `discardNote`.
- Tests: `NameSpeakerRedesignTests` (kit: when Discard is offered, the note's words, discarding an unnamed and a suggested voice and undoing it, a named voice refused, the pill order, the audio line) and `UITests/iPhone/NameSpeakerRedesignTests.swift` (canvas seed, `-newHome`: a suggested voice opens prefilled with Discard, an unnamed one starts empty, Not now changes nothing, Discard keeps "Speaker 2" and is not offered again, Undo brings "Priya?" back; the last two need the lead wiring).

## Not yet verified

- The tranche 1.6 logic has not been compiled or run (no Swift toolchain in the container): `swift test` on the Mac is the first run.
- The tranche 2.5 sheet has not been compiled or run: the Mac toggle's look in the remember card, the 640 iPhone detent with the taller bottom bar, and `NameSpeakerFlowTests`/`MacNameSpeakerTests` against the restyle are unchecked.
- Open (2.5): Save is accent blue as the board draws it, though the kit keeps accent for playback, selection and links (picked: the board). The Mac sheet is still 480 wide in MacRootView; this file says 440 (picked: 440, a lead change).
- The other screens are not built. Everything here is tested with fakes only (`swift test`, the iPhone simulator, the canvas seed), never on a real device with the real engine before the swap. Discard has never synced through real CloudKit (`RecordingSpeaker.discardedAt` is not in either CloudKit environment).
- Open: whether a discarded voice should also leave the matching cohort (kept in, as specified, because that protects other people from wrong labels; nothing here changes matching).
- Open: Undo after Yes or No on a home row (`home-timeline.md` asks for one): there is no store path that takes back a naming or a rejection (the negative and the rejected id stay). Picked for now: the toast without Undo for Yes/No, Undo only for Discard; a real undo needs a store method that rolls back the sample, the negative and the label.
- Open: a `mixed` voice is not asked on a home row (as the 1.6 brief asked), only in the transcript.
