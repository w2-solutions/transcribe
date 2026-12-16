---
paths:
  - "Apps/Shared/Sources/Settings/Sections/SummariesSettingsSection.swift"
  - "**/ModelListCard.swift"
  - "**/SummariesPhonePage.swift"
  - "**/WaitCard.swift"
  - "**/SummaryInstructionsEditor.swift"
  - "**/InstructionsPage.swift"
  - "**/AddServerSheet.swift"
  - "**/ModelListPresentation.swift"
  - "**/ListReorderDrag.swift"
  - "UITests/Mac/MacModelListTests.swift"
  - "UITests/iPhone/ModelListFlowTests.swift"
---

# Model providers: Settings → Summaries (the model list, the wait, the instructions)

The Settings UI of the model list (`model-providers.md` §8, moved here on 2026-12-11 when that file neared the size limit). The decisions about the list itself, the choice and the wait's meaning (D10) stay in `.claude/rules/model-providers.md`; tests, hooks and what is unverified are in `.claude/rules/model-providers-status.md`. Built on `local-models` in M5 (2026-12-11); reordering and the wait control were redone the same day after Liam's UI review ("intuitive, award-quality design, in plain words a first-time user understands"), compiled and never run.

## The views hold no list rules

- `ModelListPresentation.make` (TranscribeKit, tested) gives each row's rank (1-based), model, title ("1. qwen3:14b", what VoiceOver reads first), subtitle and status, which menu items are enabled, `canReorder` (edits allowed and two rows or more), the Open {App} items, Add Model's options, the notes, whether the visible list is Apple-only, the iPhone's first ready value and the order probe. `ListReorderDrag` (pure, tested) is the Mac's drag; `WaitChoice` and `WaitEntry` are the wait; `InstructionsDraft` gives the instructions counter, hints and `canSave`.
- `ModelRanking` mirrors `canEdit` as `editable` and sync as `listsOtherDevices`; views call `ranking.refresh()` when they appear and when sync changes (`followsModelList`). `presentation()` reads the mirrors, so a change of sync state alone redraws the card, the notes and the iPhone toolbar. An untouched instructions editor follows a newer saved text (`InstructionsDraft.following`), so Save never writes an old text back.

## Rows (both apps)

- Each row leads with its rank as a small badge (`ModelRankBadge`): the first ink-filled with `onInk` digits, the strongest; the others `neutralFill` with secondary digits; hidden from VoiceOver. Then the model ("qwen3:14b", Apple's row "Apple's model") and the subtitle "on {device} · {status}", the trailing "Open {App}" while a server on this Mac isn't running, the ⋯ menu, and on the Mac the grip.
- The row is one VoiceOver element: label "{title}, {subtitle}" ("1. qwen3:14b, on MacBook Pro · Ready"), value the status, actions Move up and Move down; on the Mac it has the static text role (`summaries-ui-tests.md` F2).
- The ⋯ menu and the context menu: Move to Top, Move Up, Move Down, Remove from List (iPhone in sentence case), and for this Mac's Ollama or LM Studio row "Open {App} When Needed". They are the keyboard and accessibility route for moving rows.
- **The list note** (one line under the card, before the removed note): "Summaries use the first model in your list that's ready, on any of your devices. Chat uses the first one that's ready on this {Mac|iPhone}. Drag to change the order; new models are added at the bottom." With fewer than two rows the drag clause is left out ("… New models are added at the bottom.").

## Reordering (Liam, 2026-12-11: direct manipulation, visible without discovering anything)

- **Mac** (`ModelListCard`, a VStack in `SettingsCard`, not a `List`): while `canReorder`, every row shows a grip (`line.3.horizontal`, secondary, trailing after ⋯, open-hand cursor) and the whole row drags (`DragGesture`, 4 pt minimum, in the rows' own coordinate space; the ⋯ menu and Open {App} still take clicks). The dragged row lifts (scale 1.015, the card fill on the ground with a soft shadow, above the others, closed-hand cursor) and follows the pointer vertically within the card; the rows it passes slide out of its way with a spring (response 0.32, damping 0.82). The rows draw their own hairlines, at the place they are drawn during the drag. Dropping commits one `ModelRanking.move(_:to:)` and the dropped row settles from where it was let go; a drop where it started, or Esc, changes nothing. Esc comes from an `NSEvent` local key monitor installed only for a drag, which swallows the key only when it cancelled one and otherwise lets it through and removes itself. A list that changes under the drag (another device's edit, the dragged row removed) or stops being editable, the scene leaving `.active`, the app resigning active and the card disappearing all end it without a move (`cancelDrag`, which also removes the monitor). A cancelled gesture's later events are told by their `startLocation` and ignored, so a gesture that never reaches `onEnded` can't block the next drag. Reduce Motion: no scale, no spring (rows jump). Row heights are measured (`onGeometryChange`); a row not yet measured counts as 44 pt.
- **`ListReorderDrag`**: from the heights, the dragged index and the travel, the travel kept within the list; the target is the place whose landing top (the rows between having made room) is nearest the dragged row's top, a tie staying nearer the start, so a tall row still reaches the end past a short last row; each row's offset (the passed rows by the dragged height, up or down), the settled offset, each row's shown place and the move.
- **iPhone** (`SummariesPhonePage`, tranche 3c, board S-iPhone-Summaries; replaced `ModelListPage`, a `List` in edit mode with the system reorder handles): the list is a card on the Summaries page's scroll view. While `canReorder`, each row ends with a handle after its ⋯ (the board's two lines, `equal`, 30 pt; VoiceOver "Drag to reorder", value the model, Move up and Move down as actions; `settings.summaries.modelGrip.<i>`). The handle is `.draggable` with the row's id; dropping it on another row (`.dropDestination`, the target drawn with the accent fill while hovered) moves the row to that row's place in one edit (`ModelListPresentation.dropTarget(dragged:onto:ids:)`, pure and tested; a drop on itself or an unknown id moves nothing), as Manage Spaces does. Remove is in the row's ⋯ menu and its long-press menu. Compiled never; not run.

## The wait (Liam, 2026-12-11: "the 'wait for a model higher up' wording is hard to follow")

- The stored setting is unchanged (`ModelRanking.waitMinutes`, 0 to 1,440, 0 = don't wait, synced, D10). Section header "When a model isn't ready"; one row "If a preferred model isn't ready" (`WaitCard`, a `Menu` with an inline `Picker` over a `ValueRow`, icon `hourglass`) with: "Use the next one" (0, the default) · "Wait up to 5 minutes" · "Wait up to 15 minutes" · "Wait up to 30 minutes" · "Wait up to 1 hour" · "Custom…". The row's value is the choice; a stored value that is not a preset shows as "Custom".
- Custom shows a second row "Wait up to [ 20 ] minutes" ("minute" for 1; VoiceOver reads the field as "Minutes to wait"): a whole number 1 to 1,440 (0 is "Use the next one"), the amber hint "Enter a whole number of minutes, 1 to 1440." otherwise, saved on Return or on leaving the field, never per keystroke. Leaving the field with the text it last showed of the stored wait saves nothing, and an untouched field that has the keyboard follows another device's change, so a focused field never writes an old number back. Choosing Custom over a preset or 0 opens an empty field (prompt "20") and gives it the keyboard; left empty it closes again and the stored choice stays. A typed preset value (15) then reads as that preset. On the iPhone the number pad has Done above it, and the page scrolls the row above the keyboard.
- The footnote follows the stored wait: 0 "Summaries are made straight away by the first model in your list that's ready."; N "If a model higher in your list isn't ready (its device may be asleep), summaries wait up to {N} for it, then use the next one that's ready.", N as "1 minute", "20 minutes", "90 minutes", "1 hour", "2 hours" (whole hours only; `SummaryCopy.waitDuration`).
- Disabled while the list can't be edited (D3a).
- On a transcript, the waiting status reads "Waiting up to {duration} for {model} on {device} before using the next model that's ready." (`DeviceCopy.summaryWait(.waitingHigher)`, same durations).

## The Mac's Summaries tab (600 pt, as before)

The switch; "Models": the rows, then "Add Model…" holding removed rows, "Found on this Mac" (mlx), installed server apps and "Add a Server Address…", or one disabled "Models on your devices are added by themselves."; an empty list reads "No models yet. Models on this Mac are added by themselves when found." Notes, top to bottom: "Loading your list from iCloud…" while it can't be edited, the amber "Your model list is full. Remove a model first." after a refused edit, the list note, the removed note ("Removed models aren't added again by themselves. Use Add Model to bring one back."), the sync-off note, the server note. "When a model isn't ready" (above). "Summary instructions": "What to put in a summary" (Default or Custom) with Edit…, a sheet with a `TextEditor`, the counter "{n} of 1,000" (amber over), "Use at most 20 lines.", the footnote, Reset to Default (disabled while the text is the default), Cancel and Save (disabled when empty, over a limit, unchanged or the list can't be edited; a refused save keeps the sheet with the reason). The whole list is disabled while it loads from iCloud.

## iPhone

Settings → Summaries (`SummariesPhonePage`, tranche 3c, board S-iPhone-Summaries; the Settings root's Summaries row names the first ready row anywhere, `ModelListPresentation.firstReady`): "Summarise recordings automatically" (`SettingsListToggle` in a `ListCard`); the heading "Models" with "All your devices" at its right ("This iPhone" with sync off; `SettingsPagesModel.modelsScope`); one card with the rows (the shared `ModelListRow` plus the handle above) and "+ Add Model" last in accent (its menu holds removed rows; disabled while the list loads), or "No models yet. Models on your Mac are listed here when Sync with iCloud is on." first when empty; the notes as `ListFootnote`s (loading, the amber list-full note, the list note, removed, sync off; no server note); one card with "If a preferred model isn’t ready" / the choice under it (up-and-down chevrons) and "Summary instructions" / Default or Custom with a chevron, which pushes the Instructions page (`WaitCard(instructions:)`, the wait's list look); the wait footnote shows under that card only while summaries wait (with 0 the list note already says the first ready model is used), then the section footnote cut after its first sentence with More (`SettingsPagesModel.summariesFootnote`). The ids: the page `settings.screen`, its content `settings.summaries.section`, the card `settings.summaries.models`. The old Models row (`settings.summaries.model`) and page (`settings.summaries.modelsPage`) are gone; `settings:models` opens the Summaries page. The Instructions page (`.summaryInstructions`) saves from the toolbar and goes back. Launch routes `settings:models`, `settings:summaryInstructions` (on the Mac both open the Summaries pane).

## Row statuses

"Ready"; another device "Ready · seen {relative}"; "Server not running", "Model not downloaded", "Not loaded in LM Studio", "Getting ready", "Apple Intelligence is off"; `u` "Not available on {device}", refined on this Mac to "Cloud model: not on this Mac" or "Not an address on this Mac". Precedence: an unknown key "Needs a newer version of Transcribe" first; then another device not seen for 30 days "Not seen since {date}"; for a ready row on another device, auto off "Summaries are off there", away or stale "Not open now · seen {relative}"; an unknown code "Needs a newer version of Transcribe"; listed but unreported "Not reported".

## Footnote and elsewhere

- The section footnote: today's Apple-only wording while the visible list holds only Apple rows (an empty list only on a device that can't run Apple's model); otherwise "Summaries and titles are made on your own devices by the models in this list. A model server on your Mac gets the transcript text there. With Sync with iCloud on, summaries sync to your other devices. Turning this off keeps the summaries you have; a recording can still be summarised from its transcript."
- The provenance line "{model} · {place}" with every ready summary, collapsed too ("Apple's model · this iPhone"), which is also the "Summarise again with" menu of this device's ready models (`summaries-ui-section.md`); VoiceOver reads "Made by {model} on {place}."; declined "The model wouldn't summarise this conversation."; while this device's top row is a server that is not running or lacks its model, the status says so before the Apple Intelligence reasons.
- Ids and probes: the `AX.Summaries` list and the Mac's order probe are in `model-providers-status.md` "Test hooks". The provider picker ids, `-showModelProviders`, `showsChoice`, the iPhone's Edit button (`editList`) and swipe Remove (`removeSwipe`) are gone.

## Open decisions (taken without asking Liam, 2026-12-11)

- The rank badge's look (the first ink-filled, the rest quiet grey) and the title's spoken form "1. qwen3:14b".
- On the Mac the whole row drags, not only the grip, and the grip sits trailing (after ⋯), as the iPhone's handle does.
- The list note's wording, and leaving out its drag clause with fewer than two rows (it stays while the list loads).
- The custom field takes 1 to 1,440 (0 only through "Use the next one"); Custom over a preset opens an empty field; a typed preset value then shows as that preset.
- The transcript's waiting line: "… before using the next model that's ready.", with minutes and whole hours spelled out.
- The iPhone moves a row by dropping its handle on another row (as Manage Spaces), not with the system's `List` reorder (tranche 3c: the board draws the list as a card on a scrolling page). The wait's footnote is hidden on the iPhone while summaries don't wait (the board shows none).
