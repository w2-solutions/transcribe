---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Features/SpaceSort*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SpaceSelection.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+SpaceSort.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/SpaceSortTests.swift"
  - "Apps/Shared/Sources/Spaces/SortIntoSpacesView.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Spaces3.swift"
---

# Sort Into Spaces

Liam, 2026-12-18: "have an option to auto assign voice profiles and transcripts to a space retroactively. make sure the user has made the spaces options they want first. use the model selected for summaries in the same priority order." He chose the plan in https://claude.ai/artifact/2qg5b3unaSwXQf9zEDDLyi ("Build the full plan"), with its defaults. Built 2026-12-18 on the branch `claude/project-thread-5h1mae`, in the cloud with no Swift; first compiled and tested the same day (below). The space switcher's options built with it are in `spaces.md` "Space options".

Like a mail room: label the pigeonholes first, then sort the pile, and check it before it goes out.

## Rules

- **Where:** Manage Spaces → "Sort Into Spaces…" (id `spaces.manage.sort`), under the No space row, while a space exists and a recording or a saved person is in no space. A sheet (`SortIntoSpacesView`), both apps.
- **Spaces first:** the first step says how much is in no space ("12 recordings and 3 people aren't in a space yet."), lists the spaces with their people, and has Edit Spaces… (closes the sheet, back on Manage Spaces), Cancel and Sort. Nothing runs until Sort.
- **People** (`SpaceSort.suggestPeople`): each saved person (not "You") in no space gets every space holding at least a third of their talking time in recordings already in a space, with at least 30 s of such time in all. Only recognised speakers count (named or auto-labelled, not discarded), as filing reads them. No model.
- **Recordings** (`SpaceSort.planByPeople`): every finished library recording in no space (a space not here counts as none) that was not placed by hand, whichever device made it (the user starts the sort; new recordings still file only on their own device). Shared copies are never read. First the person rule (`SpaceFiling.decide` with the suggested people counted as in their spaces; never the device rule, which is about new recordings). Then the model.
- **The model** (`SpaceSortJob`): this device's ready rows of the summary model list, in list order (`ModelRanking.readyOwnInOrder`). It reads the summary's text, else the start of the transcript with speaker names (up to 4,000 characters, cut at a line end; `SpaceSort.modelText`), and the space names, and answers one name or none (`SpaceSuggester.suggest(text:spaceNames:generator:)`, `sortInstructions`). A model that can't run (unavailable, rate limited, timed out, any error not about the text) passes to the next row, which asks again; an error about the text (refused, guardrail, too long, language, repetition, decoding) leaves that recording in no space. With no model, only the people rule runs and the review says so. Stop ends the model step and reviews what was read. A Claude row in the list sends transcript text to Anthropic, as summaries do. (The separate "Model for tags and spaces" is not used here; the model-settings thread may merge them.)
- **Review:** grouped by space in space order, each person and recording a tick (on by default) with why ("Karan spoke most", "From what was said"); "Stays in No space: N"; which models read. Unticking a person unticks the recordings filed only because of them. Apply is off with nothing ticked.
- **Apply** (`LibraryStore.applySpaceSort`): one save. People gain the picked spaces (other tags kept, `changeVoiceTags`); each recording still in no space and not placed by hand gets its space with `spaceSetByHand = false` (as filing writes it, so a later naming may move it). Returns `SpaceSortUndo`.
- **Undo** (in the sheet after Apply; `undoSpaceSort`): recordings still in the space the sort gave and not placed by hand since go back to no space (`spaceSetByHand` stays false: a cleared field never syncs); people lose the spaces the sort added. One save.
- No schema or CloudKit change: only fields that already sync are written.

## Tests (`SpaceSortTests`, passed 2026-12-18)

The selection and its setting, the Mac no-space scope; people by share, minimum and exclusions; recordings by the person rule incl. suggested people, by-hand and filed ones skipped; the model text cut; the review groups and wording; Apply and Undo in the store; the model fallback down the list; no model; a refused text stays and the model goes on.

## Not yet verified

Both apps build and `SpaceOptionsTests` passed on the iPhone simulator (2026-12-18): No space at home, and the sheet from its spaces step to the review (over a space named Office: the seed has a tag Work). Not yet: Apply and Undo in the sheet, the sheet on the Mac (no Mac UI test was run), a real model (Apple's, a server, Claude), a large library (the job reads one recording at a time on the main actor between awaits), and how the review reads with hundreds of recordings.
