---
paths:
  - "Apps/Shared/Sources/Sharing/SharedTranscript*"
  - "Apps/Shared/Sources/Sharing/SharedSummarySection.swift"
  - "Apps/Shared/Sources/Transcript/TurnRow.swift"
  - "Apps/Shared/Sources/Transcript/TranscriptPlayer.swift"
  - "Apps/Mac/Sources/App/MacCommands.swift"
  - "**/SharedTranscriptModel*"
  - "**/TurnRowContent*"
  - "**/TurnRowEquality*"
  - "UITests/**/*SharedWithMe*"
---

# Sharing UI: the shared transcript as built (M25)

The design is in `.claude/rules/sharing-ui.md` ("The shared transcript", "Read-only turns", "Player", "Withdrawn", "Mac selection"); the recipient coordinator in `sharing-recipient.md`; M22 to M24 in `sharing-ui-status.md` (split here because that file neared 38,000 characters). Built on 2026-12-05 on the branch `summaries-sharing`, tested with fakes only (the iPhone simulator UI tests; the Mac app never launched).

## Built (M25)

- Kit: `TurnRowContent` and `TurnHighlights` (moved from the app; `K/Features/TurnRowContent.swift`): every value a turn row draws, `speakerActions` included, in a synthesized `==` that the apps' `TurnRow.==` uses. `K/Features/SharedTranscriptModel.swift`: `TranscriptSpeaker(shared:)` (the sent name; a recognised one drawn as auto-labelled; else "Speaker N"; the sender's colour; no profile), `viewState`, `shownSpeakers`, `withdrawalNotice`, `removal(of:in:)`, `ChatTranscript.source(sharedCopyKey:…)`. `TranscriptChat(shared:turns:summary:provider:jobs:)` and `availability(shared:…)`: a copy's chat is built off the main actor from stored values and holds `SummaryJobs` while it prepares and answers exactly as a recording's (F1). `SharedWithMeCoordinator`: `audioState(copyKey:)`, `audioURL(copyKey:)`, `ownSummaryDeletePending(_:)`, `pendingRemovals` and `takeRemovals()`, exports removed with their copy. `SharedSummaryPresentation` takes `syncPaused`; `SharingCopy.summarySyncPaused`, `stopReceivingFrom`, and `removedAll` reworded.
- Apps: `S/Sharing/SharedTranscriptView.swift` (with `SharedExportCache`, `SharedTranscriptCommands` and `AppEnvironment.toggleSharedPlayback`), `SharedSummarySection.swift` (with `SharedSummaryBody`), `SharedTranscriptMenu.swift`; the placeholder `SharedCopyScreen` is gone (iPhone `RootView`, Mac detail). `TurnRow.speakerActions` (plain-text name, no Change speaker), `TurnActions.chip`/`changeSpeaker` optional, `TranscriptTurnList`, `PlayingTurnProbe`, `ScrollBookkeeping`, `BackToNowButton`, `ChatPresentation` and `readingColumn` made internal; `TranscriptSpeakersLine.onTap` optional (plain chips); `TranscriptPlayer.Slot` (`.recording`, `.shared`); `AudioBannerContent` split out of `AudioBanner` (in `S/Sync/SyncBanners.swift`, with `SharedAudioBanner`). `SharingPrompts` announces withdrawals and stops the player; `SharingNavigation.showWithdrawn`, `withdrawnHere`. Mac: `MacRootView.sharedTranscript` (focus, Space, the chat inspector, `macSharedCopyKey`/`macSharedCopyFocused`), the in-place withdrawn text, `MacCommands` Copy, Copy as Text, Export, Find and Play/Pause on the copy. iPhone Debug: `PlaybackStateProbe` (`player.state`) at the root, UI tests only.
- Fakes: `recipient` gains Sam's D at the audio level (the `askKaran` seed's D, shown as made a day before C, with its WAV in the `xa.`); `recipientBoth` (new `FakeSharingScenario` case).

## Settled while building (M25)

- **The own summary when its delete is held by the mass-delete pause** says "Sync with iCloud is paused, so your summary can't be made yet. Check Settings → iCloud." (slug `syncPaused`) rather than "Try again later": the lead's default (2026-12-04), for Liam to confirm. Read from `env.sync?.status == .paused(.massDelete)` beside the core's `receivedSummaryDeletePending`.
- **A whole sender's removal is worded neutrally** ("Recordings from Sam are no longer shared with you."), since the user's own leave on another device arrives as the same signal; one copy keeps "Sam stopped sharing “Weekly sync”." (and the Mac's in-place "Sam stopped sharing this recording.").
- **Removals are kept until the views take them** (`pendingRemovals`): `recentRemoval` kept only the last, and the withdrawal scenario removes Sam and Priya in one fetch. A copy that left the screen in the last 2 s still counts as on screen (the Mac's sidebar may drop the sender before the root reads the removal).
- **Eligibility is worked out off the main actor** once per copy content (the transcript is decoded); until then Summarise is not offered. ⋯ Summarise Again reads the presentation as eligible (the job itself makes nothing for a copy too short).
- **Chat on a copy** uses `providers.onDevice` and is offered only while an on-device provider is chosen; its "Open Settings" goes to the Summaries tab on the Mac, as on the user's own transcripts.
- **The summary notice id**: every notice is `sharedTranscript.summariseNote` with its slug as the value; `.summaryPending` was folded into it.
- **Space on the Mac** is `MacRootView`'s `onKeyPress(.space)` on the shared transcript, wired as the user's own transcript (not the view's own handler).
- **D's audio is about 0.8 MB**, not the 14 MB of the design's scenario: the seed's WAV, so the banner reads its real size.

## Tests (M25)

- Kit: `TurnRowEqualityTests` (new: the flag is in `==`, every drawn value counts, Change speaker only with `speakerActions` and a speaker, shared speakers, withdrawal notices); `TranscriptChatTests.aSharedCopysChatHoldsTheSummaryJobsWhileItPrepares`; `SharedSummaryPresentationTests.aDeleteHeldBySyncPausedSaysSo`; `SharingCopyTests` (the new strings); `FakeSharingScenarioTests.recipientHasSamsCopiesAndPriyas` (D, and both removals taken once), `recipientDownloadsDsAudioNowOnCellular`, `recipientBothShowsBothSummariesOfB`.
- iPhone simulator (`SharedWithMeFlowTests`, 14 of 14 on 2026-12-05): `testSummaryOnlyShowsPendingAndNoSummarise`, `testSharedTranscriptIsReadOnly`, `testSummariseMakesYourOwn` (with `TRANSCRIBE_SUMMARIES=off`), `testBothSummariesShowYoursFirst`, `testAudioDownloadNowOnCellular`, `testWithdrawnWhileOpenPopsWithNoticeAndStopsAudio` (playing, then `player.state` "stopped" after the toast; the fake's WAV under its `.m4a` name played on the simulator); the M24 cases count five cards now. The plan's `TranscriptFlowTests` does not exist; the suites that cover the refactored turn rows, speakers line, player slot and audio banner ran instead: `PlaybackFlowTests`, `AutoLabelFlowTests`, `NameSpeakerFlowTests` and `SyncSettingsFlowTests`, 34 of 34 on 2026-12-05.
- Builds: `make build-mac`, `make build`, the Mac UI test target `build-for-testing` (2026-12-05). Full `swift test` green on 2026-12-05 (`TranscribeKitTests` 2,077 tests in 204 suites; the other targets as before, one known issue).
- Mac (`MacSharedWithMeTests`, new, compiled only, never run): summary only, read-only with ⇧⌘C, Summarise, both summaries, Download Now with Space, a withdrawal.

## Not yet verified (M25)

- The Mac's shared transcript, its menus, chat inspector, Space and the in-place withdrawal text: compiled only (`MacSharedWithMeTests` waits for a run with Liam's OK).
- A real share: shared audio played after a real download (the fake's file is WAV bytes under an `.m4a` name), Apple's model making an own summary of another person's transcript, the mass-delete wording in a real pause.
- VoiceOver on the read-only chips and names, the sender's summary toggle and the shared player; accessibility text sizes.
