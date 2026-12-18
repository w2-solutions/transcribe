---
paths:
  - "**/AIPass*"
  - "**/*Redo*"
  - "TranscribeKit/Sources/TranscribeKit/Summaries/AutoTags.swift"
  - "TranscribeKit/Sources/TranscribeKit/Summaries/TagDescriptions.swift"
  - "TranscribeKit/Sources/TranscribeKit/Summaries/SectionJobs.swift"
  - "Apps/Shared/Sources/Transcript/TranscriptMenu.swift"
  - "Apps/Shared/Sources/Transcript/SummarySection.swift"
  - "Apps/Shared/Sources/Home/TimelineRowView.swift"
  - "Apps/Mac/Sources/Home/MacTimelineRow.swift"
---

# Redo Summary, Tags and Space, and the AI pass

Asked by Liam 2026-12-18: "allow the ability to re-run the full summary and auto classify tags and spaces. and be easy to see that it is processing to the user." Plan doc: https://claude.ai/artifact/XDgdpC6XzFjjJ2BH4yaQoq. Built 2026-12-18 on the branch `claude/project-thread-cynrou`, not released. No schema or CloudKit change.

## Decisions

- Liam chose "Replace, with Undo" (2026-12-18): a Redo's picks replace the recording's tags and its space, even a space set by hand. Undo puts back the tags and the space (with its by-hand mark) as they were.
- Defaults stated in the plan and not objected to: one recording at a time (no bulk redo); AI sections are redone too (sections made by hand are kept, as `tag-sections.md` says).

## What it does

- Transcript ⋯ → "Redo Summary, Tags and Space" (iPhone "Redo summary, tags and space"), offered where Summarise Again is (`SummaryJobs.offersRedo`) and not while a pass runs on the recording. With two or more ready models it is a "Redo With" submenu, like Summarise Again With.
- `SummaryJobs.redoAll(id, with:)` asks for the summary by hand (`summariseNow`) and records the request's stamp in `redoAsked`; the pass shows "Waiting to redo the summary…" until `execute` starts the job, knows it as the Redo's (`isRedo`) and marks the summary step running. `afterFirstSummary(..., redo: true)` then runs the steps whatever Suggest tags, Suggest a space and Find sections automatically say. "Write tag descriptions with AI" stays in charge (the plan listed only those three switches; checked 2026-12-18): with it off the descriptions step is skipped.
  1. Summary and automatic title (the job itself).
  2. Tags: every tag that is not a space is offered; the picks replace the recording's tags (`LibraryStore.replaceTagsByRedo`, spaces in the old tag list kept). An answer naming no listed tag leaves the tags as they are.
  3. Space: the person rule first (`SpaceSort.byPeople`, as Sort Into Spaces), else the model for tags and spaces; the pick moves the recording as filing does (not by hand; `moveByRedo`). No pick: it stays where it is.
  4. Tag descriptions (`describeTags`), then sections (`findSections`, still only for recordings long enough).
- Never a new tag or space; never a shared copy.
- A Redo whose summary is not made (fails, declined, model not ready) ends with "Couldn't make the summary again" and changes nothing (`redoRequestEnded`).
- The result (`redoResults`, `AIPassCopy.result`): "Tagged Work, Ideas · Moved to Clients", with Undo while tags or a space changed, and Done. Undo (`LibraryStore.undoRedo`) restores only what is still as the Redo left it: tags the user changed since, or a space they moved it to since, stay.

## Seeing it work

- `AIPass` (pure): the steps Summary, Tags, Space, Tag descriptions, Sections, each waiting, running, done (changed or not), skipped or failed. `SummaryJobs.passes[id]` holds it while it runs.
- The automatic pass after a recording's first ready summary uses the same pass (summary already done), showing only steps not skipped; it leaves no result line.
- The Summary card shows the steps (`AIPassView`, id `transcript.pass`) with the running step named ("Picking tags…"), then the result line (`transcript.pass.result`, Undo, Done).
- Home rows (iPhone `TimelineRowView`, Mac `MacTimelineRow`) of a recording show "Picking tags…" with a small spinner in the people line's place (`home.row.<i>.pass`).

## Tests

- `RedoPassTests` (logic): the pure pass and the result words; Redo replaces tags and a by-hand space and Undo restores them; Undo leaves what the user changed since; Redo ignores the switches; an answer naming no tag; a failed summary; the automatic pass ends with no result line.
- No UI tests yet (Liam's rule: only when asked).

## Not yet verified

- 644daf3 compiled on Liam's Mac 2026-12-18 (package, Mac Debug app, iPhone simulator app) and 202 affected logic tests passed (RedoPassTests 10). The follow-up 7412ee3 (queued wording, descriptions note) compiled there too (both apps), with RedoPassTests, AutoTagsTests and SummaryJobsTests green (96 tests).
- Never run with a real model, on a real device, or in the Mac or iPhone UI.
- Known edge: a plain Summarise Again or an automatic remake while a Redo waits in line ends the Redo's pass early.
