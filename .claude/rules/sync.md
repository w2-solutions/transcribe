---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Sync/**"
  - "TranscribeKit/Sources/TranscribeCloudKit/**"
  - "TranscribeKit/Tests/TranscribeCloudKitTests/**"
  - "Apps/Shared/Sources/Sync/**"
  - "**/*Sync*"
  - "**/FakeCloud*"
  - "**/FakeTransport*"
  - "Apps/*/*.entitlements"
---

# iCloud sync (records) and CloudKit environments

The record sync design (`CKSyncEngine`), CloudKit environments, and Production schema deploys. Read the schema deploy section before any release that adds a record type or field. Audio sync is in `.claude/rules/audio-sync.md`. Split out of `CLAUDE.md` on 2026-11-30; it loads when a matching file is read or edited. The always-loaded rules, and the index of the other rule files, are in `CLAUDE.md`.

## Decisions

- **Sync design** (decided 2026-11-24): `CKSyncEngine`, private database, container `iCloud.ai.w2solutions.transcribe`, one zone `Library`, over the local SwiftData store opened with `cloudKitDatabase: .none`. Never enable SwiftData's own CloudKit sync.
  - Sync state (`SyncRecordState`, `SyncAccountState`) lives in `Library.store` and is saved in the same save as the applied data.
  - Merges happen per field group, three-way against base hashes; the device saving now wins a group both sides changed, except a speaker's rejected names and a recording's tags (schema V6), which are united. Delete wins.
  - Tags (schema V6, 2026-11-30) sync as the synced `Folder` record (a tag) and the recording's `tags` group (`tagIDs`, beside the legacy `folderID`, which stays the primary tag that 0.3.8 shows). The details, what older builds see, and the known gap for a device that upgrades late are in `.claude/rules/schema-v6.md`.
  - Only `.ready` recordings (and their speakers) sync. Processing state, match traces and search text stay on the device. Audio syncs separately, beside the engine and never through it: the bytes as `AudioFile` records in the private database's default zone, with a small `RecordingAudio` marker in `Library` (see "Audio sync").
  - Record fields go in `encryptedValues` (except the schema version `sv`, the transcript asset and the `AudioFile` audio asset). A record with a newer `sv` pauses sync ("Paused: update Transcribe"), except an audio marker: markers are taken out before that check, and one from a later build only makes that recording say "Update Transcribe to play this audio".
  - A full scan that would delete many records (more than 25 of a type and over 20% of them) pauses and asks before sending the deletes.
  - `TranscribeKit/Sync` has no CloudKit import; only `TranscribeCloudKit` imports CloudKit.
  - Changes arrive by iCloud push, with a check every 60 s as a safety net while the app is in front and none in the background (Liam, 2026-11-24, after pushes to the Mac proved late or missing; an earlier same-day decision of no timer at all was reversed). Do not shorten the interval or poll in the background without asking. iCloud pushes only to the app (bundle id) that created a subscription, and the two apps share the container under different bundle ids, so each app keeps its own silent `CKDatabaseSubscription` named `changes.<bundle id>` (`CloudKitTransport.ensureOwnSubscription`); the engine's single subscription only ever reached whichever app turned sync on first. A push runs `SyncCoordinator.remoteChangeNotified` through each app's `PushDelegate`. Sync also fetches when the app comes to the front (`setForeground`, at most once per 10 s) and when asked (the Sync Now toolbar button on both apps, pull down on the iPhone's Recordings list, Cmd-R on the Mac). `CloudKitTransport.fetchChanges` also catches up with its own `recordZoneChanges` token, because the engine's `fetchChanges` did not always reach the server.
  - A local change is sent 1 s after it is saved (`sendLocalChanges`); the engine's own scheduled send waited minutes on the iPhone.
  - After a send leaves work behind (a merged conflict, a retryable error, a failed send), the coordinator runs its own follow-up sync with backoff (3 s, 15 s, 60 s, then every 5 min); `CKSyncEngine` does not reliably send these again. `FakeTransport.setMaxAttemptsPerSend(1)` behaves like the engine.
  - Naming or confirming a saved voice never writes its `VoiceProfile` (`namedAt` is set once, when the profile is made), so two devices naming one person do not conflict on it.
  - Every send and fetch outcome is logged with record type, record name and CKError code as public (`/usr/bin/log show --predicate 'subsystem == "ai.w2solutions.transcribe"' --info`), never field values. The last problem shows under the Settings status line until a sync goes through. One written exception, for audio sync (decided 2026-11-26 at Liam's request): its lines (category `audio` from `AudioSync`, and `cloudkit` from `CloudKitAudioTransfer`, both in Settings → Troubleshooting → Copy sync log (Mac: Settings → About)) may log record names (`au.<UUID>`, `af.<UUID>`), transfer sizes rounded to 0.1 MB (the `bytes` field), transfer and encode times, counts, network kind, decisions, `AudioTransferError` case names and CKError codes. Never a recording's `duration` field, the sha256 (it fingerprints the content), titles, text, names, or file paths beyond `<UUID>.<ext>`.

## CloudKit environments and schema deploys

- CloudKit environments (`TRANSCRIBE_ICLOUD_ENV`, both apps): Debug builds use Development; Release builds and the Developer ID export use Production. To test the phone against the Developer ID Mac, build the iPhone with `TRANSCRIBE_ICLOUD_ENV=Production` on the xcodebuild line.
- Push (`TRANSCRIBE_APS_ENV`) stays `development` in every configuration of both apps, because builds and archives are signed with a development profile, which allows nothing else. The Developer ID export sets `production` from its profile (`release-mac.sh` checks it). It picks the push gateway, not the CloudKit environment.
- New record types or fields must be deployed to Production in the CloudKit Console before a release can sync. This cannot be undone. The schema was first deployed on 2026-11-24 (six record types); `VoiceGroupLabel` was deployed on 2026-11-26 (seven; the console's diff was that type, its two `sv` indexes and its grants, nothing else). Read in the console on 2026-12-02, Production holds everything up to schema V6: `AudioFile` and `RecordingAudio` (audio sync), `Speaker.captureSource` (V5) and `Recording.tagIDs` (V6, an encrypted String (List), deployed that day; its diff was that one field, see `schema-v6.md`). With that deploy Development and Production are equal. `AudioFile` needs a QUERYABLE index on `recordName`: without it the orphan sweep and Remove iCloud Copy cannot list blobs, so orphaned audio would stay in iCloud for good.
- Before any deploy, make the Development schema complete: Development only defines a type or field when a record with it is first saved, so fields that were always empty on our devices are missing (on 2026-11-24: `VoiceNegative`, a recording's `title`, `language` and `marks`, a speaker's `rejectedProfileIDs`). Run a team-signed Debug Mac build once with `open <that app> --args -useFakeEngine -seedCloudSchema` (as on 2026-11-26; the fake engine keeps the real Mac library closed, and a Debug build shares `/Applications/Transcribe.app`'s container) (`CloudSchemaSeeder` saves one record of every type with every field of `CKRecordCodec.kinds`, `RecordingAudio` included, in a zone of its own, then deletes it; it also saves one `AudioFile` with a 4-byte asset and every field in the **default zone**, record name `af.00000000-0000-4000-8000-000000000000`, then deletes it by id, so that type is defined where the app uses it), check the log for "Schema seed finished", then deploy and compare the field counts in the console's diff.
- Development and Production are separate databases. A build for the other environment forgets its sync state and joins again (`SyncCoordinator.resetIfCloudEnvironmentChanged`, from the Info.plist key `TranscribeICloudEnvironment`); without that, sync state from one would read as "deleted on the server" in the other and delete local data. Never remove this guard.

## Testing

- Sync logic is tested in `swift test` with `FakeCloud` / `FakeTransport` (several in-memory devices on one fake server); `TranscribeCloudKitTests` round-trips the `CKRecord` codec. UI tests select a fake sync scenario with the environment variable `TRANSCRIBE_SYNC=fake:<scenario>` and a capture channel with `TRANSCRIBE_CHANNEL` (both read only with the fake engine or in UI tests). UI-test and fake-engine runs never create a CloudKit transport or a `CloudKitAudioTransfer`, so they never touch CloudKit.

## Not yet verified (as of 2026-11-25 unless a bullet gives its own date)

- Sync has run between the real iPhone and Mac in the Development environment only. Production (TestFlight plus the Developer ID Mac app) had not been tested when this was written.
- Pushes to the Mac were unreliable in Development (none, or one after 99 s), although the iPhone got them at once. Whether Production is better is the open question.
- A recording or voice that sync deletes while it is on screen (investigated 2026-11-25): no crash in `swift test` on macOS 27 (a held model reads its last values and has no context; `GoneModelsTests`), so the reported crash is not reproduced; iOS on a device is untested. The stale screens, sheets and prompts it left are now closed (`GoneModelObserver`, `Router.dropGone`, `GoneModels.isGone` in the views), but that has not been watched in a running app: check it with the two-device checklist.
- The manual two-device checklist has only been partly run: recordings and a speaker's name reach the other device. Not yet checked: deletes reaching the other device, turning sync off with Keep, signing out.
