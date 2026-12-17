---
paths:
  - "**/Schema.swift"
  - "**/SchemaV11Fields*"
  - "**/Spaces.swift"
  - "**/SpaceRulesTests*"
  - "**/SpaceFieldsBackfill*"
  - "**/SyncSpaceFieldsTests*"
  - "**/CKRecordCodecV11Tests*"
  - "**/MigrationV11Tests*"
  - "**/SyncSchema*"
  - "**/RecordProjector*"
  - "**/RemoteApplier*"
  - "**/LibraryStore+Remote*"
  - "**/CKRecordCodec*"
  - "**/schema.ckdb"
---

# Schema V11: tags on voices, spaces, Discard Voice, people joined to voices

Store schema V11 as the redesign uses it, and how each V11 field syncs. V11 was opened by Tom for tags on voices (`VoiceProfile.tagIDs`, branch `feat/voice-tags`, `voice-tags.md`); the redesign's fields were added to the same, still unreleased V11 on 2026-12-16 (branch `rd/t0-schema`, workstream 0.2 of the redesign build; the contracts are `/mnt/project-files/redesign/contracts.md`), so there is no V12. Not released. Built with no Swift compiler in the container; compiled and tested with `swift test` at gates G0 to G2 (see "Not yet verified"). The redesign that uses these fields is the only UI since the swap of 2026-12-16 (`redesign-status.md`). Sync in general is `sync.md`; the tag rules this follows are `schema-v6.md`.

## The V11 fields

All optional, all nil after the upgrade; the V10 → V11 stage stays lightweight and queues nothing to sync (`MigrationV11Tests.upgradeQueuesNothingToSync`). `TranscribeSchemaV10` and older are frozen.

| Model | Field | Type | Syncs as | Meaning |
|---|---|---|---|---|
| `VoiceProfile` | `tagIDs` | `[UUID]?` | profile `tagIDs` (group `tags`) | Tom's tags on voices (`voice-tags.md`); also the spaces a person is in. |
| `VoiceProfile` | `contactIdentifier` | `String?` | never | Apple Contacts `CNContact.identifier` of the person. Device only. |
| `Folder` | `kindRaw` | `String?` | `Folder.kind` (group `kind`) | nil or `"tag"`: an ordinary tag; `"space"`: a space. |
| `Folder` | `spaceOrder` | `Int?` | `Folder.spaceOrder` (group `spaceOrder`) | Place in the space switcher (spaces only). |
| `Folder` | `spaceRulesData` | `Data?` | `Folder.spaceRules` (group `spaceRules`) | JSON `SpaceRules`; nil = the defaults. |
| `Recording` | `spaceID` | `UUID?` | `Recording.spaceID` (group `space`) | The one space the recording is in (a `Folder` id of kind space), or nil. Never in `tagIDs`. |
| `Recording` | `spaceSetByHand` | `Bool?` | `Recording.spaceSetByHand` (group `space`) | The user chose the space (or no space); filing never changes it. |
| `RecordingSpeaker` | `discardedAt` | `Date?` | `Speaker.discardedAt` (group `discard`) | Discard Voice: keep "Speaker N", learn nothing, never ask again. |
| `SharePerson` | `voiceProfileID` | `UUID?` | `SharePerson.voiceProfileID` (group `voice`) | Joins a person you share with to their saved voice. |

## Types and accessors (read and write through these, never the raw fields)

- `TranscribeCore/Domain/Spaces.swift`: `enum TagKind: String, Codable, Sendable, CaseIterable { case tag, space }`. `struct SpaceRules: Codable, Equatable, Sendable` with `filingDeviceIDs: [String]` (`LibraryDevice` ids, uuidString, whose new recordings land in the space by the device rule; default `[]`) and `claudeCanRead: Bool` (default true); `init(filingDeviceIDs:claudeCanRead:)`, `static func decode(_ data: Data?) -> SpaceRules`, `func encoded() -> Data`, `func files(deviceID:) -> Bool`.
  - Decoding is tolerant: nil, empty, unreadable bytes and anything but a JSON object read as the defaults; a missing key or a key of the wrong type reads as that key's default; unknown keys are ignored (and dropped when the rules are written again).
  - `encoded()` is the stored form: sorted keys, device ids sorted and unique, so equal rules are equal bytes and hash the same on every device. It writes the defaults whole too (`{"claudeCanRead":true,"filingDeviceIDs":[]}`), never empty bytes.
- `TranscribeKit/Store/SchemaV11Fields.swift`:
  - `Folder.kind: TagKind { get set }` (nil and unknown raw values read `.tag`; an unknown value from a newer build is kept as it came), `Folder.isSpace`, `Folder.spaceRules: SpaceRules { get set }` (stores `encoded()`).
  - `Recording.isSpaceSetByHand`, `Recording.setSpace(_ space: UUID?, byHand: Bool)`: always writes both fields, so the `space` group is written and taking a recording out of its space syncs. Filing checks `isSpaceSetByHand` first.
  - `RecordingSpeaker.discardUndone` (a `Date` at 1970), `isDiscarded`, `markDiscarded(at:)`, `undoDiscard()`. Read `isDiscarded`, never `discardedAt != nil`; a voice with a name (`hasName`, only from a discard meeting a naming on another device) is never discarded.
  - `SharePerson.unlinkedVoice` (= `SyncSchema.clearedID`), `linkedVoiceProfileID: UUID? { get set }` (nil on a linked person writes `unlinkedVoice`).
  - Every setter writes nothing that is already so.
- Feature logic (creating a space, filing, discarding, linking a person) belongs in each feature's own `LibraryStore+<Feature>.swift`, not here.

## How each field syncs

General rules, as for V5 `captureSource`, V6 `tagIDs` and V10 `models` (`schema-v5.md`, `schema-v6.md`, `sync.md`):

- Every synced V11 field is in `SyncSchema.addedFields` (recording `spaceID`, `spaceSetByHand`; speaker `discardedAt`; folder `kind`, `spaceOrder`, `spaceRules`; sharePerson `voiceProfileID`; profile `tagIDs`). A null added field is left out of its group, and a group made only of missing added fields is left out of the hash map, so every row from before V11 hashes exactly as on V10 and the upgrade queues nothing. `sv` stays 1, so older builds are never paused.
- The codec never sends a null added field (`CKRecordCodec.encode`), so a device that never wrote a field can never clear another device's value, and **a clear has to be a value**:
  - a recording taken out of its space: `spaceSetByHand` is written (non-nil) and `spaceID` nil, which the projector sends as `SyncSchema.clearedID` (all zeros); apply reads it as nil;
  - an undone discard: `RecordingSpeaker.discardUndone` (1970), stored and sent as is;
  - a person unlinked from a voice: `SharePerson.unlinkedVoice` (`clearedID`), stored and sent as is;
  - rules back to the defaults: the encoded defaults; a kind back to tag: `"tag"`. A space's order is never cleared (a tag that stops being a space keeps its last order, which nothing reads).
- Each field's group (`SyncSchema.groups`) is its own merge unit, with the usual rule: one side changed it, that side wins; both changed it, the device saving now wins (`MergePolicy` `.keepLocal`; none of these use `.union`). `spaceID` and `spaceSetByHand` are one group, so a space set by hand never pairs with another device's filing. One exception (decision 2 across devices): when this device filed (`spaceSetByHand` not true) and the server's copy was set by hand, the server's wins (`RemoteApplier.merge`; `SyncSpaceFieldsTests.aHandChoiceBeatsAnotherDevicesFilingThatSavesLast`). A folder's kind, order and rules are three groups, so reordering spaces on one device and editing rules on another never undo each other.
- A server copy without a group (a record a build before V11 created or re-created) never clears the value this device holds: `remoteApply` leaves it, and `RemoteApplier.merge` skips the group (`keptWhenServerLacks`, after Tom's profile `tags` guard), keeps the base at the server's hashes and so sends the value back.
- Values are applied exactly as received (an unknown kind, the rules' bytes), so applying and projecting again gives the server's hash.
- Older builds (V10, 0.8.0 and earlier) decode the fields by type and ignore them; their saves set only the fields they know, so CloudKit keeps the V11 fields (`CKRecordCodecV11Tests.anOlderBuildsUpdateNeverTouchesTheV11Fields`, `SyncSpaceFieldsTests.anOlderBuildResavingTheRecordsNeverClearsTheFields`).
- `contactIdentifier` is not in any group, the projector or the codec's kinds: it never leaves the device and changing it queues nothing (`SyncSpaceFieldsTests.aVoicesContactIdentifierNeverSyncs`, `CKRecordCodecV11Tests`). Contact details are read live from Contacts, never stored.
- Tom's profile `tagIDs` keeps its own rules (union merge, `noTagsMarker`, forced create, catch-up `"profiles.v11"`): `voice-tags.md` "How a voice's tags sync".

### Catch-up `"spaces.v11"` (the late-upgrade gap)

A device that fetched records on V10 dropped the V11 fields and holds bases that agree with the server, so nothing fetches those records again until they change. `SyncCoordinator.CatchUp.spacesV11` (`"spaces.v11"`, run before `"profiles.v11"`, which stays last; a fresh join marks it done) closes this once per account:

- refetches every `Folder`, `Speaker` and `SharePerson` record (`SyncCoordinator.spacesTypes`, in that order);
- then, only if a space exists here, reads `spaceID` and `spaceSetByHand` of recordings whose `space` base and both fields are nil, by id (`SpaceFieldsBackfill`, built as `RecordingFieldsBackfill`: partial records never go through the merge, the group's base becomes the partial's hash, nothing is queued, chunks of 100 while the run is current). With no space anywhere it reads nothing, so existing users pay only the three refetches.
- Cost: one full fetch of every speaker record per account (the largest of the three types). Accepted for correctness; not measured.

## CloudKit

- `cloudkit/schema.ckdb` gains: `Folder.kind` (ENCRYPTED STRING), `Folder.spaceOrder` (ENCRYPTED INT64), `Folder.spaceRules` (ENCRYPTED BYTES), `Recording.spaceID` (ENCRYPTED STRING), `Recording.spaceSetByHand` (ENCRYPTED INT64), `Speaker.discardedAt` (ENCRYPTED INT64, milliseconds), `SharePerson.voiceProfileID` (ENCRYPTED STRING), and Tom's `VoiceProfile.tagIDs` (LIST<ENCRYPTED STRING>), which the file was missing.
- Added to Development (`import-dev --yes` with the committed `cloudkit/schema.ckdb`; `pull-dev` left the file unchanged) and deployed to Production on 2026-12-17 for the 0.10.0 release (PR #92), by Claude in Chrome after Liam signed in to the console. `diff-production` before the deploy showed exactly these 8 additions (`Folder.kind`, `Folder.spaceOrder`, `Folder.spaceRules`, `Recording.spaceID`, `Recording.spaceSetByHand`, `Speaker.discardedAt`, `SharePerson.voiceProfileID`, `VoiceProfile.tagIDs`); the console's diff (Production version of 2026-12-10 against Development of 2026-12-16, 383 lines becoming 391) listed the same 8 fields on 5 types, with no new type, index or security role; `diff-production` after it said "no differences". `CKRecordCodec.kinds` lists every one, so `CloudSchemaSeeder` fills them (`CKRecordCodecV11Tests.theSchemaSeedFillsTheV11Fields`).

## Tests

- `TranscribeCoreTests/SpaceRulesTests`: defaults for nil, empty, garbage and `{}`; unknown keys ignored and dropped on write; wrong-type and missing keys default per key; the canonical stored form; `files(deviceID:)`; `TagKind` raw values.
- `MigrationV11Tests`: the new fields are nil after the V10 → V11 upgrade; no V11 group in any base or projection after it; `v11AddsOnlyOptionalFields` (per entity, `changedEntities`); `redesignFieldsRoundTripInAnUpgradedStore`. The V8 to V10 migration tests exclude `MigrationV11Tests.changedEntities` from their on-disk hash comparison.
- `TranscribeCloudKitTests/CKRecordCodecV11Tests`: kinds, added fields and groups; every field round-trips encrypted and null is never sent; an older build's update keeps the fields; a cleared space goes as `clearedID`; the seeder fills them; `contactIdentifier` is never in a projection, hash or record.
- `SyncSpaceFieldsTests` (`TwoDevices`): rows without the fields hash as before; clears projected as values; every field and every clear reaches the other device; the device saving last wins the space; an older build resaving or re-creating a record never clears the fields; `contactIdentifier` never syncs; the catch-up brings what an older build dropped; the catch-up reads no recording while no space exists.
- Updated counts: `SchemaTests` (recording groups and added fields), `CKRecordCodecTests` (recording added fields), `SyncDeviceTests` (refetches per catch-up).

## Notes for the features that use these fields

- Deleting a space with `deleteSpace` (tranche 1.3, `spaces.md` "Store as built") clears `Recording.spaceID` of its recordings on that device; a fetched delete (`removeTagEverywhere`) does not, and the cleared recordings arrive as edits. Readers treat a `spaceID` naming no space here as no space (it may also be a space that has not arrived yet).
- Sync's same-name repair (`InvariantRepair`) merges by kind and name since tranche 1.3: a space and a tag with the same name never merge; two spaces of the same name merge and their recordings' `spaceID` moves to the survivor (`retag` itself never moves `spaceID`).
- Merging two people: `LibraryStore.carryV11Links(from:into:)` (`LibraryStore+MergeV11.swift`, tranche 1.6), called from `mergeProfiles`, carries `contactIdentifier` to a survivor without one and re-points `SharePerson.voiceProfileID`.
- Claude access honours `SpaceRules.claudeCanRead` and never lists a space as a tag (`spaces.md` "Let Claude read").

## Not yet verified (as of 2026-12-16)

- Written without a Swift compiler; compiled and `swift test` passed at gate G2 (4,431 tests; G0 fixed `SyncSpaceFieldsTests`' rules order). The data review's sync fixes after G2 (a space set by hand beats another device's filing, a space merged away elsewhere moves this device's recordings) have not compiled yet (G3 running).
- Nothing has run against CloudKit or on a real device. The fields in "CloudKit" above are in Development and Production since 2026-12-17, but no build has saved or fetched them there yet.
- The catch-up's cost on a large library (every speaker record fetched once).
