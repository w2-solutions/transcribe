---
paths:
  - "**/*VoiceTag*"
  - "**/VoicesListModel*"
  - "**/TagPicker*"
  - "**/V10FixtureWriter*"
  - "**/MigrationV11Tests*"
  - "**/LibraryStore+VoiceTags*"
---

# Tags on voices (schema V11)

A saved voice (`VoiceProfile`) carries tags from the same tag set recordings use, so the Voices screen can filter and group people the way the Library does recordings. Built on the branch `feat/voice-tags` on 2026-12-11 from 0.7.0 (f440633) and brought up to 0.8.0 (also V10) before its pull request, not released, tested with fakes only (`swift test`, the iPhone simulator, both app builds; the Mac app only with sample data under a preview bundle id). The recording side this follows is `schema-v6.md`; sync in general is `sync.md`; the UI it matches is `ui-redesign.md` and `ui-redesign-rounds.md`.

## Decisions

- **One tag set.** A voice's tags are `Folder` records (`Tag`), the same ones recordings carry: no second namespace, no new record type. A tag made from a voice profile appears in the Library's chip bar and Manage tags too (with no recordings), and a tag made for recordings can go on a voice.
- **Tags never touch matching.** Nothing in matching, curation, the cohort or the matching log reads a voice's tags (`VoiceTagStoreTests.tagsNeverChangeWhatMatchingReads`); they never decide who is recognised, suggested or auto-labelled. Nothing tags a voice by itself. Decided 2026-12-11: tags only organise. Letting a recording's tags narrow who is named was considered and not chosen.
- **Not shared, not Claude.** A voice's tags are never in a share zone (`ShareProjector` reads recordings only; `VoiceTagStoreTests.aSharedTagOnAVoiceSharesNothing`), and the Claude access code was not changed: it reads a saved voice only for its name. Limit, left as it is because the Claude access code is being changed on another branch: when Claude passes a `tag` it does not know, the reply lists every tag's name (`knownTags`), so a tag made only for voices is named there; which voices carry it never is.

## Schema V11

- `TranscribeSchemaV11` copies V10 (frozen) and adds `VoiceProfile.tagIDs: [UUID]?` (a lightweight V10 → V11 stage; marker `Library.schema-v11`, backup `Library.pre-v11-backup.store`). `Fixtures/V10Library` was written by `V10FixtureWriter` (gated by `TRANSCRIBE_WRITE_V10_FIXTURE`) on unchanged V10 code before the schema changed (commit fb74a48), and `MigrationV11Tests` upgrades it. Builds from before V11 (0.8.0 and earlier) cannot open a V11 store: launch a V11 Debug Mac build only with `-useFakeEngine` until a V11 release is out.
- nil means never written and reads as no tags; every new voice starts nil, so the upgrade writes nothing. `[]` is a real "no tags" (the last tag removed). A written list is stored sorted by `uuidString`.
- The older migration tests (V8 to V10) compare on-disk hashes without `VoiceProfile`, as V10's did without `LibraryDevice`; V10's backup, marker and fresh-install tests moved to `MigrationV11Tests`.

## Store API (`LibraryStore+VoiceTags.swift`, in `LibraryStoring` with `notImplemented` defaults)

- `setVoiceTags(profileID:tagIDs:)`, `addTag(_:toVoice:)`, `removeTag(_:fromVoice:)`, `addTag(named:emoji:toVoice:) -> UUID` (finds the tag by title or makes it, then applies it, in one save). An edit that changes nothing writes nothing. `VoiceProfile.tagIDSet`, `hasTag(_:)`, `tags(resolvingIn:)` (display order, skipping ids with no tag here).
- Renaming, deleting and merging tags reach voices exactly as recordings: `deleteTag` and a fetched delete (`removeTagEverywhere`) take the id out of every voice's list; a rename onto a taken name and sync's same-name repair (`retag`) swap the loser for the survivor in every voice's list. A fetched delete of a tag that has an older tag of the same name here is a same-name merge made elsewhere, so voices move to that one instead of losing the tag (`settleVoiceTags(ofRemovedTag:)`, as share rules do): a build before V11 merges recordings only.
- Merging two people: the survivor gets the union of both voices' tags (a voice never tagged changes nothing). Deleting a voice deletes only the voice.
- Ids of tags that have not arrived are kept in the list and skipped when shown, noted in the voice's sync row under `LibraryStore.missingTagsKey`, and dropped after `unresolvedLinkLifetime` (7 days), as for recordings.

## How a voice's tags sync

- The profile record gains one field, `tagIDs` (an encrypted string list), alone in a new group `tags`, and listed in `SyncSchema.addedFields(.profile)`: a voice with `tagIDs == nil` hashes exactly as on V10, so the upgrade queues nothing (`MigrationV11Tests.upgradeQueuesNothingToSync`). `sv` stays 1, so older builds are never paused.
- Wire rules are the recording's (`schema-v6.md`), without a primary: a written list is sent sorted; nil is never sent (`CKRecordCodec.encode` skips null added fields), so a device that never wrote the list cannot clear it; the last tag removed sends the marker `SyncSchema.noTagsMarker` ("none").
- Merge: one side changed the group, it wins as usual; both changed it, the union (`MergePolicy` `.union`). A record without the field never clears a list this device holds (kept and sent back, `RemoteApplier.merge`). Known limit, as for recordings: a tag removed on one device while another changes the same voice's tags in the same sync window comes back (a resurrection, never a loss).
- A voice's first written list on a record whose agreed base has no `tags` group goes out as a create (`SyncCoordinator.forcesCreate`), so it meets the server's copy and unites with the tags other devices gave the voice since; it costs one round trip per voice's first tag edit on each device.
- Catch-up `"profiles.v11"` (last in `SyncCoordinator.catchUps`; a fresh join marks it done): every `VoiceProfile` record is fetched again once after the upgrade, for the lists a V10 build dropped from what it fetched.
- Older builds (V10, 0.8.0 and earlier) decode the field by type and ignore it; their saves rebuild the record from its system fields and set only the fields they know, so the list stays on the server (`CKRecordCodecTests.anOlderBuildsUpdateNeverTouchesAVoicesTagIDs`, `SyncVoiceTagTests.anOlderBuildResavingTheVoiceNeverClearsItsTags`).
- Known limits while a V10 device (0.8.0 or earlier) still syncs, each a tag lost and never a voice: it renames a tag onto a taken name (voices lose the old tag; the survivor has another name, so nothing links them), it merges two people (the loser's tags go with the loser), or it deletes a tag only voices carry (it says no recordings use it). A V11 device that has not finished `profiles.v11` can drop the loser's tags in a people merge the same way.
- Two narrow windows, as other records have: a first tag on a voice just forgotten elsewhere re-creates its record until the follow-up delete (a device fetching in between sees it briefly, and if it was "me" the repair can move "me" to it); a voice forgotten while the `profiles.v11` page holding it is in flight can reappear on that device, with no samples, until it is edited there.
- `CKRecordCodec.kinds(.profile)` lists `tagIDs: .strings`, so `CloudSchemaSeeder` fills it (`CKRecordCodecTests.theSchemaSeedFillsAVoicesTagIDs`).

## The interface (removed at the swap, 2026-12-16)

The redesign of 2026-12-16 does not ship these screens (its decision 9; `people.md`): the swap deleted `VoicesView`, `MacVoiceList`, `VoiceDetailView` and `VoiceTagViews`, and with them the Voices chip row and grouping, the profile's tags line and `VoiceTagsFlowTests`. The person page shows the spaces a voice is in (a space is a tag of kind space on `VoiceProfile.tagIDs`, `spaces.md`), never its tags. Kept: the data and how it syncs (above and below), the store API, `VoiceTagGrouping.counts` and `VoiceTagCopy.count` (the tag picker's voice counts) and the tag picker's voice mode in code, which nothing opens; the delete and merge wording that counts voices still shows in the tag picker. The grouping itself (`VoiceTagGrouping`'s chips, filter and sections, `VoiceTagSection`, `AppSettings.voicesGroupByTag`, `AppEnvironment.collapsedVoiceTagSections`) was removed as dead on 2026-12-16 (`redesign-status.md` "Left behind by the swap"). `scripts/sim.sh --voice-tags` went with them (tranche 3c). The bullets below are history.


- **Voices list** (iPhone `VoicesView`, Mac `MacVoiceList`, over the pure `VoiceTagGrouping`): once a saved voice carries a tag, a chip row shows All and one chip per tag a saved voice carries, in title order. Unlike the Library's chip bar (every tag), tags no voice carries are left out, so a chip never filters to nothing. A chip shows only the saved voices carrying it, and hides the unnamed voices (they carry none); tapping the selected chip goes back to All. The filter is not remembered.
- **Group by tag**: sections per tag a saved voice carries, by title, then "No tag" (a voice whose only tags have not arrived counts as none); a voice with several tags shows in each; each section collapses. iPhone: the toggle leads the chip row; Mac: it sits in the list header, hidden while a tag is selected, and the list is flat while searching. The setting is its own (`AppSettings.voicesGroupByTag`, `settings.voicesGroupByTag`) and so are the collapsed sections (`AppEnvironment.collapsedVoiceTagSections`, key `voices.collapsedTagSections`): grouping voices never regroups the Library. Per device, never synced. The Mac's View → Group by Tag stays the Library's.
- **Voice profile** (`VoiceDetailView`, shared): a tags line under the header (`VoiceTagsLine`): chips, then "Add tag", which opens the tag picker in voice mode (iPhone a sheet, `VoiceDetailSheet.tags`; Mac a popover on "Add tag"). A chip shows the Voices list filtered by its tag (`Router.showVoices(tag:)`; the iPhone goes back to Voices, pushing it when the profile came from elsewhere); its context menu has Remove tag and Show voices tagged ….
- **Tag picker voice mode** (`TagPicker(mode: .applyVoice(profileID:))`): rows toggle at once and count voices ("2 voices"); "Create “X”" makes the tag and puts it on the voice; a removal never asks (nothing is shared through a voice's tags); the picker closes when the voice goes.
- **Wording**: deleting a tag a saved voice carries adds what happens to voices ("… It also comes off 1 saved voice.", or "No recordings use it. It comes off 2 saved voices on all your devices."); merging names "Recordings and voices tagged …" when the losing tag is on a voice. Both in the tag picker and the Mac sidebar. Without voices every string is as before V11 (`VoiceTagGroupingTests.tagWordingWithoutVoicesIsUnchanged`). The rest: `VoiceTagCopy`.
- Tags on these screens draw through `TagGlyph` and `FilterChip(tagEmoji:)`, so they follow Settings → General → Tag icons (`ui-redesign-rounds.md` "Tag icons").
- Identifiers: `AX.Voices.filterBar`, `.groupToggle`, `.filterAll`, `.tagFilter(i)`, `.section(i)` (labels "Work, 2 voices", values "Collapsed"/"Expanded"); `AX.VoiceDetail.tags`, `.tag(j)` ("Tag, Work"), `.addTag`.
- Seed `voiceTags` (`voiceGroups` plus tags: Karan Work and Ideas, Tom Work and Personal, Liam none); `scripts/sim.sh --voice-tags` shoots 18 to 22 (needs `axe` for the taps).

## Tests

- Kit: `MigrationV11Tests` (every row and base hash kept, nothing queued, only `VoiceProfile` changes, backup once and marker, fresh install, round trip), `SchemaTests.migrationPlanListsV1ToV11`, `VoiceTagStoreTests` (11: the API, delete, rename-merge, same-name repair, person merge, missing ids, sync marking, sharing, matching untouched; mutation-checked), `SyncVoiceTagTests` (20, most on two fake devices: a same-name merge by an older build, a first tag on a forgotten voice, a tag reaching the other device, both tagging one voice, the last tag removed, a tag deleted, deleted while the other adds it, renamed, renamed onto a taken name, same-name repair, merging two people, an older build re-saving, a record without the field, a stale upgraded device's first edit, the V11 catch-up, sync off and on, a tag that never arrives; mutation run: removing the union, keep-when-server-lacks, the forced create, the expiry or the added field each fail them), `CKRecordCodecTests` (round trip and no null sent, an older build's update, the seeder), `SyncDeviceTests` (the catch-up counts), the random runs (`SyncRandomRun` also tags voices; `SyncConvergenceTests` checks a voice's list names only tags that exist or are noted missing), `VoiceTagGroupingTests` (since 2026-12-16: the list model's tags, counts, the seed's counts, wording with and without voices; its chip, filter and section tests, `CollapsedTagSectionsTests` and the `voicesGroupByTag` checks in `SettingsDefaultsTests` went with the code).
- iPhone UI (`VoiceTagsFlowTests`, `voiceTags` seed): `testAChipFiltersTheSavedVoices`, `testGroupToggleShowsSectionsAndTheyCollapse`, `testTheProfileAddsAndRemovesTagsWithThePicker`, each keeping screenshots.
- Run on 2026-12-11: `scripts/test-fast.sh` passed (3,871 tests in 4 shards); `make build` and `make build-mac` succeeded; on an iPhone 17 simulator (iOS 27.2) `VoiceTagsFlowTests` 3 of 3, with `VoicesFlowTests` and `VoiceDetailFlowTests` 13 of 13 beside them. The screenshots were read: the chip row, Work selected (Karan and Tom, no unnamed voices, the toggle disabled), grouped (Ideas · 1, Personal · 1, Work · 2, No tag · 1), Karan's profile with its tags line, and the picker in voice mode.
- Seen while testing, not caused here: `SyncAudioConvergenceTests` fails now and then on its coverage check "no relaunch in 3 seeds caught a transfer in flight" (seed 4, a timing count): 1 of 6 runs with the random run as it was before V11, 1 of 3 with V11's voice tag operations, and once in a full parallel run. Not fixed (it needs the audio loop's timing worked out); the next full run passed.

## Not yet done

- **The CloudKit schema**: `VoiceProfile.tagIDs` (Encrypted String (List)) is not in Development or Production; `cloudkit/schema.ckdb` gained it with the redesign's V11 fields on 2026-12-16 (`schema-v11.md` "CloudKit", which deploys them together). Before any release with V11: add it to Development, `pull-dev`, `diff-production` (it must show exactly that one field), deploy, `diff-production` again (`sync.md` "Who deploys the schema"). Until then no team-signed V11 build should run against real iCloud.
- No version bump or release notes. Both apps must ship V11 together (0.8.0 cannot open a V11 store).

## Not yet verified (as of 2026-12-11)

- The V10 → V11 upgrade has run on the committed fixture only; voice tags have synced against the fake iCloud only, never real CloudKit; what a V10 build does with the field rests on the codec test and the same reading as `schema-v5.md` and `schema-v6.md`.
- The Mac UI: no Mac UI test was written or run. Tom looked at the Voices screen with sample data on 2026-12-11; the sidebar's delete and merge wording is compiled only.
- VoiceOver and Switch Control on the chips, section headers and the profile's tags line; accessibility text sizes; Dark Mode.
- The iPhone screens were checked on an iPhone 17 simulator (iOS 27.2), not the iPhone 15 the project targets.
