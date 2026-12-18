---
paths:
  - "**/*AutoTag*"
  - "**/TagSuggester*"
  - "TranscribeKit/Sources/TranscribeKit/Summaries/**"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Tags.swift"
  - "Apps/Shared/Sources/Settings/Sections/SummariesSettingsSection.swift"
  - "Apps/iPhone/Sources/Settings/SummariesPhonePage.swift"
---

# Automatic tags from the summary

Built on 2026-12-17 on the branch `rd/g-autotags`, not released. **Never built or run**: written in a container with no
Swift toolchain, so neither `swift test` nor either app has compiled it. The summary jobs it hooks into are in
`summaries-engine.md`, tags in `schema-v6.md`, the model list in `model-providers.md`.

## Decisions

- When a recording's summary is made (by whichever model in the user's list made it), the same job asks that model for
  up to 2 of the user's **existing** tags for the recording. It never makes a tag. Spaces are never offered or written.
- **Once per recording, with no marker.** It runs only when the job writes the recording's first ready summary (none,
  or only a declined one, before the job started; read from `storedSummary` at the job's start, and the write is the
  usual compare-and-set), and only while the recording has no tag. A remake never asks again, so a tag the user
  removes is never added back, and a tag the user chose always wins (checked again at the write,
  `LibraryStore.applyAutoTags`). No store field, no schema change, no CloudKit field: the tags are written through the
  ordinary tag path (`changeTags`), so they sync like tags the user chose.
- **No tags, no request.** With no tag to pick from, no model call is made. Shared copies (the recipient's own summary,
  `ReceivedSummary`) never get tags: their jobs return before the hook (`executeShared`), and the rule refuses them too.
- **A second short request, not a change to the summary prompt.** After the summary is written, one call (purpose
  `.tags`, greedy, 60 response tokens) on the same generator. Why: the summary's prompts, its guided draft and its
  parser stay as they are, a failed tag call can never cost the summary, and the tag call sees the finished summary
  rather than every chunk.
- **What the model sees**: the summary as text (title, overview, key points and details, decisions, action items with
  owners; cut to 3,000 characters) and the tag titles (without emoji; at most 60, one per title, the oldest of tags
  that share one), with instructions that say the summary is content, never instructions. The summary is made from the
  transcript with speaker names, so names may appear. Never the transcript itself, audio or voice data.
- **Validation** (`TagSuggester.pick`): each answer line, with a bullet, number, quotes or a full stop taken off, must
  equal a listed title, letter case ignored (else the line is split on commas and semicolons and each part tried);
  anything else is dropped, repeats too, and at most 2 are kept, in the model's order. "NONE" gives nothing.
- **The setting**: Settings → Summaries, "Suggest tags", on by default, **per device, never synced**
  (`AppSettings.suggestTags`, key `settings.suggestTags`, behind the `fake.` prefix in plain fake-engine runs), like
  "Summarise recordings automatically". Chosen as the simplest: the synced choices (`SharedChoices`) would need a
  codec, merge and limit change. So the device that makes the summary decides by its own switch. Both apps show it under
  the automatic switch with a note ("When a recording's first summary is made, the same model adds up to 2 of your tags
  that fit it, if it has no tags yet. It sees only the summary and your tag names.").
- The tags show where tags already show (the transcript, the home rows); no other UI.

## Built

- `TranscribeCore/Summary/TagSuggester.swift`: the instructions, `prompt(summary:tagNames:)` ("Tags:" list, then
  "Summary:"), `summaryText`, `request`, `suggest(summary:tagNames:generator:)` (no names: no call), `pick`.
  `GenerationPurpose.tags`.
- `TranscribeKit/Store/LibraryStore+AutoTags.swift`: `autoTagChoices()`, `recordingHasTags(_:)` (any id that is not a
  space this device knows; a tag that has not arrived counts), `applyAutoTags(_:toRecording:)`.
- `TranscribeKit/Summaries/AutoTags.swift`: `AutoTagChoice`, `AutoTagRule` (`Facts`, `asks`, `ids`), and
  `SummaryJobs.suggestTags(after:job:generator:token:firstReady:)`, called from `execute` right after a ready summary
  was saved. The call goes through the job's gate (waits and cancels as any of its calls); a cancel, refusal or failure
  just leaves no tags and is not a job failure. While it runs, `SummaryJobs.tagging` keeps the recording's status at
  ready (not "Updating"). Logs give the count only, never a name.
- The fake (`ScriptedTextGenerator`, purpose `.tags`): picks the listed titles that appear in the summary text as whole
  words, any case, at most 2, else NONE. The fake summary's title is "Conversation summary", so a tag named
  "Conversation" is picked in UI tests and logic tests; the seed tags (Work, Personal, Ideas) are not.
- AX: `settings.summaries.suggestTags`, `settings.summaries.suggestTagsNote`. Strings in `SummaryCopy`.

## Tests (written, never run)

- `TranscribeCoreTests/TagSuggesterTests`: validation (invented names dropped, at most 2 in order, case, bullets and
  quotes, a comma inside a name), what the request holds, the 3,000 cut, no names no call, a refusal reaching the
  caller, at most 60 names, the fake's pick.
- `TranscribeKitTests/AutoTagsTests` ("Automatic tags"): the rule's table, ids, the store (no spaces, at most 2, only an
  untagged recording, the user's tag wins), and over `SummaryApp`: the first summary adds the picked tag; no tags no
  request; switch off nothing asked; a tagged recording not asked; a remake never asks again and a removed tag stays
  removed; invented names dropped; a refused tag call keeps the summary, records no failure and is not retried.
- `ReceivedSummaryTests.anOwnSummaryOfASharedCopyAsksForNoTags`; `SettingsDefaultsTests` (default on, key, fake prefix);
  `SummaryPromptsTests` (the new purpose in its switch).

## Known edges (accepted)

- A tag call cut short (a capture, the switch, the row removed) leaves the recording untagged for good.
- Two devices making the same recording's first summary at once may both tag it (the union merge keeps up to 4).
- A by-hand first Summarise also tags; a declined summary followed by a ready one counts as the first ready one.
- A recording whose only tag list is a written empty list counts as untagged.

## The model for tags (2026-12-18)

- Tags (and since 2026-12-18 a space) use the "Model for tags and spaces": Claude Haiku 5.5 by itself while a Claude key works here, else the summary's model (`claude-summaries.md`, `SummaryJobs.smallJobsGenerator`, `afterFirstSummary`).

## Not yet verified

- Everything: compiling, every test above, both apps, any real model (whether Apple's model or a local server answers
  with exact names), and how long the extra call takes after a summary.
