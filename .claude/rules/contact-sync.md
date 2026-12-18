---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Contacts/**"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Contacts.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/Schema.swift"
  - "Apps/Shared/Sources/Contacts/**"
  - "Apps/Mac/Sources/People/**"
  - "TranscribeKit/Tests/TranscribeKitTests/*Contact*"
  - "TranscribeKit/Tests/TranscribeKitTests/MigrationV12Tests.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/V11FixtureWriter.swift"
---

# Contacts on the Mac, and contact links that sync (schema V12)

Built 2026-12-18 on the branch `claude/project-thread-u9raxw` (on top of 0.12.0) at Liam's ask ("a way to assign existing voice profiles to a contact, from mac or iphone"). Plan: https://claude.ai/artifact/XRVPFDQKgRUK66fU4kGjzz. Liam chose on a decision card that a link syncs between devices (this reverses "a contact link never syncs" in `contact-sharing-contacts.md`). Compiled and tested on 2026-12-18 on `claude/project-thread-3s5zwz`. Not released; tested with fakes only.

## Decisions

- **Schema V12** adds `VoiceProfile.contactKeys: [String]?` (a lightweight V11 → V12 stage). `TranscribeSchemaV11` is frozen. Builds from before V12 (0.12.0 and earlier) cannot open a V12 store; launch a V12 Debug Mac build only with `-useFakeEngine` until a V12 release is out. Backup `Library.pre-v12-backup.store`, marker `Library.schema-v12`. Fixture `Fixtures/V11Library` (`V11FixtureWriter`: the V10 fixture opened under V11 plus Karan's local `contactIdentifier`); `MigrationV12Tests`.
- **Why fingerprints**: Apple's `CNContact.identifier` differs on every device, so the identifier stays device only and the voice syncs `contactKeys`: `ContactKeys.make` gives `e:` per email (trimmed, lowercased), `p:` per phone (last 9 digits, at least 6), `n:` for the full name (or organisation), each the first 32 hex of SHA-256 of `ai.w2solutions.transcribe.contact.v1|kind|value`. No readable detail syncs. (They are unsalted per user: someone who already knows a number could test it against a key. Accepted: the field is an encrypted CloudKit field in the user's private database.)
- **Finding a contact** (`ContactKeys.bestMatch`): needs a shared email or phone when the keys hold one (`canFind`), so two people with the same name are never mixed up; most shared keys wins, then name, then identifier. **Keeping a link** needs any shared key (`score > 0`), so editing a linked contact's number keeps the link by its name.
- **Who writes keys**: only Link (keys of the picked contact; a contact this device cannot read links with keys nil) and Unlink (`[]`). Moving a contact to another voice gives the old voice `[]`. `ContactBook.reconcile()` writes keys only once for a link with none (made before V12, by Invite, by a merge, or unreadable at the time). Reading Contacts never rewrites keys, so two devices with slightly different cards never ping-pong.
- **Reconcile** (`ContactBook.reconcile`, at launch, after every sync fetch through `SyncCoordinator.onFetchFinished`, and when Contacts or access changes): only with full or limited access, never asks. Keys `[]`: the local link goes. Keys: a local link that scores is kept; else the best free contact (not linked to another voice here) is linked here only; none: the keys are cached as unresolved (no re-read of all Contacts at each fetch until Contacts or access changes) and a local link that reads (someone else now) goes. A local link whose contact no longer reads stays.
- **Sync**: group `contact` (`contactKeys` alone), an added field (nil hashes as missing, never sent); `[]` goes as the marker `SyncSchema.noTagsMarker`; a record without the field keeps the device's value (`RemoteApplier.keptWhenServerLacks`); last writer wins. Catch-up `"profiles.v12"` refetches every voice once. A merge (`carryV11Links`) carries keys only to a survivor with no link of its own.
- **Mac UI**: `ContactsRelease.contactsOnPerson` is true on the Mac. `SystemContacts` builds on macOS with `usesSystemPicker == false` (Transcribe's own searchable list); Edit in Contacts opens `addressbook://<id>` in Contacts.app; denied access links to System Settings → Privacy → Contacts. Entitlement `com.apple.security.personal-information.addressbook` in both Mac entitlement files; Mac `NSContactsUsageDescription` (with the invite clause since 2026-12-18). `release-mac.sh`'s entitlement allowlist names the key too, or the release stops after the archive. The Mac People list shows a linked contact's company. Invites came to the Mac on 2026-12-18 (`contact-sharing.md` decision 6).

## CloudKit

- `VoiceProfile.contactKeys` (`LIST<ENCRYPTED STRING>`) is in `cloudkit/schema.ckdb`. 2026-12-18 (Liam: "ship it. add icloud field"): `import-dev --yes` into Development (`diff-dev` before showed only this field), `pull-dev` left the file unchanged, `diff-production` showed only this field; deployed to Production by Claude in Chrome (the console's diff: "Modify 1 field on VoiceProfile", `contactKeys` encryptedStringListType, 0 indexes, 0 security roles; "Changes Deployed"); `diff-production` after it: no differences.

## Tests

- Compile-and-test gate of 2026-12-18 on Liam's Mac: the suites below, every migration suite, `SyncVoiceTagTests`, `SyncDeviceTests`, `SyncSpaceFieldsTests`, `SharingSchemaTests` and `CKRecordCodecTests` pass, and both apps build in Debug. `ContactsRedesignTests` passes on the iPhone 15 simulator (9 of 9).
- `ContactKeysTests`, `ContactBookTests` (fingerprint cases), `SyncContactLinkTests` (two devices, B's Contacts under other ids), `MigrationV12Tests`, `V11FixtureWriter`, `CKRecordCodecV11Tests.aVoicesContactKeysAreAnAddedEncryptedList`, `ContactsReleaseTests`, `SchemaTests`.

## Not yet verified

- Never run on a real Mac with real Contacts (the access prompt, the sandbox entitlement, `addressbook://`), never against real CloudKit, never across a real iPhone and Mac. The Mac app is compiled only: no Mac UI test covers Contacts there, and the Mac UI tests have not run on V12.
