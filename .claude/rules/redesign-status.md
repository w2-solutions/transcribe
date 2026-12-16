---
paths:
  - "Apps/iPhone/Sources/App/TabShell.swift"
  - "Apps/Shared/Sources/Home/**"
  - "Apps/Mac/Sources/Home/**"
  - "UITests/**/*Redesign*"
  - "design/redesign-shots/**"
---

# The redesign of 2026-12-16: where it stands

The redesign drawn on the design canvas of 2026-12-16 (Liam: "go with your recommendations"; the boards and the
lead's `contracts.md`, `tranches.md` and briefs are in the project's `redesign/` files). Branch
`claude/project-thread-s7gsb5`, not released. The feature rules are `home-timeline.md` and `home-timeline-built.md`,
`spaces.md`, `people.md`, `settings-redesign.md`, `transcript-redesign.md`, `contact-sharing.md`, the kit
`redesign-kit.md`, the data `schema-v11.md`, the names `redesign-skeleton.md`. This file says what is built, what ran
and what has not.

## What is built (release 1)

- **iPhone:** `TabShell` with Recordings, People, the record key, Search and Settings. Recordings is the home timeline
  with the space switcher, the ⋯ menu and the Now card; Search is its own tab; People and the person page replace
  Voices and the voice profile; Settings opens on "Where your recordings are".
- **Mac:** one window, `MacHomeView`: Recordings (the timeline column and the transcript pane) and People in the
  header, the record area at the foot; Settings is `MacSettingsSidebarWindow`, a window with a sidebar of panes.
- **Both:** spaces (Manage Spaces, a space's page, filing, Let Claude read), the transcript (space control, people
  chips, summary card, turns with a time column), chat, the Name sheet with Discard Voice, the dark recording screen
  and the processing card, and the new share sheet (one "They get" level, people to tick).
- **Data:** schema V11 extended, no new version (`schema-v11.md`).
- **Release 2** (built 2026-12-16 in tranche 4, never compiled before gate G4): Contacts on a person (`contact-sharing-contacts.md`), inviting by Messages or Mail (`contact-sharing-invite.md`), invite links opening the app at Accept (`contact-sharing.md` "Release 2: the link as built"; the token in the fragment). Off in Release builds (`Composition.contactsAccess`, `ContactInvitesRelease`) until release 2 ships. Before a team-signed build: Liam ticks Associated Domains on both App IDs in the Apple Developer portal; the website's invite page (w2-website #55) must be live before release 2 ships.
  The website's invite page is a draft pull request, `w2-solutions/w2-website` #55, not merged.
- **Not changed:** no version bump, no app icon or logo change, no release notes.

## The swap (2026-12-16, tranche 3)

- 3.1 made the new root the only root in every build. `-newHome`, `LaunchConfig.newHome`,
  `AppEnvironment.usesNewHome`, `AppSettings.useNewHome` and the Debug "Use new home" switches are gone.
- Deleted: the iPhone Library (with its chip bar, title menu, status capsule and record dock), Voices, the voice
  profile page, Shared with me, the old Settings root; on the Mac the sidebar, the recording list, the voice list, the
  tabbed Settings window, the always-on sidebar chip and the old record dock; #86's voice tag screens (their data
  stays and syncs). The full list is `ui-redesign.md` "Removed at the swap (2026-12-16)"; where each job went is
  `home-timeline.md` "Removed at the swap", `people.md` "At the swap", `settings-redesign.md` "Removed at the swap".
- 3.2 and 3.3 ported the iPhone and Mac UI tests to the new root (tests of deleted screens deleted); 3a dropped the
  `-newHome` argument from the tests and both schemes.
- 3b (Liam's picks): kept as removed: group by tag and collapsible tag sections, a row's tag chip as a filter, a shared
  copy's level on its row, the transcript chip's Colour menu, the voice tag screens. Restored: the transcript title's
  select-all and focus return (both apps), "shared with Sam" in a row's accessibility summary (both apps), the setup
  card in an empty home and the setup sheet from the Now card, Mac keyword excerpts. After accepting a share,
  Recordings opens at All with Show → Shared with me.

## What ran

- **G0:** the skeleton compiled. **G1:** `swift test` green on the kit (tranche 1).
- **G2** (tranches 0 to 2, before the swap): 4,431 logic tests passed; both apps built; the Mac UI tests compiled
  (`build-for-testing`); 11 iPhone screenshots in the simulator (`design/redesign-shots/G2/`: canvas seed, iPhone 17,
  light, with `-newHome`).
- **G3** (the swap, the ported UI tests and 3b; 2026-12-16): both apps and both UI test targets built; 4,441 logic
  tests passed; iPhone UI suite 253 of 258 after three rounds (`redesign-skeleton.md` "Gate G3"). The Mac UI tests
  were built, not run.
- **G3b** (tranche 3c, the wording review and docs; 2026-12-16 to 17, branch `claude/project-thread-pm566w` from
  9795436): below.

## G3b (2026-12-16 to 17; fake engine; iPhone simulator and Liam's Mac)

- **Builds:** the iPhone app (simulator), the Mac app and both UI test targets (`build-for-testing`; the Mac under
  `TRANSCRIBE_MAC_BUNDLE_ID=ai.w2solutions.transcribe.mac.redesign`, so `/Applications/Transcribe.app` was neither
  quit nor touched). Tranche 3c compiled with no change. `make test-fast`: 4,451 tests passed (twice, the second on
  the final tree).
- **iPhone UI suite** (257 tests, 3 simulator workers): 248 passed on the first run. The 9 failures, G3's 5 leftovers
  among them, all pass after the fixes below (rerun on one simulator, with `HomeRedesignTests`,
  `NowCardRedesignTests` and `RecordingRedesignTests` whole: 18 of 18). The full suite was not run again.
- **Mac UI suite** (200 tests, first run of the redesign's Mac tests): the first try timed out on nearly everything
  (`mac.home` never reached the tree; stopped and fixed). Full run: 108 passed, 92 failed. Round 2 (the 92 again):
  41 more pass. Round 3 (the 52 left): 14 more pass. So about 162 of 200 pass at their last run; 38 fail (below).
  Each round reran only what failed, with the fixes so far; no full Mac run after the fixes.

### Fixed in G3b (app)

- **Folded containers** (the root cause of most Mac failures): a `.contain` element whose only child is another
  `.contain` element folds into one with the outer id. `MacRootView` wrapped `MacHomeView` (`mac.home`) in `mac.main`;
  the People pane (`mac.people.detail`) wrapped `person.screen`; the Now card's audio intro notice was the card's only
  child (its id, label and value now sit on its heading). `AX.Mac.main` and `AX.People.macDetail` are unused.
- **Home's always-present top row** (G3's crash fix) did not grow when the Now card appeared in it (a minimised
  recording, a sync notice) or when the empty state came: `NowCardKindProbe` (outside the List) reports which parts
  show, and home gives the row a new identity when they, the empty state or the setup card change. Only the parts,
  never the state: listening turning into Keep going must not rebuild the card and close its panel.
- **macOS drops the value of a role-less element**: `macStateProbe` (`<id>.state`, Mac Debug only) on home rows, Group
  by, the empty timeline and the share sheet's level (the Mac tests read `app.macState(id)`); the turn's colour bar got
  the static-text trait; the Settings menus drawn as rows (Copy when a recording finishes, Language, Appearance, Tag
  icons) say their title and choice.
- The player shows "0:12 / 42:10" when it fits (the scrubber's priority used to leave the position alone) and never
  squeezes the speed chip to "1"; People's discard toast honours `TRANSCRIBE_TOAST_HOLD`; the row's "Is this
  Priya?" draws one hairline (the bar has its own); the discard footnote names the first row's speaker ("The recording
  keeps “Speaker 2”.", or "this voice"); the tag picker's swipe Delete… has no destructive role (as home's).
- `TRANSCRIBE_SHARING_WITHDRAW_WHEN=listed` waits 20 s (was 8).

### Fixed in G3b (tests)

- iPhone: the provenance menu's model is found by its label (an iOS menu item carries no identifier);
  `testSummaryCollapsedThenExpanded` opens the card from its header at the end (A's overview fits, so it is selectable
  text that a tap never toggles, by design).
- Mac: the shared `Wait.label` (equals, contains) also matches a menu button's `title` and the spoken label, and
  `textValue` falls back to `title` (a SwiftUI `Menu` keeps its label there); chips are `transcript.chip.<i>`
  (`MacCrossDeviceTests`, `MacRecordingTests`); the first-run test expects the full setup card in an empty library;
  the Overview's Claude is a where step; People holds toasts; the always-on heading is read by `textValue`.

### Mac UI tests still failing (38, as of round 3)

- Tags (5): `MacLibraryTests` `testTagAndTagFilter` and `MacRecordingTests.testTagWhileRecording` (`tags.sheet` never
  appears after Tags…), `testANewTagGetsAnEmojiAndRenameKeepsIt` (emoji option ids), `testChangeATagsEmojiFromTheSidebar`
  (Manage Tags lists no "Personal"), `testRenameWithMergeThenDeleteKeepsRecordings` (the tag field has no focus).
- Recording window (5): `MacRecordingSourceTests` three cases never find `recording.levelMeter`; "Record From is
  disabled while recording" fails; `MacSmokeTests.testRecordControlChevronOpensItsMenu` finds no `mac.toolbar.stop`.
- Sharing (6): `MacSharingTests` (the tag picker row's "shared" value; `share.toast` twice), `MacSharedWithMeTests`
  (`sharedTranscript.screen`, the "From Sam" row label, `mac.home.withdrawn` twice).
- Transcript (6): `MacTranscriptTests` (a click on a turn and on its time do not move the playhead; no
  `transcript.titleField` after a click on the title; Back to now's scroll view), `MacTranscriptRedesignTests` (no
  `transcript.chip.0.menu.play`), `MacSummaryTests.testSummaryExpandsWithShowMore` (a wide Mac card starts collapsed;
  the app's own snapshot shows it collapsed too, so this looks like the app: `SummaryCardLayout.startsExpanded`).
- Others: `MacAlwaysOnTests` (the menu bar item's menu never opens; the panel stays after Turn Off from another copy),
  `MacCopyTests.testRowCopyTranscript` (no toast), `MacHomeRedesignTests.testDraggingARowOntoASpaceFilesItThere`
  (the drop does not file the row), `MacModelListTests.testDragARowToTheTop`, `MacNameSpeakerTests` (no "Name…" in an
  unnamed chip's menu), `MacPeopleRedesignTests` (the discard toast; rerun only before the toast hold),
  `MacSearchTests.testSuggestionsWithTheKeyboard` (Delete in the empty field leaves the person chip),
  `MacShortcutsTests.testRecordControlIsDisabledWhileDictating`, `MacSmokeTests.testMainWindowSidebarAndTranscript`
  (the title reads "Conversation summary", not the date: the fake model titled it),
  `MacVoiceGroupsTests.testMacAudioGroupsAreMarked`, `MacVoicesTests.testSearchNarrowsTheSavedVoices`.
- Screenshots in tests fail on this Mac ("Failed to create screenshot": `MacSmokeTests.testScreenshotsForReview`,
  `MacUpdatesTests.testUpdateAvailableReminder`), as does `screencapture` from the shell: no screen capture for these
  processes, not a test fault.

### Screenshots

- iPhone (`design/redesign-shots/G3/`, iPhone 17, canvas seed): 01-home, 03-people and 08-transcript refreshed;
  13-settings-summaries and 14-person-sharing new.
- Mac (`design/redesign-shots/G3-mac/`, 13): drawn by the app itself (`TRANSCRIBE_SNAPSHOT=1`, a copy under
  `ai.w2solutions.transcribe.mac.preview`), since screen capture was refused. That hook draws scrolling content blank
  (the timeline column and People's list are empty in 01 to 03), the window's ground black behind the transcript, and
  switches off whatever their state (the iCloud pane reads "On · Up to date" with both switches drawn off).

## Not yet verified (as of 2026-12-17)

- **UI tests:** G3b ("G3b" above): every iPhone test passes at its last run, but the whole iPhone suite has not run
  again after the fixes; 38 Mac tests still fail, and no full Mac run followed the fixes.
- **On screen:** the iPhone in G2's and G3/G3b's simulator screenshots; the Mac only in the app's own snapshots
  (lists blank, no real capture). VoiceOver, Switch Control, accessibility text sizes and dark mode are unchecked on
  both.
- **Real devices:** nothing has run on a real iPhone or Mac, or with the real engine.
- **Real iCloud:** nothing of V11 has run against CloudKit; spaces, filing, Discard Voice and people joined to voices
  have synced through the fake iCloud only.
- **The CloudKit fields:** none is in Development or Production: `Folder.kind`, `Folder.spaceOrder`,
  `Folder.spaceRules`, `Recording.spaceID`, `Recording.spaceSetByHand`, `Speaker.discardedAt`,
  `SharePerson.voiceProfileID` and `VoiceProfile.tagIDs` (Tom's, `voice-tags.md`). They go in before any V11 release,
  only through `sync.md` "Who deploys the schema" (`diff-production` must show exactly these). Until then no
  team-signed V11 build runs against real iCloud.
- **Claude access** with a space turned off has never run against a real Claude client (`spaces.md`).
- The design reference artifacts named in `CLAUDE.md` predate the redesign.

## Left behind by the swap (kept on purpose, nothing shows them)

The swap deleted screens, not kit logic (tranche 3 brief). Still in the tree with no screen using them:
`AppSettings.libraryGroupByTag`, `CollapsedTagSections`, the Voices list models, `VoiceTagGrouping` and
`AppSettings.voicesGroupByTag`, `TagPicker(mode: .applyVoice(profileID:))` (nothing opens it),
`SummaryCardLayout.startsExpanded(…newHome:)` and `ProcessingCard`'s `newLayout:` (always true now). `scripts/sim.sh`
was retargeted to the new screens in tranche 3c (`--voice-tags` dropped; `ui-redesign.md` "Test hooks and screenshots"); not run since.

## Known gaps (not fixed)

- (Fixed in tranche 3c: the flag `settingsRedesign` is gone and the shared sections draw only the redesign.)
- Straight apostrophes remain beside curly ones in some footnotes (Settings → Summaries: "Apple's on-device model",
  "that's ready", "can't"; the Claude explanation's "can't", "doesn't").
- The open product questions of each feature stay in its rule file ("Open").
