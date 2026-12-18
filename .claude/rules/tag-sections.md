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
  backfill). The CloudKit fields are in `cloudkit/schema.ckdb`; they go to Development and Production through the steps
  in `sync.md` before a V13 release.
- Never shared: the share projection has no sections or descriptions.

## Tests

- `SectionsTests` (TranscribeCoreTests), `SyncSectionsTests`, `MigrationV13Tests`, `V12FixtureWriter` (the
  `Fixtures/V12Library` fixture is written on the Mac:
  `TRANSCRIBE_WRITE_V12_FIXTURE=$PWD/Tests/TranscribeKitTests/Fixtures/V12Library swift test --filter V12FixtureWriter`),
  `SchemaTests`, the codec tests' added-field lists.

## Not yet verified

- Nothing has compiled or run as of the first commit (no Swift in the cloud container); the CloudKit fields are in no
  environment.
