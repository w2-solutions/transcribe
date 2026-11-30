---
paths:
  - "**/*Schema*"
  - "**/*Migration*"
  - "**/V5FixtureWriter*"
  - "**/*Tag*"
  - "**/LibraryQuery*"
  - "**/Seeds.swift"
---

# Schema V6: folders become tags

Store schema V6 (`Recording.tagIDs`) and the tag store API. Written 2026-11-30 on branch `ui-redesign` (part 1 of 3: schema, migration, store API, queries, seeds). Sync of the new field (part 2) and the UI and Claude access (part 3) are not built yet. The design is "option B" of the redesign's data survey: the synced `Folder` record is the tag.

## Decisions

- **Schema V6** (2026-11-30) adds `Recording.tagIDs: [UUID]?` (a lightweight V5 → V6 stage). `TranscribeSchemaV5` is frozen too. Builds from before V6 (0.3.8 and earlier) cannot open a V6 store: a plain launch of a V6 Debug Mac build upgrades the real Mac library, so launch it only with `-useFakeEngine` until a V6 release is out. Backup `Library.pre-v6-backup.store`, marker `Library.schema-v6`.
  - A tag is the `Folder` entity, unchanged (`public typealias Tag = Folder`; the class keeps its name, since renaming an entity is not lightweight and `"Folder"` is the CloudKit record type). Tags have a name only: no colour field.
  - A recording's tags are `tagIDs` when written on this device, else its legacy `folder` (`Recording.effectiveTagIDs`, `tagIDSet`, `tags`, `tags(resolvingIn:)`). Every V5 recording has `tagIDs == nil`, so folder F reads as tag F and the upgrade writes and queues nothing (`MigrationV6Tests.upgradeQueuesNothingToSync` on the committed `Fixtures/V5Library`, written by `V5FixtureWriter`: three folders, one empty, an unresolved folder link and a Mac-audio speaker). nil means unknown and must never be sent; `[]` is a real "no tags".
  - `Recording.folder` stays as the primary tag, the one folder 0.3.8 shows: every tag write keeps it inside the set (the tag the caller prefers, else the current primary, else the oldest tag at millisecond precision then smallest `uuidString`; `LibraryStore.writeTags`, `primaryTagID`). `tagIDs` is stored sorted by `uuidString`.
  - A recording whose tags were never written keeps `tagIDs == nil` when only its folder changes (a tag merge, a tag delete, the legacy "Move to folder"); any other tag edit writes the full set.
  - Ids of tags that have not arrived are kept in a recording's list and skipped when shown; `setTags` keeps them, since no screen can show them to remove.
  - Tag names are matched by `Folder.nameKey` (trimmed, lower-cased; the same key as `InvariantRepair.folderKey`). `createTag` returns the existing tag for a taken name; `renameTag` onto a taken name merges into the tag that has it (it keeps its own name). Deleting a tag never deletes a recording.
  - The app's folder entry points (`createFolder`, `renameFolder`, `deleteFolder`, `move(recordingID:toFolder:)`, `LibraryFilter.folder`, `LibraryQuery.folderChipTitle`) are thin wrappers over tags until the UI moves to tags.
  - Search matches tag names at query time (`LibraryQuery.apply(to:tags:)`), never through the stored `searchText`, so renaming a tag rewrites no recording.
  - `Testing.Tag` (Swift Testing) shadows `Tag` in test files: write `Folder` or `TranscribeKit.Tag` there.
- The `library` seed (and every seed built on it) has Work, Personal and Ideas (`Seeds.ID.tagWork`, `tagPersonal`, `tagIdeas`); A is tagged Work, B Work and Ideas (Work primary), C untagged; Personal is on no recording.

## Not yet done (as of 2026-11-30)

- Sync of `tagIDs` (part 2): a `tags` group on the recording listed in `SyncSchema.addedFields`, omitted from the hashes while nil or empty, a union merge, apply, the old-build folder-move translation, `remoteDelete(.folder)` and the same-name repair rewriting tag lists, and `CKRecordCodec.kinds`. Until then a tag edit syncs only through the primary tag (`folderID`). The CloudKit field `tagIDs` (an encrypted string list on `Recording`) needs the Development seed and a Production deploy before a V6 release; no agent does either.
- `MacLibraryTests.testNewFolderAndFolderFilter` assumes the `library` seed has no folders; it fails against the tagged seed until the UI tests move to tags.
