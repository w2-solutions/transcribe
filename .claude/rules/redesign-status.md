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

## Glass build (2026-12-19)

The glass build (branch `claude/project-thread-vx2bjo`, not released; nothing compiled or run at the time of writing) redraws these screens. What was built per workstream, what was left out, the UI tests and what is not yet verified are in `redesign-glass-status.md` (split out: this file is at its size limit). Where it differs from the sections below, it wins.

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
- **Release 2** (built 2026-12-16 in tranche 4, never compiled before gate G4): Contacts on a person (`contact-sharing-contacts.md`), inviting by Messages or Mail (`contact-sharing-invite.md`), invite links opening the app at Accept (`contact-sharing.md` "Release 2: the link as built"; the token in the fragment). Split 2026-12-17 (the product owner, on Liam's question): Contacts on a person ships in the next release on the iPhone (`ContactsOnPersonRelease`; never run with real Contacts or on a device); invites and invite links stay off in Release builds (`ContactInvitesRelease`) until release 2 ships (`contact-sharing.md` "What ships when"). Before a team-signed build: Liam ticks Associated Domains on both App IDs in the Apple Developer portal; the website's invite page (w2-website #55) must be live before release 2 ships.
  The website's invite page is a draft pull request, `w2-solutions/w2-website` #55, not merged.
- **Not changed:** no version bump, no release notes. The app icon and logo were not changed by the redesign itself; the logo changed 2026-12-17 at Liam's request (six solid bars, board Logo-Vertical; `ui-redesign-rounds.md` "The logo of 2026-12-17", render steps in `design/LOGO-RENDER.md`).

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

## G4 (2026-12-17; tranche 4 and the Mac long tail; fake engine; iPhone simulator and Liam's Mac)

Branch `claude/project-thread-g2s72o` from 659cd2f (G3b merged on tranche 4). The Mac ran under
`TRANSCRIBE_MAC_BUNDLE_ID=ai.w2solutions.transcribe.mac.redesign`; `/Applications/Transcribe.app` was neither quit nor
touched. Why G3b showed so many Mac failures (Liam asked): the redesign's Mac UI tests had never run; most of the
first 92 came from one cause (folded containers, G3b), and the 38 left were a mix of tests still expecting old screens,
the run environment (toasts read after they went, drags too fast, screen capture refused) and real app bugs, sorted below.

- **Builds:** the Mac app and its UI tests built at 659cd2f with no change. The iPhone app had two compile errors in
  tranche 4: `LanguageSettingsRow` read `settings` outside the Mac branch; `contactAccessPicker` has no `queryString:` on
  the iOS 27 SDK (dropped: Apple's limited-access picker opens with no search, so `accessQuery` is unused).
- **Logic tests:** `make test-fast` 4,512 passed. Release 2's suites alone (`swift test --filter`): 61 tests in 8 suites
  passed (`ContactRules`, `ContactBook`, `InviteLink` with its token and address suites, `InviteContactModel`,
  "Sync: invite a contact"). The link form needed no change: the apps make `…/transcribe/invite#<token>` and read the
  fragment and `?t=` (a stale `?t=` in `ShareInvitation`'s doc comment was corrected).
- **iPhone, new suites (first runs):** `ContactsRedesignTests` 7 of 8, `InviteContactTests` 3 of 3,
  `InviteLinkFlowTests` 2 of 2, after: `InviteContactTests` used the dead hook `TRANSCRIBE_INVITE_CONTACT` (the tranche 4
  merge routes a speaker's Invite… through Contacts), so they run with `TRANSCRIBE_CONTACTS=canvas-linked` and the hook
  is deleted; Invite's card showed the voice's name, not the contact's ("Karan Mehta"), from both entry points (fixed in
  `ShareSheetView.inviteContact` and `PersonView`); the fake transport's invitation now names its owner from the zone's
  `info` (Accept said "Someone").
- **iPhone, whole suite (3 workers, 267 tests):** 255 passed. The 12 failures: 5 `SettingsFlowTests` and 1
  `TagIconsFlowTests` read a settings row's choice from its label, which G3b's Mac fix moved to the value (tests fixed);
  `testSwitchDisabledOnAnIneligiblePhone` expected straight apostrophes (fixed); `TagsFlowTests.testCreateATagWithAChosenEmoji`
  failed while a lazy-grid scroll change of mine was in (reverted); 3 `AlwaysOnFlowTests` and a `PlaybackFlowTests`
  hit-test failed while the Mac run took the machine at the same time; `ContactsRedesignTests.testNameFromContactsLinksTheNewVoice`
  (below). The rerun of those after the fixes: see "G4 reruns".
- **Mac:** a rerun of the G3b failures' classes (94 tests): 60 passed, 34 failed; the 34 again with fixes: 14 more
  passed; then the **whole Mac suite once: 182 of 200** (78 min). No Mac UI run started after 4:30 AM Sydney.

### Fixed in G4 (app)

- **Summary card on a wide Mac pane starts expanded:** it decided once at the first width measured, and the pane is laid
  out narrower than its window first; now it opens expanded the first time it measures 600 or more, until the user's
  own toggle, and a narrower window still never closes it (`SummarySection.decideStart`).
- **Record key:** in the recording window the stop button's id (`recording.stopButton`) was put on the whole key and
  replaced the meter's `recording.levelMeter`; `RecordKey(buttonAccessibilityID:)` puts it on the button alone. The
  single-element key reported enabled while disabled (dictating): it now carries `.disabled`.
- **Choosing a source records:** the record control's source menu and File → Record From are toggles whose setter got
  `false` for the checked source, so choosing the current source recorded nothing; any choice records now. Record From
  is a disabled plain item while recording (`.disabled` on a `Menu` greyed only its items).
- **Search:** Delete in the empty Mac field removes the last chip (the backspace key sends U+007F, SwiftUI's `.delete`
  is U+0008; both match now).
- **Tags:** a row's Tags… opens the transcript's own picker a beat after the menu closes, as ⌘T does (opened in the same
  update the row's popover lost key status and closed); the Mac emoji page takes the focus, so Esc goes back to the
  tags instead of closing Manage Tags; a Manage Tags row has the static-text role, so its ", shared" value reaches
  macOS; the recording window's ⋯ Tags… opens its sheet a beat later.
- **The player's position** has the static-text role on the Mac, so "0:12 of 0:20" reaches VoiceOver and the tests.
- **People chips** skip rebuilds while their chips are unchanged (`.equatable()`), so a rebuild cannot close an open
  chip menu (not yet shown to fix `testAPersonsChipHasItsMenu`).
- **Curly apostrophes** in the Mac's user-visible copy: Settings → Summaries and the model list (`SummaryCopy`), the
  Claude pane and pairing alert, Updates, Shortcuts, the Mac audio and source wording (`RecordingSourceCopy`), the
  paste setup, `MacSettingsPaneContent`; kit and UI tests follow. Not converted: `DeviceCopy`, `SharingCopy`,
  `AlwaysOnCopy`, `SyncCopy` and the MCP bridge messages (straight still; shared with the iPhone and many tests).

### Fixed in G4 (tests)

- Toasts held (`TRANSCRIBE_TOAST_HOLD=8`): `MacSharingTests`, `MacCopyTests.testRowCopyTranscript`.
- `MacSmokeTests.testMainWindowSidebarAndTranscript` with summaries off (the fake model titled the recording).
- `MacSharedWithMeTests`: B's row in `recipientBoth` is titled by Sam's later summary; `openSams` scrolls a row into reach.
- `dialogTextField` looks at alerts first and never takes the tag picker's own field behind an alert.
- `MacVoicesTests`: "kar" also finds Liam by a sample quote ("Hey, Karan"); the test searches "lia".
- `MacVoiceGroupsTests`: the `voiceGroupsCalls` seed keeps one group on the iPad by design.
- `MacTranscriptTests.testBackToNowAfterScrollingAway` scrolls the pane (the turns are no AXScrollView now).

### Mac UI tests still failing (18 of 200, full run of 2026-12-17)

- Run environment (5): `MacSmokeTests.testScreenshotsForReview`, `MacUpdatesTests.testUpdateAvailableReminder` (screen
  capture refused for these processes, as in G3b); `MacHomeRedesignTests.testDraggingARowOntoASpaceFilesItThere` and
  `MacModelListTests.testDragARowToTheTop` (the synthesized drags do not drop; unproven whether by hand they do);
  `MacAlwaysOnTests.testMenuBarItemListensAndSaves` (XCUITest times out opening the status item's menu).
- Flake (1): `MacModelListTests.testRemoveAndAddBack` ("Interrupted" resolving an element; passed in the class runs).
- Test expectation (1): `MacSettingsTests.testSummariesTab` read straight apostrophes; fixed after the run, not rerun
  (the Mac build folder's Sparkle artifact lost its `Info.plist` at the end of the night; a fresh `DERIVED` builds).
- Open, likely app (11):
  - Tags: `MacLibraryTests.testTagAndTagFilter` and `MacRecordingTests.testTagWhileRecording` still never show
    `tags.sheet` after the deferred opens; `testANewTagGetsAnEmojiAndRenameKeepsIt` (option 87 of the lazy emoji grid is
    never drawn; a scroll to the chosen emoji broke the iPhone's emoji test and was reverted).
  - Chip menus: `MacNameSpeakerTests.testNameSpeakerOneAsSavedVoice`, `MacTranscriptRedesignTests.testAPersonsChipHasItsMenu`
    (a click on a people chip shows no item; the share and ⋯ menus beside them work).
  - `MacTranscriptTests.testSpacePlaysRightAfterRenaming`: a click on `transcript.title` never shows `transcript.titleField`.
  - `MacCopyTests.testRowCopyTranscript`: no copy toast on the main window (held 8 s; `MacRootView.copyFeedbackToast()`).
  - `MacAlwaysOnTests.testOtherCopyFootnote`: Esc does not close the Now card's always-on popover.
  - `MacSharedWithMeTests` (3): D ("From Sam, Mon 16 Nov") never opens from its row, so the withdrawal notices never show.
- Passing now that failed in G3b: the recording window (4), Record From, the record control's menu, the Summary card,
  sharing (3 of 3 `MacSharingTests`), shared summaries, the search keyboard, People, Voices, voice groups, shortcuts,
  Manage Tags' emoji and rename-merge, the turn click, the time click and Back to now.

### G4 reruns

- **iPhone**, the failing classes again after the fixes (2 workers, nothing else running): 31 of 37 passed. Still
  failing: `SettingsFlowTests.testRootRows` (one more label-to-value read, fixed after the run, not rerun); three
  `AlwaysOnFlowTests` (`testPanelSavesTheLastFiveMinutes`, `testPanelSavesATypedNumberOfMinutes`: no
  `alwaysOn.panel.close` after a save in the panel; `testKeepGoingSavesWhenTurnedOffAndDeleteRemovesIt`: no
  `alwaysOn.panel.keepGoing`), so the panel's sheet looks changed under them (open, likely app: they passed at G3b,
  before tranche 4); `PlaybackFlowTests.testFollowsPlaybackAndBackToNowReturnsToThePlayingTurn` (turn 4 has no hit
  point; passed at G3b); `ContactsRedesignTests.testNameFromContactsLinksTheNewVoice` (`contact-sharing-contacts.md`).
- **Logic tests** on the final tree: `make test-fast` 4,512 passed (after three kit test strings that the apostrophe
  pass had turned the wrong way were set back).
- **T5 iPhone (blind fixes, not yet run;** written without a compiler, on the branch `rd/t5-phone`):
  - `AlwaysOnFlowTests` (3): the panel's sheet hung on the Now card, inside home's List row, whose identity has
    included the empty state since G3b's 856f0c3 (after G3b's first full run, so they never passed with it). A save
    from the panel adds the first row (and Delete takes it away), the row is rebuilt, the sheet closes and the card's
    `onDisappear` cleared the flag. Home now presents the sheet itself (`HomeSheets`, outside the List); the card's
    iPhone branch presents nothing; the flag clears when always-on turns off. The Mac popover is unchanged.
  - `PlaybackFlowTests.testFollowsPlaybackAndBackToNowReturnsToThePlayingTurn`: no app cause found. The test now runs
    with summaries off (the fake model's summary card arriving in the header moves the turns) and taps the chosen turn
    only once its frame has held still for half a second, with the player's top read each time.
  - `ContactsRedesignTests.testNameFromContactsLinksTheNewVoice`: the only failing pick starts from an empty Name
    sheet, whose delayed first focus (350 ms) could fire after From Contacts…, raising the keyboard and the focus
    behind the contact list. That focus no longer fires once From Contacts… was pressed; with the keyboard up the list
    opens 350 ms after the field lets go; the picker modifier sits on the form, not the field's row. Likely, unproven.
  - `SettingsFlowTests.testRootRows`: checked against the app; every choice is read from the value. No change.

### T5 (blind fixes, not yet run)

Read from the code only (no toolchain here); none has run. Branch `rd/t5-mac`.

- **Tags… and Copy Transcript from a menu (3 tests):** the Mac helpers `contextMenu(on:choose:)` and `chooseMenuItem`
  took `menuItems[title].firstMatch`, and the menu bar's closed menus keep their items in the tree: File → Tags… and
  Edit → Copy Transcript share those titles (the only context-menu titles tests use that do), so the tests clicked the
  menu bar's item (disabled with nothing selected, or acting on another recording). `openMenuItem(matching:)` leaves
  out the menu bar's matches (by frame) and prefers a hittable item. Covers `testTagAndTagFilter`,
  `testTagWhileRecording` and `testRowCopyTranscript`; G4's deferred opens are kept. Fairly confident.
- **Emoji option 87:** `testANewTagGetsAnEmojiAndRenameKeepsIt` scrolls the picker until the option is drawn (test only).
- **People chip menus:** cause not found. On the Mac the chips are a plain row while they fit (`ViewThatFits`), the
  flow only when they wrap, keeping the menus out of the custom `FlowLayout` (the one thing they share with no menu
  that works). A guess; low confidence.
- **`testSpacePlaysRightAfterRenaming`:** runs with automatic summaries off, as its passing sibling
  `testOneClickRenamesTheTitleInPlace` does (the only difference between them; the fake model titles B as the title is
  clicked). An app race with the arriving title is not ruled out. Medium confidence.
- **Esc on the Now card's always-on popover:** the Mac popover wraps the panel in `MacAlwaysOnPopover` (focusable,
  focused on appearing, `onExitCommand` dismisses); with every control disabled nothing in the popover took the focus,
  so Esc went to the main window. `AlwaysOnPanel` itself is unchanged. Medium confidence.
- **Sam's D never opening (3 tests):** `openSams` scrolls until the title is clear of the record control too:
  `isHittable` alone let the last row's title be clicked under the record area that floats over the column's foot.
  Test only; medium confidence (the seed and the open path read right).

## G5 part 1 (2026-12-17; T4b, T5 and the dead-code removal; fake engine; iPhone simulator only, no Mac UI tests)

Branch `claude/project-thread-g0ryv5` from 35337a0, in a fresh DerivedData folder. The Mac built under
`TRANSCRIBE_MAC_BUNDLE_ID=ai.w2solutions.transcribe.mac.redesign`; no Mac app was launched and no Mac UI test ran.

- **Builds:** the iPhone app, the Mac app and both UI test targets (`build-for-testing`) built at 35337a0 with no
  change: T4b's restyled Settings panes, the sender colours, T5's blind fixes and the dead-code removal all compiled
  first time.
- **Logic tests:** `make test-fast` 4,496 passed (16 fewer than G4's 4,512: tests of the removed code went with it).
  `swift test` on the final tree: every run passed, 4,496 tests (3,023 in `TranscribeKitTests`), with the one known issue.
- **iPhone, the seven classes** (`AlwaysOnFlowTests`, `NowCardRedesignTests`, `HomeRedesignTests`,
  `PlaybackFlowTests`, `ContactsRedesignTests`, `NameSpeakerRedesignTests`, `SettingsFlowTests`; 2 workers): 56 of 57
  on the first run. **T5's iPhone fixes work:** the three `AlwaysOnFlowTests` (the panel's sheet presented by home)
  and `PlaybackFlowTests.testFollowsPlaybackAndBackToNowReturnsToThePlayingTurn` pass, and so does
  `SettingsFlowTests.testRootRows`.
- **`ContactsRedesignTests.testNameFromContactsLinksTheNewVoice`, diagnosed (a test fault, not the app):** in the
  unfiltered list (an empty Name sheet searches nothing) row 3, Karanjit Dhillon, sits at the medium detent just above
  the list's floating Search bar, and XCUITest's tap at the row's centre landed on the bar, so nothing was picked. The
  passing pick test (`…SearchesTheNameAndCancel…`) taps row 0 of a filtered list. Fix: the test swipes the list up to
  its full height before the tap; it then passes alone and in the suite. Ruled out on the way, each by a run: the
  keyboard (a wait for its did-hide notification before the list opens changed nothing; reverted) and the Name sheet's
  first focus (switched off for one run: still failed). T5's change to that focus (it no longer fires once From
  Contacts… was pressed) stays; it was not the cause. Seen in the screen recordings and not explained: while the
  contact list is up, the Name sheet does not show behind it (the People screen does), yet the sheet is still there
  after the list closes (the Cancel test reads its field). How iOS 27 draws a sheet over a sheet is the likely reason;
  not looked into further.
- **iPhone, whole suite once (3 workers, 271 tests): 271 passed, none failed.**
- **Screenshots** (`design/redesign-shots/G5/`, iPhone 15 simulator, canvas seed on the boards' day with
  `TRANSCRIBE_SHARING=canvas`): `01-settings-always-on` (T4b's restyled page, always-on off) and
  `02-home-shared-row` (home under All: Sam's "Quote for the deck" with "From Sam" and its disc in Sam's colour).
- **Not covered by G5 part 1:** every Mac UI test, so T5's Mac fixes (menu items chosen outside the menu bar, the
  emoji scroll, the chip row, `testSpacePlaysRightAfterRenaming`, Esc on the always-on popover, `openSams`) and the
  restyled Mac Settings panes (Always-on, Shortcuts, Dictation, About/Updates) have compiled but not run.

## G5 part 2 (2026-12-17; the Mac UI tests; fake engine; Liam's Mac, Liam away)

Branch `claude/project-thread-emqif6` from e2e7d6f, fresh DerivedData, under
`TRANSCRIBE_MAC_BUNDLE_ID=ai.w2solutions.transcribe.mac.redesign`; `/Applications/Transcribe.app` was neither quit nor
touched. One Mac run at a time; the iPhone classes ran after the Mac runs ended.

- **Builds:** the Mac app and its UI tests built at e2e7d6f with no change.
- **Round 1** (the 18 G4 failures and the classes T5 or the Settings restyle touched, 98 tests): 75 passed. 16 failed at
  launch ("Failed to activate application … Running Background", the first three classes only; the screen was
  unlocked, later classes ran), rerun: `MacAlwaysOnTests` and `MacCopyTests` 14 of 15. **T5's Mac fixes work**:
  the menu helper (`testTagAndTagFilter`, `testTagWhileRecording`, `testRowCopyTranscript`), Sam's D (all
  `MacSharedWithMeTests`), rename then Space, Esc on the always-on popover (`testOtherCopyFootnote`), the emoji scroll
  (`testANewTagGetsAnEmojiAndRenameKeepsIt`), and every Settings class (`MacSettingsTests`, `MacSettingsRedesignTests`,
  `MacShortcutsTests` but one, `MacUpdatesTests`; screen capture worked this time, so `testUpdateAvailableReminder` and
  `testScreenshotsForReview` pass). Not fixed by T5: the people chip menus.
- **Fixed in G5 part 2:**
  - App: **people chip menus** (`TranscriptChipPill`, shared). The menu opened on a click (seen in the screen
    recording), but its items never reached XCUITest: the `Menu` label's children each became an AXMenuButton with the
    chip's id (the name and the checkmark). The pill is now one accessibility element (`children: .ignore`; the chip's
    label still says "recognised automatically"). `testNameSpeakerOneAsSavedVoice` and `testAPersonsChipHasItsMenu`
    pass; T5's `ViewThatFits` row was not the cause and stays.
  - Tests: `MacModelListTests.testRemoveAndAddBack` reads the curly apostrophe; `MacShortcutsTests.testRecordControlIsDisabledWhileDictating`
    reads the kept outcome (`dictation.lastOutcome`) instead of the 1 s "Cancelled" HUD, as its sibling does.
  - Round 2 (the chip classes and the reruns, 23 tests): 22 passed, then the shortcuts fix.
- **My mistake in round 1:** an `osascript` call to System Events (to read the front app) made macOS show an
  Automation prompt over the app for a minute or two; `testAskRowDismissHidesItForThisRecording` failed under it and
  passed in round 2. Never script System Events on this Mac during a UI run. The prompt was not answered; it went when
  the call timed out.
- **Whole Mac suite once: 196 of 200** (77 min; G4: 182). Failing: the three run-environment ones G4 listed
  (`testMenuBarItemListensAndSaves`, the status item's menu never opens under XCUITest; the two synthesized drags,
  `testDraggingARowOntoASpaceFilesItThere` and `testDragARowToTheTop`) and one flake,
  `testSimulatedMeetingShortcutInFrontExplainsMacAudioFirst` (no explainer sheet in the long run; passed in round 1
  and twice alone after). `testRemoveAndAddBack` passed (G4's flake).
- **Screenshots** (`design/redesign-shots/G5-mac/`): Always-on, Shortcuts, Dictation and About, real screen captures
  from `testScreenshotsForReview` in the whole-suite run (light). Always-on's footnote still has straight apostrophes
  (`AlwaysOnCopy`, shared and left straight in G4).
- **iPhone after the shared chip change** (after the Mac runs; 2 workers, iPhone 15 simulator, fresh DerivedData): the
  seven classes that read people chips, `AutoLabelFlowTests`, `ChatFlowTests`, `NameSpeakerFlowTests`,
  `NameSpeakerRedesignTests`, `SmokeTests`, `TranscriptRedesignTests` and `VoicesFlowTests`: 44 of 44 passed.
- Left on the Mac: the `.redesign` copy stays registered and its container (fake data) stays; `lsregister -u` and
  deleting `~/Library/Containers/ai.w2solutions.transcribe.mac.redesign` clean them up.

## Performance (2026-12-17; branch `rd/f-perf`; read from the code, never compiled or measured)

Liam on 0.10.0 (iPhone): opening Settings, People and the other tabs lagged. Causes found and fixed:

- **`TabShell` remade two tabs per switch and kept the rest drawing.** `HiddenUnless` put `hidden()` in the other
  branch of an `if`, so each switch made the tab left again as a hidden copy besides the tab chosen, and every hidden
  copy redrew on every save. 4823c15 made only the chosen tab; F2 (`redesign-gate-f1.md` "F2") keeps each tab once
  made, in a system `TabView` with its bar hidden.
- **People worked out everything on every draw** (`PeopleData`): every finished recording's speakers (one store read
  per recording, faulted one at a time), each voice's samples and recording count (`VoiceProfile.recordingCount` walks
  the voice's speakers and their recordings), its bars, a contact read. Now `PeopleLibrary` holds the library part in a
  `LibraryViewCache` (`Apps/Shared/Sources/App/LibraryViewCache.swift`), made again only when the library saves
  (`onLibrarySave`, `ModelContext.didSave` of the store's context), the queries' counts, the spaces or Contacts change;
  counts come from one pass (`PeopleListModel.recordingCounts(in:)`); the queries prefetch speakers and samples. The
  sharing lists are still read on each draw (their coordinators cache).
- **A person's page grouped the samples on every draw** (`VoiceSampleGroups.build` compares every sample's vector and
  checks each clip's file), so every keystroke in the name field, toast or playback change did it again; the
  appearances were worked out twice. Now `PersonPageData` keeps both per save; audio sync's revision is in its key only
  while a sample's audio is not on the device.
- `PeopleScreen.day` made two `DateFormatter`s per unnamed row per draw: now one per locale, calendar, zone and format.
- `ModelManager.refresh()` (every Settings visit) wrote an equal status, which redrew every view reading it.

Found, not fixed here (other owners' files): Search's `SearchTabContext` is rebuilt on every draw (every chip toggle,
keyword and `@Query` update) and walks every voice's speakers (`LibraryQuery.recordingIDs(namedFor:)`), every
recording for months and tag counts (since memoised, `search-tab.md`). Home's timeline on every draw and the root's
`GoneModelObserver` fetching every recording, voice and tag after each save were fixed on `rd/g-scroll`
(`home-scroll.md`). Not checked on a device: whether `relationshipKeyPathsForPrefetching` is honoured
through `@Query`, and how long each screen takes now (Instruments' SwiftUI template on an iPhone 15 is the check).

## F1 (2026-12-17; the 0.10.0 follow-ups)

Logo, relative date headings, Search's filter line and the tab speed changes built and ran on branch
`claude/project-thread-7exiu1`: both apps compiled first time (one kit test needed a compile fix), 196 filtered logic tests and 88 of 88 iPhone UI tests
(13 classes) passed, no Mac UI test ran. The lag check, its profile and what is left are in `redesign-gate-f1.md`, with
F2 (tabs kept alive in a `TabView`; written without a compiler, not yet built or run).

## G6 (2026-12-17; release 2 with invites; iPhone simulator only)

Both apps built, the affected logic suites and 143 of 143 iPhone UI tests in 16 classes passed after three kit test
fixes; Associated Domains ticked on the iPhone App ID. Details, screenshots and what was not covered:
`redesign-gate-g6.md`.

## Not yet verified (as of 2026-12-17)

- **UI tests:** iPhone: the whole suite 271 of 271 at G5 (2026-12-17). Mac: the whole suite 196 of 200 at G5 part 2
  (2026-12-17); the three run-environment failures and one flake are listed there.
- **On screen:** the iPhone in G2's and G3/G3b's simulator screenshots; the Mac only in the app's own snapshots
  (lists blank, no real capture). VoiceOver, Switch Control, accessibility text sizes and dark mode are unchecked on
  both.
- **Real devices:** nothing has run on a real iPhone or Mac, or with the real engine.
- **Real iCloud:** nothing of V11 has run against CloudKit; spaces, filing, Discard Voice and people joined to voices
  have synced through the fake iCloud only.
- **The CloudKit fields:** in Development and Production since 2026-12-17 (deployed for 0.10.0, `schema-v11.md`
  "CloudKit"): `Folder.kind`, `Folder.spaceOrder`, `Folder.spaceRules`, `Recording.spaceID`,
  `Recording.spaceSetByHand`, `Speaker.discardedAt`, `SharePerson.voiceProfileID` and `VoiceProfile.tagIDs` (Tom's,
  `voice-tags.md`). `diff-production` said "no differences" after the deploy.
- **Claude access** with a space turned off has never run against a real Claude client (`spaces.md`).
- The design reference artifacts named in `CLAUDE.md` predate the redesign.

## Left behind by the swap (kept on purpose, nothing shows them)

The swap deleted screens, not kit logic (tranche 3 brief). Still in the tree with no screen using them:
`TagPicker(mode: .applyVoice(profileID:))` (nothing opens it), `AppSettings.unnamedVoicesExpanded`,
`SummaryCardLayout.startsExpanded(…newHome:)` and `ProcessingCard`'s `newLayout:` (always true now). Removed as dead
on 2026-12-16 (T5 cleanup): `AppSettings.libraryGroupByTag` and `voicesGroupByTag`, `CollapsedTagSections` (with
`AppEnvironment.collapsedTagSections` and `collapsedVoiceTagSections`), `VoiceTagGrouping`'s chips, filter and sections
and the Voices-screen strings of `VoiceTagCopy` (`VoiceTagGrouping.counts` and `VoiceTagCopy.count` stay: the tag
picker uses them), `LibraryStatus` and `LibraryStatusSlot`, `ModelListPresentation.moveTarget`, and the iPhone rows of
`SummariesSettingsSection` (`SummariesPageRows`, `AX.Summaries.model`; that section is the Mac's only). Their old
`UserDefaults` keys (`settings.libraryGroupByTag`, `settings.voicesGroupByTag`, `library.collapsedTagSections`,
`voices.collapsedTagSections`) stay on devices, unread. `VoicesListModel` is not dead: People reads it. `scripts/sim.sh`
was retargeted to the new screens in tranche 3c (`--voice-tags` dropped; `ui-redesign.md` "Test hooks and screenshots"); not run since.

## Known gaps (not fixed)

- (Fixed in tranche 3c: the flag `settingsRedesign` is gone and the shared sections draw only the redesign.)
- Straight apostrophes remain in `DeviceCopy`, `SharingCopy`, `AlwaysOnCopy` and `SyncCopy` (the Mac's Summaries,
  Claude, Updates, Shortcuts and source wording became curly in G4).
- The open product questions of each feature stay in its rule file ("Open").
