---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Sharing/**"
  - "TranscribeKit/Sources/TranscribeCloudKit/*Share*"
  - "**/*Share*"
  - "**/*Sharing*"
  - "**/*SharedWith*"
  - "**/ReceivedSummary*"
  - "**/MigrationV9*"
  - "**/V8FixtureWriter*"
  - "**/CloudPushRouter*"
  - "**/CloudSchemaSeeder*"
  - "**/FakeCloud*"
---

# Sharing: what is built, its tests, and what is not yet verified

Split out of `.claude/rules/sharing.md` on 2026-12-04 (M18), when that file neared 40,000 characters. The decisions stay in `sharing.md`; this file records each milestone's build, its tests and the open points. The interface is in `.claude/rules/sharing-ui.md`.

## Built so far (M17, 2026-12-04; fakes only)

- Tests: `MigrationV9Tests` (the V8 fixture upgrades keeping every row and base hash, `upgradeQueuesNothingToSync`, `v9AddsPeopleRulesAndReceivedSummaries`, `backupOnceAndMarkerV9`, `freshInstallTakesNoBackup`, `sharingRoundTripsInAnUpgradedStore`; `"sharing.v9"` not done after the upgrade), `V8FixtureWriter` and `Fixtures/V8Library` (written on unchanged V8 code), `SchemaTests.migrationPlanListsV1ToV9`, `LibraryStoreSharingTests` (names, `effectiveSharesTakeTheHighestRule`, not-ready recordings, duplicate rules, inactive rules kept, no name-key fallback, the explicit deletes, renames and merges, received summaries and the pending-delete refusal), `SyncSharePeopleTests` (`twoOwnerDevicesConverge`, `duplicateRulesCountOnce`, `deletingAPersonDeletesTheirRulesEverywhere`, `aRuleWhosePersonIsMissingEightDaysNeverSendsNull`, `anOlderBuildPlusTheReplayBringsPeopleAndRulesOnce`, `aCatchUpThatFailsAfterPeopleArrivedRunsWholeAtTheNextStart` (rules or received summaries failing), `retagMovesRulesKeepingTheHigherLevel`, `anOlderBuildsSameNameMergeKeepsTheShare`, `aNewTagWithALeftOverRulesNameSharesNothing`, `aReceivedSummarySyncsAndTheFirstInICloudIsKept`, `removingAnAcknowledgedReceivedSummaryDeletesItEverywhere`, `removingAReceivedSummaryTheServerNeverAcknowledgedSendsNothing`, `aPendingDeleteNeverRemovesASummaryRemadeOnTheOtherDevice` (A's round sends nothing), `aDeleteDueWinsOverAnUnchangedCopy` (queued, or not marked with sync off), `remadeElsewhereNeedsABaseThatDiffers`, `aSummaryMadeOverAnUnmarkedDeleteGoesOut` (sync off: old record kept or deleted by B; running: `unknownItem`), `aLateDeleteNeverRemovesASummaryMadeHereAndNotYetSent`; `LibraryStoreSharingTests` also `aRuleWhoseTagIsGoneNeverResolvesByItsNameKey`, `aTagMadeAfterTheRuleNeverRevivesIt`, `aTagDeletedElsewhereMovesItsRulesOntoAnOlderTagOfTheSameName`, `aTagDeletedElsewhereWithNoSurvivorTakesItsRules`, `anUnmarkedDeleteRefusesANewSummaryOnlyDuringAMassDeleteHold`), `CKRecordCodecTests.theSharingTypesRoundTripEncrypted` and `theSchemaSeedFillsEverySharingField`, `AudioMarkerTests` (apply order 12), `SyncRoundTripTests` and `CKRecordCodecTests` libraries with one of each new type.

## Built so far (M18, 2026-12-04; fakes only)

- `K/Sharing/ShareZoneName.swift`: `ShareZoneName` (`Share-<UUID>`, parsed only as written, upper case) and `ShareRecordName` (`info`, `xr.<id>`, `xa.<id>`; `cloudkit.zoneshare`, other prefixes and lower-case ids parse as nil; `writeOrder`: `info`, then each recording's `xr.` before its `xa.`). `ShareRecordType` (`ShareInfo`, `SharedRecording`, `SharedAudio`).
- `K/Sharing/ShareCopyContent.swift`: `ShareValue`, `ShareKey`, `ShareCopyRecord.make` (every key of the type, `.null` for what is left out, `sv` 1, `pv` 1, `contentHash`, `writer`), `SharedSpeaker`, and `ShareCopyContent`: `speakers(of:)`, `sentSummary` / `readSentSummary`, `summaryInput(transcriptData:language:speakers:)`.
- `K/Sharing/ShareProjector.swift`: snapshots (`SharePersonSnapshot`, `ShareRecordingSnapshot`, `ShareProjectionInput`, read by `LibraryStore.shareProjectionInput()` on the main actor; only ready recordings a rule reaches are read), `ShareProjector.levels`, `project(_:installID:salt:)` (nil for an empty install id; one `ShareZoneProjection` per person, `info` always, `xr.` per recording, `audioRecordingIDs`), `infoRecord`, `recordingRecord`, `audioRecord(recordingID:audio:writer:)` with `SharedAudioFile`, `writer(installID:salt:zoneName:)`.
- `K/Sharing/SharingSchema.swift` (`SharingSchemaV1`, `SharingMigrationPlan` with no stages, `OwnedZoneProblem`), `SharingContainerFactory.swift`, `SharingStore.swift` (`SharingScope`, `SharedRecordingRef`, `SharedRemoval`); `AppPaths.sharingStoreURL`, `sharedAudioDirectory`, `sharedIncomingDirectory`, `shareOutgoingDirectory`, `prepareSharing()`, `sharedAudioURL(fileName:)`, `clearSharingScratch()`.
- Nothing opens `Sharing.store` or calls `prepareSharing()` at launch yet: the coordinators that use them (M20, M21) wire them in `AppEnvironment`.
- Tests: `ShareProjectorTests` (`theHighestRuleWins` agreeing with `effectiveShares`, `untaggingOrARecordingNotReadyDropsTheCopy`, `summaryLevelHasNoTranscriptOrSpeakers`, `aSuggestedSpeakerIsNil` (Forget's snapshot still sent), `byDeviceIsStripped` (a newer format too; read back with the zero device), `everyKeyIsSetEvenWhenNil` for `info`, `xr.` and `xa.`, `theHashIsEqualAcrossDevicesAndLocales` (two seeded devices, the `info` hash pinned against `shasum` outside Swift), `speakersSharingAKeyAreNamedByTheSmallestID` (checked to fail with the store's order), `aCopysSummaryInputsMatchTheOwners`, `theTitleIsTypedElseAutomaticElseNone`, `theWriterIsPerInstallAndZone`, `zoneAndRecordNamesParseStrictly`, `theProjectorVersionIsPartOfTheHash`), `SharingSchemaTests` (six models at 1.0.0, disjoint from the library's schema, on disk with marker and backup exclusion across two opens, in memory writes nothing, the folders and scratch clearing), `SharingStoreTests` (keys, `rowsAreKeyedByAccountAndEnvironment`, `hiddenPairsAreKeptWhenAPairRemovesItsSender`, `aRemovalOrphansOnlyRecordingsWithNoCopyLeft`, `launchCleanUpNeverDeletesAHiddenPairsAudio`, `ownedCopiesTombstonesAndServerTruth`, `aCopyIsMadeOnceAndEditedInPlace`, `theWriterSaltIsMadeOnce`).
- Not built yet: everything from M19 on (the transport, the fakes with shares, the codecs, push routing, both coordinators, the UI).

## Not yet verified (designed 2026-12-03; data layer, projector and `Sharing.store` built 2026-12-04)

- Known gaps (review 2026-12-04): a received-summary delete `CKSyncEngine` sends before fetching the copy made again elsewhere removes that copy from iCloud and the other device until the delete's acknowledgement sends it again as new (rule 3 needs the fetch first; with the fetch first, the queued delete is taken out); a summary kept by rules 2 and 3 for a share that really is gone comes back in iCloud until the device holding it sees the withdrawal; a same-name merge by an older build reaching a device before the survivor does, or an older build's rename onto a taken name, deletes the rules (a share stopped, never one made).
- The V8 → V9 upgrade has run on the committed fixture only. The three `Library` types have synced against the fake iCloud only; they are not in the Development schema yet (M19b, only on Liam's yes, or Liam seeds it) nor in Production.

- Against real CloudKit: `desiredKeys` returning decrypted `encryptedValues` in shared zones; `.changedKeys` with nil clearing a key and overwriting without system fields; zone names with a hyphen; changing a participant's permission; the participant change feed after a revoke (assumed: the zone deleted in their shared database); `participantRole` for an owner opening their own link; names left blank since iOS 26; whether a from-nil zone fetch lists every live record.
- Whether a share URL opens a Developer ID Mac app (hence pasting the link); `NSSharingService(.cloudSharing)` and its delegate in a Developer ID app; a cold launch of the iPhone from a link through the scene delegate.
- Which app keeps the shared-database push subscription; the owner's iPhone `changes.` subscription also fires on share-zone writes from its other devices.
- The zone-count limit (one zone per person); quota shared between `Library`, audio and share zones.
- Convergence rests on `Library` convergence, the fetch before each pass and the contested cap; a non-determinism bug shows as `share copy contested` in the log, not as a loop. A wrong removal destroys the recipient's own summary: the gates, the local-intent rule, held removals, the brake and probe-before-remove are the defences.
- The 10-minute wait for remote-caused removals and the 24-hour sweep age are guesses.
- `cloudkit.share` appears in Development only after a real share is created and accepted (Liam, two accounts); it must then be deployed.
- Rule files to update when built: `audio-sync.md` (the written asset exception), `sync.md` (the shared database, push routing), `claude-access.md` (shared items excluded), the product rules in `CLAUDE.md` (the docs milestone).
- `Sharing.store` has run in tests only (in memory, and on disk in a temporary folder on the build Mac). Not checked: that the backup exclusion set at each open holds for SQLite's `-wal` and `-shm` on a real iPhone backup, and the file protection of `SharedAudio/`, `SharedIncoming/` and `ShareOutgoing/` on a real iPhone.
- The projector's hashes agree across devices only while every device holds the same transcript bytes; sync carries them as they are (`RecordProjector`, `remoteApply`), but two devices that each re-encode a transcript (a speaker change made on both before syncing) hold different bytes until sync settles, and their copies differ meanwhile (the contested cap is the guard).
