---
paths:
  - "Apps/Shared/Sources/Transcript/TranscriptView.swift"
  - "Apps/Shared/Sources/Transcript/TurnRow.swift"
  - "Apps/Shared/Sources/Transcript/TranscriptHeader.swift"
  - "Apps/Shared/Sources/Transcript/TranscriptPlayer.swift"
  - "Apps/Shared/Sources/Transcript/ChatPanel.swift"
  - "Apps/Shared/Sources/Transcript/SummarySection.swift"
  - "Apps/Shared/Sources/Transcript/Chat*.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Chat2.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/ChatPanelRules.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SummaryCardLayout.swift"
  - "Apps/Shared/Sources/Recording/RecordingView.swift"
  - "Apps/Shared/Sources/Processing/**"
  - "Apps/Mac/Sources/Recording/MacRecordingWindow.swift"
  - "Apps/Mac/Sources/Recording/CallPromptPanel.swift"
  - "Apps/Mac/Sources/Recording/MacRecordControl.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/RecordingDark*.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Transcript.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Recording.swift"
---

# Transcript, chat, recording and processing (redesign of 2026-12-16)

The transcript gets a header with the space, people chips that are the names, a summary card that opens in place, turns with a time column and a speaker bar, a player capsule, and chat in a sheet (iPhone) or a side panel (Mac). Recording becomes a dark screen with large live text. After stopping, a card shows the three processing steps. Decided 2026-12-16 (Liam: "go with your recommendations"; the lead's `contracts.md`). Boards: T-iPhone-Transcript, T-Mac-Transcript, T-iPhone-Chat, T-iPhone-ChatStates, T-iPhone-Name (the transcript under the sheet), R-iPhone-Recording, R-Mac-Recording, R-iPhone-Processing, R-Mac-CallPrompt, R-Mac-CallEnded. Status: specified 2026-12-16; the transcript (tranche 2.6) built the same day, not compiled or run ("As built (tranche 2.6)"); 2.7, 2.8 and 2.14 not built. What the controls do is unchanged and stays in its rule file: Copy and tap-to-play (`ui-redesign.md`), the summary's content, collapse, provenance and "Summarise again with" (`summaries-ui.md`, `summaries-ui-section.md`), chat (`summaries-ui.md`, `model-providers.md`), naming (`people.md`), Mac audio and the source (`mac-audio.md`), the call prompt (`call-prompt.md`), shared transcripts (`sharing-ui.md`).

## Transcript (T-iPhone-Transcript; `TranscriptView.swift`, `TranscriptHeader.swift`, `TurnRow.swift`, `TranscriptPlayer.swift`)

### Top bar (iPhone)

Back (label "Recordings", a chevron only), then at the right "Copy with speakers and times" (the existing Copy control: tap copies with speakers and times, touch and hold for text only) and "More options" (⋯: Rename…, Tags…, Move to Space ▸, Share…, Export…, Summarise Again ▸, Delete Recording…; existing items keep their place and wording). 44 pt targets, no background until content scrolls under them (then glass).

### Header

- Title (24 pt bold; iPhone 20 pt side padding), then the subtitle (14 pt secondary): "Yesterday · 4:10 pm · 42 min · Work" with the space name semibold and tappable (the space sheet, `spaces.md` "Moving a recording"); "No space" when none; the Mac adds the source before the space ("Yesterday, 4:10 pm · 42 min · Microphone · Work"; the Mac board's comma after the day is the Mac's form).
- **Chips** (wrapping): one per speaker in order of first speaking: a named or auto-labelled person as a filled pill in their tint with their colour's dark shade ("Karan", 30 high, radius 30), with a small chevron on the one that has a menu open; an unnamed voice as a dashed pill "Speaker 2" in its slot colour; a suggested voice as "Priya?" (dashed, slot colour) that opens the Name sheet with the suggestion; then the tags as grey chips ("Clients", 28 high), then "+ Add tag". A speaker chip opens a menu: "Rename…" (Name sheet), "This isn't Karan" (correct), "Play Karan's turns" (filters playback), "Open Karan" (person page), "Discard Voice…" for unnamed voices (`people.md`).
- "Shared with Sam" (13 pt link with a person symbol) when the recording is shared with anyone ("Shared with Sam and Dana", "Shared with 3 people"); it opens the share sheet. Not shown for shared copies, which show "From Sam" instead.
- **Summary card** (white, radius 20): "Summary" heading row (13 pt semibold secondary, a leading symbol, a trailing chevron that turns when expanded), the overview clamped to 3 lines. The whole card is a button that expands in place (iPhone) to the full summary (Key points, Decisions, Action items with owners) and its footer: the provenance line "qwen3:14b · this Mac" as the "Summarise again with" menu, "Check important details in the transcript.", and "Show less". This is the existing summary section with a new collapsed look; its states (making, waiting, declined, failed, partial) and wording are `summaries-ui-section.md`'s. Mac: the card is expanded by default when the window is wide enough (pane ≥ 640 wide), as the Mac board.

### Turns

- Each turn is one button (tap plays from its start; the transcript follows playback, `ui-redesign.md`): a time column 42 wide, right-aligned, 12 pt tabular ("0:04"), then a 3 pt bar in the speaker's colour and, 10 pt in, the speaker's name (13 pt semibold in the colour's dark shade) and the text (16/23).
- The name shows only when the speaker changes (CLAUDE.md "Design tokens"; the board alternates speakers so every turn shows it). Unnamed: "Speaker 2" in its slot colour, no dash.
- The playing turn: an 8 % accent background (radius 12), its time accent and semibold; the phrase under the playhead marked with a 20 % accent highlight (radius 4) when word timings exist.
- Processing and failed recordings show turns without names (R-iPhone-Processing).

### Player (`TranscriptPlayer.swift`)

A glass capsule above the bottom: Play/Pause (label "Play"/"Pause"), a waveform of 3 pt bars coloured by speaker, faded where not yet played, as the position slider (label "Position", value "0:12 of 42:10"), "0:12 / 42:10" (13 pt tabular), and "Speed" ("1×", cycles 1×, 1.25×, 1.5×, 2×, 0.75×). Hidden without audio here: the existing audio-state line takes its place (`audio-sync.md`).

### Chat entry (iPhone)

A floating field-shaped button at the bottom, 48 high, radius 24, glass: a sparkle symbol and "Ask about this conversation" with a send disc; it opens the chat sheet with the field focused. When chat can't run on this device it still shows and opens the sheet in its "can't run" state (below). Shared copies show it too (chat with a shared transcript is unchanged, `sharing-ui.md`).

### Mac transcript pane

Header row: title (22 pt bold) and subtitle; at the right "Chat" (a toggle, pressed while the panel is open; ⌘J), "Share ▾" (Share… and the existing export and copy-as items), "Copy ▾" (Copy with Speakers and Times, Copy Text Only, Copy Summary), "More" (⋯). Then the chips row (with "Shared with Sam" at its end), the summary card, the turns, and the player at the bottom of the pane.

Ids (new, `AX+Transcript.swift`): `transcript.subtitle`, `transcript.space`, `transcript.chip.<i>` (value: named | autoLabelled | suggested | unnamed), `transcript.sharedWith`, `transcript.summaryCard`, `transcript.turn.<i>` (value: playing when it is), `transcript.player`, `transcript.player.position`, `transcript.player.speed`, `transcript.askField`, `transcript.chatToggle` (Mac). Existing Copy, tag, summary and player ids stay where the control is the same.

### As built (tranche 2.6, 2026-12-16; compiled by nobody yet, no test run)

- **Kit** (`Features/TranscriptSpaceControl.swift`, `Features/TranscriptChips.swift`): `TranscriptSubtitle.make` (the phone line "Yesterday · 4:10 pm · 42 min · Work", the Mac's "Yesterday, 4:10 pm · 42 min · Microphone · Work"; an untitled recording leaves the day and time out, since its title is the date; "No space"; `day`, `sourceName`, `spaceName`), `TranscriptSpaceControl` (the options: the spaces in switcher order, then "No space"; `writes`: a pick writes unless the recording is already there by hand; `fallbackExplanation` when the store cannot explain), `TranscriptChips` (chips in order of first speaking, their kind, menus and Discard wording; a discarded voice that is not named is `.discarded`, never "unnamed"), `TranscriptSpeakerPlayback` (Play Karan's turns: start, and per turn entered keep playing, seek to their next turn, or stop after their last). Tests: `TranscriptSpaceControlTests`, `TranscriptChipsTests`.
- **New home only** (`env.usesNewHome`; old roots unchanged): the title block in the content (`TranscriptHeadline`: 24 pt iPhone, 22 Mac, renamed in place with a SwiftUI field and `TitleEdit`; ⋯ Rename… starts it), the subtitle with the space as a button (`TranscriptSpaceSheet`: a medium-detent sheet on the iPhone, a popover on the Mac; the reason from `LibraryStore.spaceExplanation`, reached by a cast since `LibraryStoring` lacks it, else the fallback; a pick calls `setSpace(_:for:byHand: true)`), the people chips (`TranscriptPeopleChips`, `TranscriptChipPill`; Rename… opens the Name sheet, This isn't Karan opens it in correct mode, Open Karan pushes `.person`, Discard Voice… confirms, then `discardSpeaker` and a toast, no Undo), the tags line under the chips (its own row, not in the chips' flow), then the ask row, sharing line, summary and cards as before. iPhone: the bar holds only ⋯ and Copy, and shows the title once the in-content title has scrolled away; "Ask about this conversation" (`TranscriptAskField`) above the player opens the chat. Mac: no window toolbar items; a pane header row (`safeAreaBar` at the top) with Chat (a toggle), Share ▾ (Share With…, Share…, Export…), Copy and ⋯. Play Karan's turns shows "Playing Karan's turns ×" above the player (`TranscriptPlayFilterBar`); a tapped turn, a scrub, a chat time or × ends it.
- **Both roots**: turns have the time column (42 pt iPhone, 36 Mac, 12 pt tabular, accent semibold while playing), the bar then the name (13 pt) and text (iPhone 16/23, Mac 15/22), and an 8 % accent wash (radius 12); at accessibility sizes the old stacked header comes back. The turn's value is `playing` while it plays. A discarded voice draws as a plain grey pill in the classic speakers line too. The processing layout's paragraphs are unchanged (2.8).
- **Not done**: the player is not restyled (its look is the kit's `PlayerBar`) and `transcript.player`, `.position`, `.speed` are not applied (`player.bar`, `player.scrubber`, `player.speedButton` stay); "Shared with Sam" keeps the existing `TranscriptSharingLine` (`transcript.sharedLine`), so `transcript.sharedWith` is unused; Move to Space ▸ in ⋯ is the lead's (`TranscriptMenu.swift`); the Mac chat falls back to the transcript's own state when the root hands no `transcriptChatPresented` binding.
- UI tests (compiled by nobody, never run): `TranscriptRedesignTests` (iPhone) and `MacTranscriptRedesignTests`, both `-newHome`, `canvas` seed, route `transcript:1`/`transcript:2`.

## Chat (T-iPhone-Chat, T-iPhone-ChatStates, T-Mac-Transcript; `ChatPanel.swift`)

- iPhone: a sheet over the transcript (the transcript stays visible above at the medium detent), title "Chat", "Done" at the right, "New chat" (label) at the left. Mac: a side panel 340 wide at the right of the transcript pane, title "Chat", "New Chat" (label), toggled by "Chat" and ⌘J (closes with Esc while its field is empty).
- Messages: the question in a right-aligned ink-on-grey bubble; the answer as plain text with lists, its times ("0:19") as accent links that play that moment (existing); "Copy" under each answer.
- The field "Ask about this conversation" with "Send" (label), which becomes "Stop" while answering; "Answering" shows as the answer's first line until text arrives.
- States (the ChatStates board): a new chat shows "Answers are made on this iPhone from this transcript. Chats aren’t saved." and two suggestions as pills, "What was decided?" and "Who agreed to do what?"; after a problem the answer ends "Stopped" with "The answer was cut short." or reads "Couldn’t answer that."; when no model is ready on this device: "Chat needs a model that’s ready on this iPhone. Check Settings → Summaries." with "Open Settings" (opens Settings → Summaries). The explainer for the states board ("Ask about one recording. The answer is made on this device from its transcript, and a time in an answer plays that moment.") is the sheet's empty-state paragraph above the suggestions on the first chat a device ever opens (`AppSettings.chatExplainerSeen`).
- Behaviour, model choice and what is sent are unchanged (`summaries-ui.md` "Chat", `model-providers.md`). Chats are never saved.
- Ids: `chat.sheet` (iPhone), `chat.panel` (Mac), `chat.done`, `chat.new`, `chat.field`, `chat.send`, `chat.stop`, `chat.suggestion.<i>`, `chat.answer.<i>`, `chat.answer.<i>.copy`, `chat.time.<i>.<j>`, `chat.openSettings`; existing chat ids stay where they match.

### Chat and summary card as built (tranche 2.7, 2026-12-16, branch `rd/t2-chat`; not compiled, not run)

- Restyled in place in `ChatPanel.swift` and `SummarySection.swift`, for both platforms and both roots; every existing id, label, value and behaviour is kept (`chat.panel`, `chat.newChat`, `chat.done`, `chat.field`, `chat.send`, `chat.stop`, `chat.note`, `chat.suggestion.<i>`, `chat.message.<i>`, `chat.unavailable`, `chat.openSettings`, and the `transcript.summary.*` ids). The spec's `chat.new` was not added: the id stays `chat.newChat`.
- Rules are in the kit, tested by `ChatPanelRulesTests` and `SummaryCardLayoutTests`:
  - `ChatPanelRules` (Copy under a finished, non-empty answer; the copied text without the brackets of its times; Open Settings only when the reason is `notSetUp`, or the list holds more than Apple's model; a spinner only for `modelNotReady`).
  - `ChatRedesignCopy` holds the wording.
  - `ChatExplainerStore` keeps the explainer's seen flag in `AppSettings.userDefaults` under the settings' fake prefix plus `chat.explainerSeen`. It is not an `AppSettings` property, so no lead change was needed. It shows on the first chat a device ever opens, on both platforms, and is marked seen when the panel appears.
  - `SummaryCardLayout.startsExpanded` decides the Mac's default: expanded only on the Mac, only under the new home (`env.usesNewHome`), and only when the card is 600 or more wide (about a 640-wide pane). It is decided once, at the first measured width; otherwise the card is collapsed, as decided on 2026-12-11. The old root therefore keeps collapsed, and `MacSummaryTests` still expect Collapsed.
  - `SummaryOwnerColours` tints an action item's owner chip with the colour of the named or auto-labelled speaker of that name (folded, first wins), or leaves it neutral.
- Views: `ChatStyle` (sizes per platform, `ChatPillLabel`, `ChatDisc`), `ChatCopyButton` ("Copy" → "Copied" for 1.5 s, announced, id `chat.answer.<i>.copy`), and in `SummarySection.swift` `SummaryStyle`, `SummaryDisclosureLink` and `SummaryLists(ownerSlots:)`. Group headings are now in sentence case. `SummaryDisclosureButton` is kept for `SharedSummarySection`.
- Chat: the empty state is a white card holding the explainer, the note and the suggestion pills. The field is a rounded capsule with a Send disc (accent; grey when it can't send) that becomes an ink Stop disc. The question bubble is ink at 7%. The answer is wrapped in `chat.answer.<i>` (a container) with Copy under it. On iPhone the panel itself carries `chat.sheet` when it has `onDone`: TranscriptView must not apply it again.
- Summary card: the heading row has a chevron button (`transcript.summary.header`, value Expanded or Collapsed) and the row toggles on a tap. "Show more" and "Show less" stay as accent links with a chevron. On iPhone the card is a white `surfaceCard`; on the Mac it is a grey card with radius 14.
- iPhone "Open Settings": when no `onOpenSettings` is passed, the sheet closes and `.settings` is pushed (Summaries is a section of the Settings root). TranscriptView should pass it explicitly.
- Not done:
  - `chat.time.<i>.<j>`: a time is a link inside one `Text`, so it can't carry an id.
  - Times in weight 600 without an underline: that needs `ChatCitations`, which another workstream owns.
  - `transcript.summaryCard`: it duplicates `transcript.summary`.
- Tests: `UITests/iPhone/ChatRedesignTests.swift`, 5 tests on the canvas seed with `-newHome`: explainer and suggestions, Copy, Done, an ineligible phone, and the summary heading toggles. `modelNotReady` is not UI-tested, because the spinner may keep XCUITest from going idle.

## Recording (R-iPhone-Recording, R-Mac-Recording; `RecordingView.swift`, `MacRecordingWindow.swift`)

- **Dark always:** ground ink `#0E1116`, white text, controls on 12 to 14 % white; record red only for the dot and the live caret. Colours and the live text from `TranscribeDesign/Components/RecordingDarkPalette.swift` (`RecordingDarkPalette`, `RecordingLiveText`; tranche 1.10, `redesign-kit.md`).
- Top: "Minimise recording" (iPhone; chevron down; the home's Now card then shows the recording) or "Hide recording window" (Mac), a centre capsule with the red dot, "Recording" and the elapsed "12:04" (tabular), and "More options" (⋯: Tags…, Language ▸, Discard Recording… (red, with its existing confirmation), on the Mac also Recording Source ▸ disabled while recording).
- Mac only, under it: "Recording the microphone and Mac audio" (or "Recording the microphone", "Recording Mac audio"), two meters "Microphone" and "Mac audio" (role meter), and the existing headphones hint "Use headphones so the other side isn’t recorded twice." and silent or stopped notes (`mac-audio.md`).
- **Chips** (centred, 34 high): the language ("Automatic", with a globe; a menu of languages; changes the recording's language), the space ("Work": the space the device rule will give, else "No space"; a menu of spaces and "No Space"; choosing sets it by hand, `spaces.md`), and "+ Tag" (the tag picker; with tags it shows them).
- **Live text:** large (26/35 medium), bottom-aligned, newest at the bottom with a red caret after the last word; older lines dim to 72 % white; it scrolls up as words arrive and stays display-only, without speaker labels (CLAUDE.md "Speech stack").
- Note (13 pt, 72 % white, centred): "Transcribed on this iPhone. Speakers are separated when you stop." (`DeviceCopy` for "this Mac").
- Controls: "Pause" (52 pt, labelled under it; becomes "Resume"), "Stop recording" (84 pt, the record key's stop look), "Mark this moment" (52 pt, labelled "Mark"; a short haptic and the count "3 marks" under it). The Mac shows the same three without labels under them.
- Ids: the existing recording ids stay (`recording.*`); new: `recording.languageChip`, `recording.spaceChip`, `recording.tagChip`, `recording.liveText`, `recording.note`, `recording.markCount`.

## After you stop (R-iPhone-Processing; `Processing/`)

- The transcript opens at once with the header ("Sat 12 Dec · 3:05 pm" as the title until a title is made; "12 min · Work"), a dashed chip "Speakers pending", "+ Add tag", and the turns without speaker names as soon as they exist.
- Over the lower half, a **Processing card** (white, radius 24, shadow): "Working out who said what" (heading), "This happens on your iPhone. You can leave and come back.", then three steps, each with a state symbol (done check, spinner, empty circle) and a subtitle: "Transcribed" / "Parakeet, on device"; "Separating speakers" / "Listening for different voices · 60%"; "Matching saved voices" / "Compares with your saved voices"; footer "Step 2 of 3" and "Nothing leaves this iPhone". Buttons: "Continue in background" (closes the transcript back to home, where the row shows its processing state) and "Show transcript now" (hides the card; a small pill "Separating speakers · 60%" stays at the bottom, the existing `CollapsedProgressPill`).
- The step states come from the existing processing stages (`RecordingStage`); the percentages from the existing progress. When the recording is waiting (setup, Low Power Mode), the card shows the existing waiting reason in place of the steps.
- Mac: the same card in the transcript pane, without "Continue in background" (the window stays), with "Hide" in place of "Show transcript now".
- Ids: `processing.card`, `processing.step.<i>` (value: done | running | waiting), `processing.continueInBackground`, `processing.showTranscript`, `processing.pill`.

## Call prompt (R-Mac-CallPrompt, R-Mac-CallEnded; `CallPromptPanel.swift`, `MacRecordControl.swift`)

Shipped in Mac 0.9.0 (`call-prompt.md`); tranche 2.14 only compares the shipped panels with the boards and fixes differences: "Microsoft Teams is in a call", the field "Meeting name (optional)", "Records your microphone and Mac audio. Let everyone know you’re recording.", "Not Now" and "Record"; and "The Microsoft Teams call ended", "Transcribe is still recording.", "Keep Recording" (Esc) and "Stop Recording". The record control on Mac home is the capsule in `home-timeline.md`.

## Not yet verified

- Only the transcript (2.6) is built, and it has not been compiled or run. Everything will be built and tested with fakes only (the fake engine's scripted live text and processing, the canvas seed's "Site handover with Karan" for the transcript and chat, `swift test`, the iPhone simulator), never on a real device with the real engine before the swap. The large live text has not been tried with the real engine's 2 s steps, and the dark recording screen not in bright light or with Increase Contrast.
- Open: whether the Mac's summary card should start expanded (specified: expanded when the pane is wide) or collapsed as on the iPhone and as `summaries-ui-section.md` decided on 2026-12-11 ("Collapsed by default each time a transcript opens"); until Liam decides, follow the Mac board.
- Nothing here is built. It will be built and tested with fakes only (the fake engine's scripted live text and processing, the canvas seed's "Site handover with Karan" for the transcript and chat, `swift test`, the iPhone simulator), never on a real device with the real engine before the swap. The large live text has not been tried with the real engine's 2 s steps, and the dark recording screen not in bright light or with Increase Contrast.
- Open: whether the Mac's summary card should start expanded (specified: expanded when the pane is wide) or collapsed as on the iPhone and as `summaries-ui-section.md` decided on 2026-12-11 ("Collapsed by default each time a transcript opens"); until Liam decides, follow the Mac board. Built (2.7): expanded on the Mac under the new home when the card is 600 or more wide. After the swap, `MacSummaryTests.testSummaryExpandsWithShowMore` must expect Expanded on a wide window.
- Chat and summary card (2.7): never compiled or run. Not verified: the nested `chat.sheet` and `chat.answer.<i>` containers as XCUITest sees them, the Mac's first-width decision, the sentence-case headings and new look in the shared transcript's summary, Dynamic Type at the largest sizes, and dark mode.
