---
paths:
  - "Apps/Shared/Sources/NameSpeaker/**"
  - "Apps/Shared/AccessibilityIDs/AX+NamingCoach.swift"
  - "Apps/Shared/AccessibilityIDs/AX+NameSpeaker*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/NamingCoach.swift"
  - "**/NamingCoach*"
---

# Naming coach: the one-time prompt, the Mac popover, the payoff toast, the reordered Name sheet

Glass build of 2026-12-19 (workstream W6; decision 1 of the build: "teach naming once"). Boards M-Naming-First, M-Naming-Popover, M-NameSheet, P-Transcript-First, P-Name, P-Name-More. Written without a Swift compiler: **never compiled, never run**. The rules are `NamingCoach` (TranscribeKit, `Features/NamingCoach.swift`, tests `NamingCoachTests`); the views are in `Apps/Shared/Sources/NameSpeaker/`. The Name sheet before this build is in `people.md` "Name a speaker"; matching and what a naming teaches are unchanged.

## Decisions

- **One prompt, once.** "Who’s speaking?" shows on a finished transcript only while the user has no saved person, `AppSettings.namingCoachDone` is false (per device, never synced) and someone in the transcript needs a name. The first naming save anywhere, or Not now, sets `namingCoachDone`. It is the only exception to "no badges or nagging for unnamed voices".
- **Every naming save shows the payoff toast** and sets `namingCoachDone`: "Priya · 14 turns labelled. Recognised automatically in new recordings." (the second sentence only when the store kept a voice sample, `NameResult.sampleStored`). **No Undo**: the store has no un-name. When the name was kept but the voice could not be remembered, `NameSpeakerModel.note(for:)` follows as a second line shown after the first.
- **The first automatic label ever** shows one line, "Recognised Karan automatically.", then never again on this device (`AppSettings.firstAutoLabelSeen`).
- Nothing here changes the store, sync, matching or thresholds. Every save goes through `NameSpeakerModel.save(using:)`.

## As built

- **`NamingCoachCard(recordingID:speakers:)`** (`NamingCoachCard.swift`). Draws nothing unless `NamingCoach.showsPrompt` (saved people counted from a `@Query` of `VoiceProfile`, the recording's stage from a `@Query` by id). Candidates are `NamingCoach.candidates` (needs a name, most talk first, at most 3). One clip per candidate (`CleanSpeech.listenClips`, max 1), read once per set of candidates; with no audio on this device the iPhone shows the quote without a play disc and the Mac no disc.
  - iPhone: a plain card with an accent outline: title, body, the first candidate's clip, "Name Speaker 2" (`router.nameSpeaker` with the other candidates as `followUps`) and "Not now".
  - Mac: an accent-tinted card: up to three rows (play disc, dashed chip, talk time, name field), "↩ Save", "⇥ Next", "Not Now". Tab moves between the fields (the system's own); **Return saves every row whose field holds a name**, each through a fresh `NameSpeakerModel` (so a name typed twice is one person), then the prompt is over. One payoff says them all ("Karan and Priya · 30 turns labelled."). No field is focused when the card appears, so Space still plays.
- **`RecognisedLine(speakers:)`** (same file): decides once per appearance with `NamingCoach.recognisedLine`, keeps the line while that transcript is on screen, and sets `firstAutoLabelSeen` when it first shows.
- **`View.namingPopover(_:)`** (`NamingPopover.swift`; Mac only, the iPhone returns the view unchanged): `.popover(item:arrowEdge: .bottom)` on the caller's view (the transcript's chips line). Content: the speaker's chip and "spoke for 5:02 · 14 turns", one clip, a name field, then a list: saved people that match (a word of the name starts with what was typed; with nothing typed the first 5 in the sheet's order), contacts that match (only with full or limited Contacts access, at least 2 characters, never one already linked to a saved person; it never asks for access), and "New person “Pri”". Return names the highlighted line: by default the first matching saved person, else the new person; ↑/↓ move it; a contact is only chosen on purpose and Save links it as From Contacts… does. A click on a line names at once. "Remembered for next time" shows while `rememberEffective`. "⇥ Next" (the key and a button) moves to the next follow-up that still needs a name without saving. "More…" closes the popover and opens the Name sheet for the same context. After a save the popover closes. The system's own popover material; no glass call.
- **`NamingSuggestions`** (same file): `people(_:typed:limit:)` and `contacts(typed:book:limit:)`, used by the popover and the iPhone sheet's pills.
- **Payoff toast** (`NamingPayoffToast.swift`): `EnvironmentValues.showNamingPayoff`, set by `discardUndoHost(…)` (`DiscardUndoToast.swift`), which both roots already apply outside their sheets, so no root changed. The host draws `NamingPayoffToast` (the kit's `GlassToast`, id `namingCoach.payoffToast`) above the Discard Undo toast, one line at a time for 4 s each (or the UI tests' toast hold), announced to VoiceOver; a new payoff replaces the one showing. `NamingPayoff.saved(name:turns:result:)` builds it from a `NameResult` (the note after a line break); `NameSpeakerModel.payoffName` is the name it says.
- **The Name sheet** (`NameSpeakerSheet.swift`):
  - iPhone (P-Name): header, Listen, Name, **pills under the field** (saved people matching what is typed, or the first 4 with nothing typed, with their usual `nameSpeaker.savedVoice.<slug>` ids; then up to 2 matching contacts), **Save**, then **Not now** and **More options**. More options holds Saved people (with the other speakers in "Who said this?" and "+ New person"), From Contacts…, the scope control, Remember this voice, the both-streams note, and Discard Voice as a pill with its note. It starts closed, except for a suggestion being asked about, "Who said this?" and a voice heard on both streams. The pills under the field show only while it is closed, so no id is on screen twice. The sheet's first detent is 540 pt while it is closed and 640 pt once open (`NameSheetCompactDetent`, `NameSheetDetent`), never pulled down from full height.
  - Mac (M-NameSheet): everything always shown, in today's order, buttons in the bar under the form; From Contacts… stays beside the field; **Return in the name field saves**; "Not Now" in title case.
  - Both: "Saved voices" reads "Saved people"; a save that names someone calls `showNamingPayoff` and sets `namingCoachDone` (a turn moved to another speaker here does neither).
- **Ids**: `AX.NamingCoach` (`card`, `title`, `body`, `nameButton`, `notNow`, `clip(i)`, `field(i)`, `error`, `payoffToast`, `recognisedLine`) and `AX.NamingPopover` (`popover`, `subtitle`, `clip`, `nameField`, `suggestion(slug)` with `new` and `contact-<i>`, `nextButton`, `moreButton`, `error`) in `AX+NamingCoach.swift`; `nameSpeaker.moreOptions` (value Open | Closed) and `nameSpeaker.contactSuggestion.<i>` in `AX+NameSpeaker2.swift`. Every older `nameSpeaker.*` id is kept.

## Who calls what

- The transcript (W5) places `NamingCoachCard` and `RecognisedLine` under the header and holds the popover's `NameSpeakerContext?`. People's inline field and a row's Yes (W10) call `showNamingPayoff` and set `namingCoachDone` themselves.

## Not yet verified

- Nothing here has compiled or run. Least sure: `.onKeyPress(.tab)` reaching a focused Mac text field (the Next button is the sure path); `presentationDetents(_:selection:)` with two custom detents; the popover re-presenting when Tab swaps its item; a sheet opened 200 ms after the popover closes ("More…"); the payoff toast hidden under the iPhone's Name sheet while its walk goes on (the last one shows once the sheet closes).
- UI tests that open the iPhone sheet on a plain unnamed voice and expect Remember, Discard Voice, the scope control or From Contacts… without opening More options first will fail until they tap `nameSpeaker.moreOptions` (`NameSpeakerRedesignTests`, `NameSpeakerFlowTests.testShortSpeakerToSavedVoiceKeepsRemember`, `ContactsRedesignTests`' From Contacts… tests). Seeds with no saved person (`twoSpeakersUnnamed` (note: Liam is a saved person in that seed, so the card does not show there; the UI tests use `empty` + `newVoices`)) now show the prompt on the transcript.
- Open: the Mac card names several people with one Return; a failed save after an earlier row saved leaves the card gone (a person now exists) with the error only in the log. Tab in the popover moves on without saving what was typed.
- Not built: Undo on the payoff toast (no store path); the boards' two-line suggestion pills ("Priya / Saved person") on the iPhone: the sheet's own pills are used.
