---
paths:
  - "Apps/Shared/Sources/Sharing/**"
  - "Apps/Mac/Sources/Settings/MacSettingsWindow.swift"
  - "Apps/Mac/Sources/Settings/MacSettingsNavigator.swift"
  - "**/SharingIndex*"
  - "**/SharedListModel*"
  - "**/SharedSummaryPresentation*"
  - "**/SharedAudioState*"
  - "**/SharedCopyText*"
  - "**/SharingCopy*"
  - "**/FakeCloud+SharingScenarios*"
  - "**/FakeSharingScenario*"
  - "UITests/**/*Shar*"
---

# Sharing UI: what is built, its tests, and what is not yet verified

The interface's design is in `.claude/rules/sharing-ui.md`; the core in `sharing.md`, `sharing-status.md` and `sharing-recipient.md`. This file records each UI milestone's build (M22 to M25), its tests and its open points. Made on 2026-12-04 (M22), so `sharing-ui.md` keeps the design only.

## Built (M22, 2026-12-04; fakes only, iPhone simulator UI tests run, Mac never launched)

- Kit (`K/Features/`): `SharingCopy+UI.swift` (`SharingCopy`, every string of `sharing-ui.md` "Wording", per platform where it names the device or its network), `SharingIndex.swift` (`SharingIndex` over plain snapshots with `read(_ LibraryStore)`, `make`, `badges`, `tagBadges`, `personSummaries`, `peopleSharedWith`, `targets(personID:)`, `affectedBy(untagging:from:)`, `affectedBy(deleting:)`, `affectedBy(deletingTag:)`, `affectedBy(merging:into:)`; `ShareBadge` with `direct` and `via`, `ShareLoss`, `SharePersonSummary`, `SharePersonStatus.make`), `SharedListModel.swift` (`items`, `entrySummary`, `preview`; `SharedItem`, `SharedSenderItem`, `SharedSection`), `SharedSummaryPresentation.swift`, `SharedAudioState.swift` (with `DeviceCopy.sharedAudioBanner`), `SharedCopyText.swift` (`copy`, `copyTurn`, `export`, `exportID(copyKey:)`, `removeExports`). `DeviceCopy` gained `sharingPeople` (counted only while sync is on or the iCloud copy is kept) and `receivesShares`, with the privacy sentences of `sharing-ui.md`.
- `ShareOwnerCoordinator` gained what the views need, since the library store's sharing API is not part of `LibraryStoring` (the app's `env.store`): `peopleSharedWithCount` (recounted at init, after local changes of people, rules, recordings or tags, after a settled round and after the owner's own actions; `refreshShareCounts()`), `personStatus(personID:)`, `isQuotaPaused(personID:)`, `index()`, `people()`, `person(_:)`, `defaultSenderName()` (the name of the voice marked as the user), `createPerson`, `setSenderName`, `setShare`. `ShareAcceptError` is `CaseIterable`.
- `LaunchConfig`: `SettingsPage.sharing`, `TRANSCRIBE_SHARING` (`FakeSharingScenario`: `owner`, `ownerSyncOff`, `ownerQuota`, `recipient`), `TRANSCRIBE_SHARE_INVITE` (`FakeShareInvite`; parsed now, put in the inbox by M24, which builds the inbox), `TRANSCRIBE_SHARING_WITHDRAW` (1 to 600 s); all read only with the fake engine or `-uiTesting`.
- `F/FakeCloud+SharingScenarios.swift`: `FakeCloud.sharingScenario(_:clock:)` → `FakeSharingSetup` (its own `FakeSyncSetup` on a cloud built with the share zones in place, `FakeShareTransport`, `FakeInviteDesk`, `prepare(sharingStore:)`, `withdraw()`). `owner`: Sam (`samPersonID`, account `sam-account`) accepted, Alex (`alexPersonID`, `alex-account`) invited and pending, the people and rules written into the store before the seed; the owner's first pass writes the copies. `ownerSyncOff` starts with sync off; `ownerQuota` gives the cloud a quota of one byte. `recipient`: Sam's zone (`Share-<recipientPersonID>`) holds `info` and A's `xr.` at the transcript level with Sam's summary, projected by `ShareProjector` from Sam's own seeded library; the sender row is written into `Sharing.store` first, so the launch fetch runs with sync off. `FakeCloud`'s scenario init takes a `FakeSharingState`.
- Apps: `Composition` builds the sharing scenario instead of the sync scenario when `TRANSCRIBE_SHARING` is set (fake-engine and UI-test runs; no other test run has a share transport, so no other UI test sees sharing), prepares the sender rows, hands the desk to `FakeInvitePresenter.shared`, and runs the withdrawal timer.
- `S/Sharing/`: `SharingSettingsSection.swift` (the page, the person rows, Shared with me with Stop Receiving…, the footnotes; and `SharePersonDetailView`: "Your name as Sam sees it", the status and its line, Invite / Send Invite Again / Manage Invitation…, Copy Invite Link with "Link copied", the rules as level menus (tags first, then recordings, newest first; a higher level at once, a lower one or Not shared asks), Stop Sharing with Sam… then back), `AddPersonForm.swift` (Create opens the new person's detail, whose invite starts by itself: `SharingNavigation.inviteOnOpen`), `ShareInvite.swift` (`ShareInvitePresenting`, `SystemInvitePresenter` over `CloudSharingPresenter`, the DEBUG `FakeInvitePresenter` and its sheet), `SharingPrompts.swift` (held removals, one person at a time; `.sharingPrompts()` on both roots).
- Settings: the iPhone root's Sharing row under iCloud (value "None", "1 person", "Receiving from Sam"; shown only when a share transport exists) and page; the Mac's Sharing tab after iCloud (`person.2`) with its own `NavigationStack`, `MacSettingsNavigator.sharePerson`, `absorb` in the Settings window and the main window. `Route.sharePerson(UUID)` (the iPhone push; the Mac's main window turns it into the Settings tab).
- `MacSmokeTests.testScreenshotsForReview` launches with `TRANSCRIBE_SUMMARIES=off` (compiled only).

## Settled while building (M22)

- **`Route.sharePerson` comes in M22**, not M24 as the plan listed: the person detail is M22's and the iPhone pushes it through the router. M24 adds `.sharedWithMe` and `.sharedRecording`.
- **Sharing exists in the UI only with a share transport**: the iPhone row and the Mac tab show when the owner's or the recipient's coordinator exists. Every real build has one; a fake or UI-test run only with `TRANSCRIBE_SHARING`.
- **The person rows' status** is `SharePersonStatus.make`: sync off or a share changed outside Transcribe → "Paused"; no zone, no share or no participant → "Not invited"; anyone accepted → "Accepted"; else "Invited". The row's subtitle is the count of ready recordings the person gets (through any rule) and the tags shared with them; with neither, "Nothing shared yet" (a new string).
- **An unread account** (offline at launch, or iCloud still starting, with nothing cached: `SharedWithMeCoordinator.signedOut`) shows "Checking iCloud… Sharing carries on once iCloud is ready." on the Sharing page (`SharingCopy.accountNotReady`, a new string), never "Signed out". The recipient lists' "Signed out of iCloud…" (M24) must make the same distinction if the coordinator ever can.
- **Invite failures**: `prepareInvite` failing reads `inviteFailed`; the presenter returning `.failed` reads `inviteOnIPhone` on the Mac, `inviteFailed` on the iPhone.
- **Held removals** use the one-recording title when exactly one is held and its recording is here, else the count; both with "It was untagged, deleted or merged on another device." `.sharingPrompts()` is attached to both roots now (M24 adds the accept sheet to it).
- **`ownerSending` and `recipientBoth`** (`sharing-ui.md` "Scenarios") are left to the milestones whose screens read them (M23, M25).

## Tests (M22)

- Kit: `SharingIndexTests` (`agreesWithEffectiveSharesAcrossRandomRules`, 12 seeds with duplicates, tags changed and a recording not ready; `theViaListAndTheDirectLevel`; `aRecordingThatIsNotReadyHasNoBadge`; `affectedByUntagDeleteAndMerge`; `personStatus`), `SharedListModelTests`, `SharedAudioStateTests` (per platform, never "sync"), `SharedCopyTextTests` (names, the export folder removed with the copy), `SharedSummaryPresentationTests` (`summariseWorksWithAutomaticSummariesOff` on a real recipient fixture with the switch off: offered, made, then Summarise Again; `noSummariseWhileItsDeleteIsPending`; `noSummariseWithARemoteProvider`; every gate), `SharingCopyTests` (every string, singular and plural, both platforms, no "end-to-end"), `FakeSharingScenarioTests` (each scenario in an `AppEnvironment` wired as a UI-test run: statuses, the first pass's copies, the desk's invite and accept, sync off paused with Stop Sharing deleting the zone, the quota pause, the recipient's sender, copy and summary, and the withdrawal), `DeviceCopyTests.privacyWithSharingPeopleAndReceivedShares`, `LaunchRouteTests.settingsSharingOpensTheSharingPage`, `LaunchConfigTests.sharingHooks`.
- iPhone simulator (`SharingFlowTests`, 3 of 3 on 2026-12-04): `testAddPersonInviteAndAccept`, `testStopSharingWithAPersonWording`, `testSharingNeedsSyncOn`.
- Builds: `make build-mac`, `make build`, the Mac UI test target `build-for-testing`.
- Full `swift test` green on 2026-12-05 (`TranscribeKitTests` 2,038 tests in 202 suites; the other targets as before, one known issue).

## Not yet verified (M22)

- The Mac Sharing tab, its `NavigationStack` inside a `TabView` pane at 600 × 560 (nine tabs now: whether the toolbar overflows), the person detail pushed there, and `absorb` from the main window: compiled only; the Mac app was never launched.
- The real invitation: `SystemInvitePresenter` finds the key window's root view controller on the iPhone and gives the Mac no anchor (`NSSharingService` then uses a window of its own); neither has been shown.
- VoiceOver on the person rows (a combined button with an explicit value) and on the level menus; accessibility text sizes.
- The privacy count (`peopleSharedWithCount`) after another device adds a person or a rule: recounted at the next settled round, not checked in an app.
