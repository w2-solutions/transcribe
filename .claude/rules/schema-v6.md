---
paths:
  - "**/*Schema*"
  - "**/*Migration*"
  - "**/V5FixtureWriter*"
  - "**/*Tag*"
  - "**/LibraryQuery*"
  - "**/Seeds.swift"
  - "**/RecordProjector*"
  - "**/MergePolicy*"
  - "**/RemoteApplier*"
  - "**/InvariantRepair*"
  - "**/CKRecordCodec*"
  - "**/LibraryStore+Remote*"
  - "**/FakeCloud*"
---

# Schema V6: folders become tags

Store schema V6 (`Recording.tagIDs`), the tag store API, and how tags sync. Written 2026-11-30 on branch `ui-redesign`: part 1 (schema, migration, store API, queries, seeds), part 2 (sync) and part 3 (Claude access, and the kit's sync, privacy and empty-tag wording) are built; the app UI is not. The design is "option B" of the redesign's data survey: the synced `Folder` record is the tag. Sync in general is in `.claude/rules/sync.md`, the V5 field this follows in `.claude/rules/schema-v5.md`.

## Decisions

- **Schema V6** (2026-11-30) adds `Recording.tagIDs: [UUID]?` (a lightweight V5 → V6 stage). `TranscribeSchemaV5` is frozen too. Builds from before V6 (0.3.8 and earlier) cannot open a V6 store: a plain launch of a V6 Debug Mac build upgrades the real Mac library (a Debug build shares `/Applications/Transcribe.app`'s container), so **launch a V6 Debug Mac build only with `-useFakeEngine`** (`-seedCloudSchema` runs too) until a V6 release is out. Backup `Library.pre-v6-backup.store`, marker `Library.schema-v6`. Ship the iPhone's V6 build with or before the Mac's (both versions equal).
  - A tag is the `Folder` entity, unchanged (`public typealias Tag = Folder`; the class keeps its name, since renaming an entity is not lightweight and `"Folder"` is the CloudKit record type). Tags have a name only: no colour field.
  - A recording's tags are `tagIDs` when written on this device, else its legacy `folder` (`Recording.effectiveTagIDs`, `tagIDSet`, `tags`, `tags(resolvingIn:)`). Every V5 recording has `tagIDs == nil`, so folder F reads as tag F and the upgrade writes and queues nothing (`MigrationV6Tests.upgradeQueuesNothingToSync` on the committed `Fixtures/V5Library`, written by `V5FixtureWriter`: three folders, one empty, an unresolved folder link and a Mac-audio speaker). nil means unknown and is never sent; `[]` is a real "no tags".
  - `Recording.folder` stays as the primary tag, the one folder 0.3.8 shows: every tag write keeps it inside the set (the tag the caller prefers, else the current primary, else the oldest tag at millisecond precision then smallest `uuidString`; `LibraryStore.writeTags`, `primaryTagID`). `tagIDs` is stored sorted by `uuidString`.
  - A recording whose tags were never written keeps `tagIDs == nil` when only its folder changes (a tag merge, a tag delete, the legacy "Move to folder"); any other tag edit writes the full set.
  - Ids of tags that have not arrived are kept in a recording's list and skipped when shown; `setTags` keeps them, since no screen can show them to remove.
  - Tag names are matched by `Folder.nameKey` (trimmed, lower-cased; the same key as `InvariantRepair.folderKey`). `createTag` returns the existing tag for a taken name; `renameTag` onto a taken name merges into the tag that has it (it keeps its own name). Deleting a tag never deletes a recording.
  - The app's folder entry points (`createFolder`, `renameFolder`, `deleteFolder`, `move(recordingID:toFolder:)`, `LibraryFilter.folder`, `LibraryQuery.folderChipTitle`) are thin wrappers over tags until the UI moves to tags.
  - Search matches tag names at query time (`LibraryQuery.apply(to:tags:)`), never through the stored `searchText`, so renaming a tag rewrites no recording.
  - `Testing.Tag` (Swift Testing) shadows `Tag` in test files: write `Folder` or `TranscribeKit.Tag` there.
- The `library` seed (and every seed built on it) has Work, Personal and Ideas (`Seeds.ID.tagWork`, `tagPersonal`, `tagIdeas`); A is tagged Work, B Work and Ideas (Work primary), C untagged; Personal is on no recording.

## How tags sync (part 2, 2026-11-30)

- **Records.** No new record type: a tag is the `Folder` record (`fd.`; name, created date), so creating, renaming and deleting a tag sync exactly as folders did, in both directions with 0.3.8. The recording gains one field, `tagIDs` (an encrypted string list of tag ids), alone in a new group `tags`, beside the legacy `folderID` (group `folder`), which V6 keeps writing as the primary tag. `sv` stays 1, so 0.3.8 is never paused.
- **Hashes stay put.** `tagIDs` is in `SyncSchema.addedFields(.recording)`. Two generic rules in `SyncSchema` keep every untouched record's hashes exactly as before: an added field that is null or an empty list is left out of its group's values, and a group made only of added fields, all left out, is left out of the hash map. So a recording with `tagIDs == nil` has exactly the V5 hash map (no `tags` key), and the V4 and V5 fixtures' agreed bases still match after the upgrade (`MigrationV6Tests`, `MigrationV5Tests`, `MigrationV4Tests`, `SyncTagTests.aRecordingWithoutWrittenTagsHashesAsBeforeTheField`).
- **nil, a list, and "no tags" on the wire.** The projector writes nil as `.null`, which the codec never sends (`CKRecordCodec.encode` skips null `addedFields`), so a device that never wrote a recording's tags can never wipe the list another device set. A written list is sent sorted. A recording whose last tag was removed sends the one-element list `SyncSchema.noTagsMarker` (`"none"`, `SyncValue.tagList`), not an empty list. This deviates from the survey, which sent the clear as an absent field: on the wire an absent field cannot tell a clear from a record an older build wrote, and what CloudKit does with an empty list is not checked. With the marker, a missing field always means unknown and never clears tags a device holds (as with V5 `captureSource`), and removing the last tag is a value that reaches every device. Readers drop the marker with any other string that is not a UUID.
- **Merge.** One side changed the `tags` group: it wins as usual (the device saving now keeps its change and sends it; an unchanged side takes the server's). Both sides changed it: the union of both sets (`MergePolicy` `.union`, as a speaker's rejected names), so two devices tagging one recording never lose a tag; a device that never wrote the list unites with its derived set (its folder). Delete still wins. Known limit (only base hashes are kept, not base sets): a tag removed on one device while another changes the same recording's tags in the same sync window comes back (a resurrection, never a loss). A removal with no concurrent tag change reaches every device. A three-way set merge (keeping the agreed set beside the hashes) would fix this; not built.
- **Apply** (`LibraryStore.remoteApply`, group `tags`): a list replaces the local one (the marker reads as `[]`); a missing list changes nothing, nil included (the tags then follow the folder), and a list this device holds is kept and sent back (`RemoteApplier.merge`, as for `captureSource`).
- **Keeping the primary inside the tags** (`RemoteApplier.reconcileTags`, after every merge and insert of a recording):
  - The server's `folder` group changed, its `tags` group did not, and this device takes the folder: that is 0.3.8's "Move to folder" (or a V6 device whose list was never written). On a recording with a written list it replaces the previous primary with the new folder and keeps the other tags; "No folder" removes only the primary. The new list is sent, so the other V6 devices get it (each makes the same translation, so it converges). With `tagIDs == nil` nothing is needed.
  - Otherwise a folder outside the list (list and folder from different writers, or this device's own legacy move meeting a new server list) is added to it (replacing the server's folder when this device keeps its own move); this is not sent by itself, since the device that wrote the list sends the translated one.
- **Deleting a tag** (here: `deleteTag`; from another device or 0.3.8: `remoteDelete(.folder)`): both call `LibraryStore.removeTagEverywhere`, which takes the id out of every written list with a new primary inside what is left, and clears the folder of recordings whose list was never written. Recordings are kept. The rewritten recordings sync as ordinary edits.
- **Same-name tags** (`InvariantRepair`, after every fetch, as for folders): tags whose `Folder.nameKey` matches merge into the oldest; `LibraryStore.retag` (also used by a rename onto a taken name) swaps the loser for the survivor in every written list (de-duplicated, survivor as primary where the loser was) and moves the folder of recordings whose list was never written.
- **Tags that have not arrived, or never will.** A fetched list may name a tag whose record has not arrived (it is kept, and shows once it does) or one deleted while another device's list still named it (a union can carry it around). After each merge the recording's row notes such ids in `SyncRecordState.unresolvedLinks` under `LibraryStore.missingTagsKey` (`"tagIDs"`, comma-separated; not a link field and not projected). `RemoteApplier.finishFetch` forgets the ids whose tag arrived and drops from the list those still missing after `unresolvedLinkLifetime` (7 days since the row last changed, as for a link); the write syncs as an edit. Normally the delete reaches every device and each strips the id itself long before that.
- **`FakeCloud`** keeps the server's value of a null or left-out `SyncSchema.addedFields` field on a save, as CloudKit and the codec do, and replaces it when a value (the marker included) is sent. `FakeCloud.injectUpdate` writes a record as another device's save would (an older build's update that leaves `tagIDs` out keeps it); `inject` is a create from scratch.
- `CKRecordCodec.kinds(.recording)` lists `tagIDs: .strings`, so `CloudSchemaSeeder` fills it (`"seed"`) when Liam seeds Development.

## What 0.3.8 (V5) sees and does

- It cannot open a V6 store. Through sync it sees every tag as a folder (create, rename and delete in both directions) and each recording in one folder, its primary tag; a recording with several tags shows under only one of them there.
- It decodes `tagIDs` by type and ignores it (out of its groups, its hashes and its apply), so it keeps no copy. Its saves rebuild the record from the archived system fields and set only the fields it knows, so CloudKit keeps the list (`CKRecordCodecTests.anOlderBuildsUpdateNeverTouchesTagIDs`, `SyncTagTests.anOlderBuildResavingTheRecordingNeverClearsItsTags`). A record it creates from scratch (re-joining after the iCloud copy was removed) has no list; a V6 device holding one keeps it and sends it back (`aRecordWithoutTheFieldNeverClearsAKnownList`).
- Its "Move to folder" replaces the primary tag on V6 and keeps the others; "No folder" removes only the primary; deleting a folder removes the tag everywhere (`anOlderBuildsFolderMoveReplacesOnlyThePrimaryTag`, `anOlderBuildDeletingAFolderRemovesTheTag`). A 0.3.8 edit that only re-sends an older folder value (for example a merge it lost) reads on V6 as a move too.

## Known gap: a device that upgrades late

- A device that fetched recordings while it was on 0.3.8 holds `tagIDs == nil` after its upgrade, with bases that agree (no `tags` group), and nothing fetches those records again until they change on the server. Until then it shows only each recording's primary tag (its folder). Its edits of other fields never clear the server's list (nil is never sent; `SyncTagTests.aStaleUpgradedDeviceNeverClearsTheListAndCatchesUpOnTheNextChange`), and it takes the full list when it fetches the record again: when another device changes the record, or sooner if CloudKit's change feed returns the device's own save (`FakeCloud`'s does; not checked on CloudKit).
- Worse: its **first tag edit** of such a recording writes a list built from the primary tag alone. If the record has not changed on the server since that device fetched it, the save goes through without a conflict and replaces the server's list, so tags other devices added before it upgraded are lost on every device. A one-off backfill after the V6 upgrade would close both (fetch every local recording's record by id with `desiredKeys = ["tagIDs", "folderID"]`, set `tagIDs` and the `tags` base hash where the list is nil and the base has no `tags` group, never running a partial record through the merge; survey §6.7). It needs a new `SyncTransport` call (a `CKFetchRecordsOperation` in `CloudKitTransport`) and is not built. Until it is, ship the iPhone's V6 build with or before the Mac's, and update every device soon after.

## Before a V6 release (Liam; no agent does these)

- CloudKit: seed Development with a team-signed Debug Mac build launched only as `open <that app> --args -useFakeEngine -seedCloudSchema` (never a plain launch: see the warning above), check the log for "Schema seed finished" and that `Recording.tagIDs` (String List, encrypted) is in the Development schema, then deploy to Production. The V6 part of the diff must be exactly that one field: no new record type, index or `sv` change. See the deploy section of `.claude/rules/sync.md` (confirm what Production already holds first).
- Write `CLAUDE.md`'s "Schema V6" decision bullet and its row in the rule-file index (left to the orchestrator of this work).

## Not yet done (as of 2026-11-30)

- The app UI. Until it moves to tags, the apps' folder counts (`folder.recordings.count`) read the primary tag only, and the folder screens still use the folder wrappers and `DeviceCopy.emptyFolder`. The kit's copy already says tags (`SyncCopy.explanation`, `DeviceCopy.privacyDetail`, `DeviceCopy.emptyTag`), so `UITests/Mac/MacSyncTests.testSwitchOnAndOffInSettings` and `UITests/iPhone/SyncSettingsFlowTests.testSwitchIsOffByDefaultAndSaysWhatSyncs`, which look for "…speaker labels, folders and voice profiles sync", fail until they are changed to "tags". Claude access reads tags (see "Tags" in `.claude/rules/claude-access.md`).
- `MacLibraryTests.testNewFolderAndFolderFilter` assumes the `library` seed has no folders; it fails against the tagged seed until the UI tests move to tags.
- The late-upgrade backfill above, and a three-way tag merge.

## Not yet verified (as of 2026-11-30)

- The V5 → V6 upgrade has run on the committed fixture only. Tags have synced against the fake iCloud only (`SyncTagTests`, the tag operations in `SyncRandomRun`); nothing has run against CloudKit. What 0.3.8 does with `tagIDs` rests on reading its code (the same paths as for `captureSource` in `schema-v5.md`) and the SDK header.
