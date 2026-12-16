---
paths:
  - "Apps/Shared/Sources/Transcript/TranscriptView.swift"
  - "Apps/Shared/Sources/Transcript/TurnRow.swift"
  - "Apps/Shared/Sources/Transcript/TranscriptHeader.swift"
  - "Apps/Shared/Sources/Transcript/TranscriptPlayer.swift"
  - "Apps/Shared/Sources/Transcript/ChatPanel.swift"
  - "Apps/Shared/Sources/Transcript/SummarySection.swift"
  - "Apps/Shared/Sources/Recording/**"
  - "Apps/Shared/Sources/Processing/**"
  - "Apps/Mac/Sources/Recording/MacRecordingWindow.swift"
  - "Apps/Mac/Sources/Recording/CallPromptPanel.swift"
  - "Apps/Mac/Sources/Recording/MacRecordControl.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/RecordingDark*.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Transcript.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Recording.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Recording2.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/RecordingScreen.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/ProcessingCard.swift"
  - "UITests/iPhone/RecordingRedesignTests.swift"
---

# Transcript, chat, recording and processing (redesign of 2026-12-16)

The transcript gets a header with the space, people chips that are the names, a summary card that opens in place, turns with a time column and a speaker bar, a player capsule, and chat in a sheet (iPhone) or a side panel (Mac). Recording becomes a dark screen with large live text. After stopping, a card shows the three processing steps. Decided 2026-12-16 (Liam: "go with your recommendations"; the lead's `contracts.md`). Boards: T-iPhone-Transcript, T-Mac-Transcript, T-iPhone-Chat, T-iPhone-ChatStates, T-iPhone-Name (the transcript under the sheet), R-iPhone-Recording, R-Mac-Recording, R-iPhone-Processing, R-Mac-CallPrompt, R-Mac-CallEnded. Status: specified 2026-12-16, not built (tranche 2.6, 2.7, 2.8 and 2.14). What the controls do is unchanged and stays in its rule file: Copy and tap-to-play (`ui-redesign.md`), the summary's content, collapse, provenance and "Summarise again with" (`summaries-ui.md`, `summaries-ui-section.md`), chat (`summaries-ui.md`, `model-providers.md`), naming (`people.md`), Mac audio and the source (`mac-audio.md`), the call prompt (`call-prompt.md`), shared transcripts (`sharing-ui.md`).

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

## Chat (T-iPhone-Chat, T-iPhone-ChatStates, T-Mac-Transcript; `ChatPanel.swift`)

- iPhone: a sheet over the transcript (the transcript stays visible above at the medium detent), title "Chat", "Done" at the right, "New chat" (label) at the left. Mac: a side panel 340 wide at the right of the transcript pane, title "Chat", "New Chat" (label), toggled by "Chat" and ⌘J (closes with Esc while its field is empty).
- Messages: the question in a right-aligned ink-on-grey bubble; the answer as plain text with lists, its times ("0:19") as accent links that play that moment (existing); "Copy" under each answer.
- The field "Ask about this conversation" with "Send" (label), which becomes "Stop" while answering; "Answering" shows as the answer's first line until text arrives.
- States (the ChatStates board): a new chat shows "Answers are made on this iPhone from this transcript. Chats aren’t saved." and two suggestions as pills, "What was decided?" and "Who agreed to do what?"; after a problem the answer ends "Stopped" with "The answer was cut short." or reads "Couldn’t answer that."; when no model is ready on this device: "Chat needs a model that’s ready on this iPhone. Check Settings → Summaries." with "Open Settings" (opens Settings → Summaries). The explainer for the states board ("Ask about one recording. The answer is made on this device from its transcript, and a time in an answer plays that moment.") is the sheet's empty-state paragraph above the suggestions on the first chat a device ever opens (`AppSettings.chatExplainerSeen`).
- Behaviour, model choice and what is sent are unchanged (`summaries-ui.md` "Chat", `model-providers.md`). Chats are never saved.
- Ids: `chat.sheet` (iPhone), `chat.panel` (Mac), `chat.done`, `chat.new`, `chat.field`, `chat.send`, `chat.stop`, `chat.suggestion.<i>`, `chat.answer.<i>`, `chat.answer.<i>.copy`, `chat.time.<i>.<j>`, `chat.openSettings`; existing chat ids stay where they match.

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

## Recording and processing as built (tranche 2.8, 2026-12-16; branch `rd/t2-recording`, never compiled)

- **Both roots get the new look**; the test ids follow the root (`AppEnvironment.usesNewHome`), since one element cannot carry two ids and the old root's UI tests read the old ones until the swap: live text `recording.liveTranscript` (old) / `recording.liveText` (new); the card `processing.panel` / `processing.card`; steps `processing.step.<slug>` with value inProgress / `processing.step.<i>` with value running (`ProcessingCard.value`); `processing.showTranscriptNow` / `processing.showTranscript`; the pill `processing.collapsedPill` / `processing.pill`. Every other id and label is unchanged on both roots (`stopButton` "Stop recording" / "Stop recording, paused", `pauseButton` "Pause recording" / "Resume recording", `levelMeter*`, `source`, `headphonesHint`, `macAudioNote*`, `Menu.*`, `continueInBackground`, `heading`, `stepCounter`, `progressBar`, `retrySetup`, the `AX.Setup.processing` ids).
- **Kit (pure, Swift Testing):** `RecordingScreen` (`RecordingScreenTests`): the language chip's title, the space chip (`spaceChip(currentSpaceID:setByHand:spaces:deviceID:)`: the recording's space if it still exists; "No space" when set by hand to none; else what the device rule would file (`SpaceFiling.space(for:)`); else "No space"; nil, so no chip, with no spaces), the tag chip ("+ Tag", "Clients", "Clients +2"), the captions ("Pause"/"Resume", "Mark"/"1 mark"/"3 marks"), the note per platform, the Mac meter's 16 segments (`litSegments`, peak of the last three levels). `ProcessingCard` (`ProcessingCardTests`): each step's indicator, value and spoken state; `showsSteps` (new root: a recording waiting for setup, for a recording or after the system stopped background work shows its waiting reason instead of the steps; waiting its turn still lists them; old root always lists them); `buttons` (setup failed: Try again, no leave button; Mac new root: no leave button and "Hide"; else `DeviceCopy.processingLeaveButton` and "Show transcript now").
- **Recording screen** (`RecordingView.swift`, `RecordingChipsRow.swift`, `RecordingDarkControls.swift`): the content sets `.colorScheme(.dark)` (menus, the Mac's Picker and alerts on it are dark; the tag picker sheet keeps the app's look). Plain fills on the ink ground, not glass (the screen is the surface). `RecordingLayout` holds the board sizes per platform; `recordingFont` scales with Dynamic Type on the iPhone and is fixed on the Mac. The chips row reads only the recorder's id and state (menus are not rebuilt by the timer or the words); the space chip shows on the new root only. The live text keeps the word-by-word reveal and the top fade; the caret is a drawn 3 × 26 bar (Mac 2 × 18) as a template image inside the `Text`, still blinking through `CaretBlinkRenderer`. The Mac meters are `SegmentMeter` rows with a 76 pt caption; the single-source Mac key keeps `recording.levelMeter`. ⋯ on the Mac adds a disabled Recording Source picker (`recording.menu.source`). iPhone captions sit under Pause and Mark; the mark caption is `recording.markCount` only once there is a mark (before that it is hidden from VoiceOver, as is the pause caption, which repeats the button).
- **Mac window** (`MacRecordingWindow.swift`): `.containerBackground(RecordingDarkPalette.background, for: .window)`, so the title-bar strip is ink too.
- **Processing card** (`ProcessingPanel.swift`; same initialiser, so `TranscriptView` is unchanged): a plain `surface` card, radius `DS.Radius.nowCard` (24 iPhone, 16 Mac), the board's shadow (0, 10, 30, 16 %) on the iPhone and a hairline plus a light shadow on the Mac; padding 18/18/12/18; heading 18 bold, message 14 secondary; steps with a 22 pt indicator (done: a green disc #247246 with a white check, #6BB98B with an ink check in dark mode; running: the system spinner; waiting: a 2 pt ring at 18 % ink; skipped: the ring with a minus), titles 15 semibold ink once started and regular secondary before, subtitles 13 secondary; a 5 pt accent bar, "Step 2 of 3" and the lock line. The leave button is accent-filled (`onAccent` text, 50 high, a capsule), as the board draws it; the collapse button is a 40 pt `LinkButton`. The grabber is gone. The step subtitles stay `ProcessingViewState`'s ("Compared with Liam and Karan"), not the board's "Compares with your saved voices". `CollapsedProgressPill` stays glass (a floating control) and keeps its place (`TranscriptView`'s top bar, not the bottom the spec names).
- **Tests:** kit `RecordingScreenTests`, `ProcessingCardTests`; iPhone `RecordingRedesignTests` (`-newHome`, canvas seed at 2026-12-16 15:30): the chips' values, the note, `recording.liveText`, choosing the space by hand and back, the mark count and pause, minimise to the Now card (value recording), and the card's indexed steps, Continue in background and Show transcript now to `processing.pill`.

## Call prompt (R-Mac-CallPrompt, R-Mac-CallEnded; `CallPromptPanel.swift`, `MacRecordControl.swift`)

Shipped in Mac 0.9.0 (`call-prompt.md`); tranche 2.14 only compares the shipped panels with the boards and fixes differences: "Microsoft Teams is in a call", the field "Meeting name (optional)", "Records your microphone and Mac audio. Let everyone know you’re recording.", "Not Now" and "Record"; and "The Microsoft Teams call ended", "Transcribe is still recording.", "Keep Recording" (Esc) and "Stop Recording". The record control on Mac home is the capsule in `home-timeline.md`.

## Not yet verified

- Recording and processing (tranche 2.8, above) are written but have never been compiled, and none of their tests (kit or UI) has run: there was no Swift compiler where they were written. To check first: the inline `Picker` inside the chips' `Menu`s (one tap chooses), `Menu` labels with `DarkPressStyle`, the template caret image inside `Text` with the blink renderer, `.containerBackground(_:for: .window)` on the recording window, the dark colour scheme reaching menus and alerts, `RecordingFlowTests`, `ProcessingFlowTests`, `FirstRunFlowTests`, `MacRecordingTests`, `MacRecordingSourceTests` and `MacLibraryTests` still passing on the old root, and `-newHome` presenting the recording screen and routing to the transcript after Stop.
- The rest is not built. It will be built and tested with fakes only (the fake engine's scripted live text and processing, the canvas seed's "Site handover with Karan" for the transcript and chat, `swift test`, the iPhone simulator), never on a real device with the real engine before the swap. The large live text has not been tried with the real engine's 2 s steps, and the dark recording screen not in bright light or with Increase Contrast.
- Open: whether the Mac's summary card should start expanded (specified: expanded when the pane is wide) or collapsed as on the iPhone and as `summaries-ui-section.md` decided on 2026-12-11 ("Collapsed by default each time a transcript opens"); until Liam decides, follow the Mac board.
