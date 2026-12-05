---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Sharing/ShareTransport*"
  - "TranscribeKit/Sources/TranscribeKit/Sharing/ShareInvitation*"
  - "TranscribeKit/Sources/TranscribeCloudKit/*Share*"
  - "TranscribeKit/Sources/TranscribeCloudKit/CloudSharingPresenter*"
  - "**/CloudPushRouter*"
  - "**/CloudSchemaSeeder*"
  - "**/FakeCloud*"
  - "**/*ShareTransport*"
  - "**/PushDelegate*"
  - "**/PlatformServices*"
---

# Sharing: transport, pushes, wiring, the sharing schema and logging

Split out of `.claude/rules/sharing.md` on 2026-12-04 (M22), when that file reached 39,400 characters. The data, share zones and both coordinators stay in `sharing.md`; what is built and its tests are in `sharing-status.md` and `sharing-recipient.md`; the interface is in `sharing-ui.md`.

## Decisions: transport, pushes, wiring

- `ShareTransport` (`K/Sharing/ShareTransport.swift`, `AnyObject, Sendable`; built in M19): `accountHash()` (nil unless the user record id is readable now); owner: `ensureZone`, `ensureZoneShare -> ShareStatus` (create-only; url, participants as role, acceptance and permission only, `publicPermission`; `hasOthers`, `anyAccepted`, `needsReadOnly`, `isChangedOutside`), `shareStatus` (reads the share, never creates one: nil after the owner stopped sharing; added in M19 so a participant refresh cannot recreate a stopped share), `setParticipantsReadOnly`, `systemShareHandle`, `fetchOwned(_:since:) -> .zoneMissing | .changes(records, deletions, token, complete)` (every page, `ShareFetchKeys.owner`; an expired token restarts from nil inside the transport, which makes it complete), `write(_:saves:deletes:) -> [ShareRecordName: ShareWriteResult]` (one request; a delete of a record already gone is `.deleted`; a gone zone throws `.zoneMissing`), `uploadAudio` (create-only: `.uploaded` or `.alreadyThere(metadata)`), `deleteShareZone` (gone counts as done), `listOwnedShareZones` (`created` is the earliest creation date of the zone's share and `info` records, since `CKRecordZone` has none; nil when it holds neither), `personExists(_ id:)` (throws `.zoneMissing` when the `Library` zone is gone); recipient: `invitation(forLink:)`, `accept(_ ShareInvitation)`, and `acceptLink(text)` as an extension over the two (`ShareInvitation.link(in:)` finds the link in pasted text), `fetchSharedDatabase(since:) -> .tokenExpired | .changes(changed, deleted with reason, token)` (share zones only; `SharedZoneDeletionReason.removes` only for `deleted` and `purged`), `fetchSharedZone(_:since:) -> .zoneMissing | .tokenExpired | .page(records, deletions, token, moreComing)` (one page per call, so each page and its token go in one `Sharing.store` save; a record that cannot be read fails the page), `probeSharedZone -> .present | .gone | .unknown` (only `zoneNotFound`/`userDeletedZone` is gone), `downloadSharedAudio` (checks `sha256` and `bytes` itself: `.corrupt` leaves nothing at the destination), `fetchSharedAudioScalars` (`xa.` by id, scalars only), `leaveShare` (gone counts as done), `ensureSharedSubscription`. Errors are mapped once: `ShareTransportError` (`noAccount`, `networkUnavailable`, `quotaExceeded`, `zoneMissing`, `notFound`, `permissionFailure`, `tooLarge`, `alreadyExists`, `corrupt`, `cancelled`, `retryable`, `other`; `isTransient`) and `ShareAcceptError` (`notAShare`, `unavailable`, `ownShare`, `notSignedIn`, `offline`). `ShareFetchKeys` holds the three `desiredKeys` sets both transports use.
- `CloudKitShareTransport` (actor, `TranscribeCloudKit`, built in M19) uses only hand-written requests: zone saves and deletes, `modifyRecords` with `.changedKeys` and no system fields, the create-only audio save and by-id fetches through `CloudKitAudioTransfer`'s operation helpers, `recordZoneChanges` always with `desiredKeys`, `databaseChanges`, `shareMetadata(for:)` and `accept(_:)` on the container (verified against the Xcode 27 SDK's swiftinterface and headers on 2026-12-04), operation groups `share-zone`, `share-write`, `share-audio-upload`, `share-owned-fetch`, `shared-db`, `shared-zone`, `shared-audio`, `share-accept`, `share-leave`, `share-probe`; `.userInitiated` for metadata and Download Now, `.utility` for automatic audio. Without the container entitlement every call is `.noAccount` (accepting `.notSignedIn`) and nothing touches CloudKit. An invitation from the system is made with `CloudKitShareTransport.invitation(_ metadata:)`, which refuses another app's container (`.notAShare`).
- **No dependence on the engine's zone-deletion reports** (the M05 carry-over, decided in M19): sharing never asks `CKSyncEngine` whether a zone was deleted. A share zone that is gone is a `zoneNotFound` on the request that meets it; the participant's shared database reports zone deletions with their reason through its own `databaseChanges` feed; the owner's sweep checks `shp.<id>` by id in `Library` and aborts on a missing `Library` zone. So the unscoped `databaseChanges` check the M05 notes describe is not added for sharing; it stays an open point of `Library` sync (`summaries-status.md`).
- **System sharing UI** (`CloudSharingPresenter`, main actor, in `TranscribeCloudKit`, so app sources import no CloudKit; built in M19, never shown yet): iOS `UICloudSharingController(share:container:)` with `availablePermissions = [.allowPrivate, .allowReadOnly]`, presented from a view controller and finished when it is dismissed; macOS `NSSharingService(named: .cloudSharing)` with `NSItemProvider.registerCKShare(_:container:allowedSharingOptions:)` (read-only, specified recipients only, no inviting others, no access requests). It reports one `InviteOutcome` (`stoppedSharing` over `saved` over `failed`, else `cancelled`); a handle without a `CKShare` (a fake) is `failed`: saved → refresh participants and run a pass at once; stopped → `OwnedZone.shareExists = false`, the person shows "Not invited", no share is recreated until the owner invites again, and the copies stay unwritten.
- **Pushes route by database scope**, not subscription id (the server folds database subscriptions into one per database, `CloudKitTransport.swift`): `CloudPushRouter.target(userInfo)` parses `CKNotification` and returns `.library` for `.private`, `.shared` for `.shared`, `.unknown` (run both) otherwise. Both apps save `shared-changes.<bundle>` in the shared database; likely only one app gets its pushes, the other relies on its timer and activation fetches. `PushDelegate.onPush` is `(PushTarget) async -> Void` (M19), routed by `AppEnvironment.pushReceived` (M21); registration while sync is on or the recipient has senders (`wantsPushes`). The payload keys the router's tests use (`ck.met`, `ck.fet`, `ck.qry` with `dbs` 1 private, 2 public, 3 shared) were read from CloudKit's own parser on the build Mac.
- **iPhone**: `PushDelegate.application(_:configurationForConnecting:options:)` returns a `UISceneConfiguration` with `delegateClass = ShareSceneDelegate.self`; it handles `windowScene(_:userDidAcceptCloudKitShareWith:)` and `connectionOptions.cloudKitShareMetadata`. **Mac**: `PushDelegate.application(_:userDidAcceptCloudKitShareWith:)`. These two app files are the only ones that import CloudKit, and only to wrap the metadata in a `ShareInvitation` at once.
- Both apps' Info.plist have `CKSharingSupported: true` (`project.yml`, M19). No new entitlement (container, CloudKit, push and `network.client` exist), so the `release-mac.sh` allowlist is unchanged.
- `CloudSchemaSeeder` adds a seed share zone (`Share-00000000-0000-4000-8000-000000000000`) holding `ShareInfo`, `SharedRecording` and `SharedAudio` with every field filled (`shareRecords(audioFile:)`), and deletes it afterwards; it cannot make `cloudkit.share`.
- **The sharing schema** (share zones: `CKShareCodec.kinds`, pinned by `CKShareCodecTests.theKindsAreTheConsoleSchema`). The lead entered all six types in the **Development** environment by hand on 2026-12-04 from the build plan's tables (no seeder, no deploy; Production untouched; `cloudkit.share` still absent, since it needs a real accepted share). Each type also has the console's `sv` indexes (queryable, sortable). The M19 codec matches what was entered field for field:

  | Type | Field | Kind | Encrypted |
  |---|---|---|---|
  | `ShareInfo` | `senderName`, `contentHash`, `writer` | String | yes |
  | `ShareInfo` | `pv` | Int(64) | yes |
  | `SharedRecording` | `level`, `title`, `language`, `speakers`, `contentHash`, `writer` | String | yes |
  | `SharedRecording` | `summary` | Bytes | yes |
  | `SharedRecording` | `createdAt` (ms), `pv` | Int(64) | yes |
  | `SharedRecording` | `duration` | Double | yes |
  | `SharedRecording` | `transcript` (LZFSE) | Asset | no |
  | `SharedAudio` | `audio` | Asset | no |
  | `SharedAudio` | `bytes`, `pv` | Int(64) | yes |
  | `SharedAudio` | `sha256`, `format`, `contentHash`, `writer` | String | yes |
  | `SharedAudio` | `duration` | Double | yes |
  | each of the three | `sv` | Int(64) | no |
  | `SharePerson` (`Library`) | `label`, `senderName` | String | yes |
  | `SharePerson` | `createdAt` (ms) | Int(64) | yes |
  | `ShareRule` (`Library`) | `personID`, `targetKind`, `targetID`, `tagNameKey`, `level` | String | yes |
  | `ShareRule` | `createdAt` (ms) | Int(64) | yes |
  | `ReceivedSummary` (`Library`) | `ownerKey`, `recordingID` | String | yes |
  | `ReceivedSummary` | `summary` | Bytes | yes |
  | `ReceivedSummary` | `madeAt` (ms) | Int(64) | yes |
  | each of the three | `sv` | Int(64) | no |

  The three `Library` types are `CKRecordCodec.kinds` (M17), entered in Development by the lead the same day (M19b, by hand, Development only, on the basis of Liam's request of 2026-12-03 ("use … claude in chrome to update the schema, let me know if you need me to login"), the one M04b used, after Liam had signed in to the console on 2026-12-04; no separate yes for M19b is recorded, so Liam is asked to confirm it; `sync.md`), so M19b's console entry is done: the lead checked at commit 4da3802 that `CKRecordCodec.kinds`, `CKShareCodec.kinds` and the record type names equal the console field for field. Production and `cloudkit.share` stay Liam's. `cloudkit.share` comes to exist in Development only after one real share between two Apple Accounts is created and accepted (two team-signed devices with real iCloud whose libraries may take schema V9, such as two iPhones on Debug builds of this branch with no released library, or test copies under another bundle id with the iCloud entitlement; never a `-useFakeEngine` Mac build, which has no real iCloud (`sharing-ui-status.md` M22); which one is Liam's choice, still open); then the V9 Production deploy's diff must be exactly the six types above, their fields, their `sv` indexes and grants, plus `cloudkit.share`; nothing else (`sync.md` "CloudKit environments and schema deploys").

## Logging (category `sharing`, and `cloudkit` for the transport)

May log: zone names (`Share-<UUID>`), record names, the owner as `owner#<first 8 hex of the owner key>`, levels, counts, decisions, sizes rounded to 0.1 MB, times, `CKError` codes. Never: titles, summaries, transcript text, speaker, sender or person names, labels, share URLs, participant identities, `contentHash`, `writer`, or the audio sha256.
