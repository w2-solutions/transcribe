---
paths:
  - "TranscribeKit/Sources/TranscribeCore/Domain/Sections.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Sections.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/Schema.swift"
  - "TranscribeKit/Sources/TranscribeKit/Tags/**"
  - "Apps/Shared/Sources/Tags/**"
  - "Apps/Shared/Sources/Transcript/**"
  - "TranscribeKit/Tests/TranscribeKitTests/*Section*"
  - "TranscribeKit/Tests/TranscribeKitTests/MigrationV13Tests.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/V12FixtureWriter.swift"
---

# Recording sections and tag descriptions (schema V13)

Asked by Liam 2026-12-18: split a recording into sections, by hand or by AI, each with its own tags; tags with
descriptions the AI keeps up to date so it classifies better. Plan doc: https://claude.ai/artifact/6cUDGmji51qqoSe5iDTC3D.
Branch `claude/project-thread-espcwl`, built on PR #99 (V12, contacts), not released. The Manage Tags screen of the same
request is in `manage-tags.md`.

## Liam's answers (2026-12-18)

- A section's tag never shares the recording: share rules by tag look at the recording's own tags only.
- AI sections only with a model whose context fits the whole transcript (any provider).
- Filtering by a section's tag finds the recording and opens it at that section.

## Schema V13

- `Recording.sectionsData: Data?` (`RecordingSections` JSON) and `Folder.descriptionData: Data?` (`TagDescription`
  JSON). A lightweight V12 → V13 stage; `TranscribeSchemaV12` is frozen. Builds from before V13 (0.13.0 and earlier)
  cannot open a V13 store; launch a V13 Debug Mac build only with `-useFakeEngine` until a V13 release is out. Backup
  `Library.pre-v13-backup.store`, marker `Library.schema-v13`.
- Read and write only through `Recording.sections` and `Folder.storedDescription` / `tagDescription`
  (`SchemaV11Fields.swift`): once written they are never nil again (no sections is an encoded empty list; a cleared
  description is an empty text written by hand), because sync never sends a nil added field.
- A section: id, `start` (seconds, the start of its first turn: times survive separating the voices again), title (one
  line, at most 60 characters), up to 2 ordinary tags, `byHand`. `RecordingSections` also keeps `foundBy` (the model's
  name) and `aiDone` (the AI looked, or the user removed everything: it never looks again by itself).
- A description: text (at most 300 characters), `byHand`, `updatedAt` (whole milliseconds), `basedOn` (recordings the
  AI read). The AI never writes over one typed by hand unless the user asks it to rewrite.
- Tag merge (`retag`) swaps the loser for the survivor in every section and the survivor keeps its description, else
  takes the loser's; deleting a tag takes it off every section (`swapSectionTag`).

## Sync

- `Recording` field `sections` (encrypted bytes, group `sections`), `Folder` field `description` (encrypted bytes,
  group `description`); both in `SyncSchema.addedFields` and `RemoteApplier.keptWhenServerLacks`, so records from older
  builds hash as before and a record without the field never clears it. Default merge per group.
- Catch-up `"tags.v13"` refetches every `Folder` (descriptions). Recordings are not refetched: sections that reached a
  device while it ran a build before V13 come back when the recording next changes (a known gap, like V6's before its
  backfill). The CloudKit fields are in `cloudkit/schema.ckdb`; added to Development and deployed to
  Production on 2026-12-18 (Liam said yes; the console's diff: 1 field each on `Folder` and `Recording`, both
  encryptedBytesType, 0 indexes, 0 security roles; "Changes Deployed"); `diff-production` after it: no differences.
- Never shared: the share projection has no sections or descriptions.

## AI tag descriptions

- `TagDescriber` (TranscribeCore): one call with the model for tags and spaces (`smallJobsGenerator`), from the title
  and up to 10 newest ready summaries of recordings carrying the tag (a space: recordings in it), each cut to 700
  characters; answer cleaned to one line, at most 300 characters.
- `TagDescriptionPolicy`: by itself only when "Write tag descriptions with AI" is on (`AppSettings.describeTags`, per
  device, on by default): first after 3 summarised recordings, again after 5 more and at least a day; never over a
  description typed (or cleared) by hand. Runs after a recording's first summary on this device, after tags and space
  (`SummaryJobs.describeTags`), at most 3 tags per summary, through the job's gate.
- Manage Tags' detail (`TagDescriptionEditor`): the text, editable (saved on Return or leaving the field; empty clears
  it by hand), "Written by you" / "Written by AI · 18 Dec", and Write with AI / Rewrite with AI
  (`SummaryJobs.describeTagNow`, replaces one typed by hand because the user asked; model: Claude as for tags while a
  key works, else the first ready model here).
- Descriptions are read by tag and space suggestions and the section finder: an indented `About:` line under each name
  (`TagSuggester.list`).

## Sections

- By hand: a turn's menu has Start Section Here (both apps; never on a shared transcript); it opens the rename alert.
  A divider sits above the section's first turn (`TranscriptSections.starts`): title or "Section at 12:30", time,
  a sparkle when the AI found it, its tag chips, and a menu (Rename…, Tags with at most 2, Remove Section). Changing an
  AI section makes it a hand section. A Sections menu above the turns jumps to each. The menu and Find Sections sit with the tags in the transcript's heading (2026-12-18).
- By AI (`SectionFinder`, `SummaryJobs.findSections` / `findSectionsNow`): recordings of 10 minutes or more; after the
  first summary on this device when "Find sections automatically" is on (`AppSettings.findSections`) and the AI never
  looked; or Find Sections on the transcript. The model is the first ready row of this device, in list order, whose
  context holds the whole request, counted by its own generator (Liam: any provider, only if it fits). The model reads
  numbered turns with times and speakers and the tags with descriptions; answer lines "N | title | tags". Kept: turns
  increasing, sections at least 2 minutes apart, at most 12, titles at most 6 words, at most 2 existing tags; fewer
  than 2 sections reads as none. Hand sections are kept; AI sections within 2 minutes of one are dropped.
- Filtering by a tag (Search's tag filter, the Mac's timeline) matches a section's tags too
  (`Recording.tagIDSetWithSections`); a recording found only by a section's tag opens at that section
  (`TranscriptCommands.openAtSection`).

## Tests

- `SectionsTests`, `TagDescriberTests`, `SectionFinderTests` (TranscribeCoreTests), `TranscriptSectionsTests`,
  `SyncSectionsTests`, `MigrationV13Tests`, `V12FixtureWriter` (the
  `Fixtures/V12Library` fixture is written on the Mac:
  `TRANSCRIBE_WRITE_V12_FIXTURE=$PWD/Tests/TranscribeKitTests/Fixtures/V12Library swift test --filter V12FixtureWriter`),
  `SchemaTests`, the codec tests' added-field lists.

## Ran (2026-12-18, on the Mac)

- The affected package tests, the Mac and iPhone Debug builds, the V12 fixture, and on the iPhone simulator with the fake
  engine `TagsFlowTests.testATypedDescriptionIsKept` and, by hand, Start Section Here, naming the section and tagging it
  (shots in `design/redesign-shots/tags-v13/`).
- Found there: a description typed on the iPhone was lost by Back and Return only typed a new line. It now saves on
  Return, on leaving the field and when the field goes away (`TagDescriptionEditor`).

## Not yet verified

- The Mac UI tests are compiled only. No UI test for sections yet.  Never run
  with a real model: the section answer format and the description prompt are untested against Claude, Apple's model or a
  local server.
