---
paths:
  - "UITests/**/*Glass*"
  - "UITests/**/NamingCoach*"
  - "UITests/Mac/MacTestHelpers.swift"
  - "Apps/Mac/Sources/Home/MacTopBar.swift"
  - "Apps/Mac/Sources/Home/MacFirstLaunchPane.swift"
---

# Glass build (2026-12-19): where it stands

Split out of `redesign-status.md` on 2026-12-19 (that file was at its size limit). The glass build redraws the redesign of 2026-12-16 from the boards in `/mnt/project-files/glass-build/` (Liam's go-ahead of 2026-12-19; decisions in `decisions.md` there, names in `contracts.md`). Branch `claude/project-thread-vx2bjo`, **not released**. It was written by twelve workstreams with no Swift toolchain; gate G1 (next section) was its first compile and test run. Where the other glass rule files say "never compiled, never run", this file is the current state. No store schema, CloudKit, sync, speech, threshold, signing, entitlement or version change; new remembered choices are device-local settings.

## Gate G1 (2026-12-19, branch `claude/project-thread-837in0`; Xcode 27.0)

- **Builds**: the package with its tests, the Mac app (Debug, no team), the iPhone simulator app, and both UI test bundles compile. App code needed one fix: `import TranscribeMCPHost` in `MacFirstLaunchPane`. No behaviour changed and nothing was dropped.
- **Logic** (affected suites only, not the full run): 253 of 253.
- **iPhone simulator UI**: the eight classes below, 52 tests. 50 passed in the first run; `ModelListFlowTests.testInstructionsResetAndSave` had the old path (Models is now a level deeper) and passes after a test fix; `testDragARowToTheTop` failed once with four clones running and passed unchanged on one simulator.
- **Screenshots** (fake engine): `design/glass-shots/G1/`.
- **Seen, left for a design decision**: on the Name sheet's first detent (540 pt) the keyboard covers the lower half of "Not now / More options", and the subtitle sits right under the grabber; in the People filter "Shared With You" is drawn smaller than the other two.
- **Not run**: any Mac UI test or Mac launch, so nothing of the Mac app has been seen. Selection against double-click-to-play in `TurnRow` compiles with both; whether they work together is not known.

## Polish round (2026-12-19, branch `claude/project-thread-837in0`; not shipped, on hold for Liam's review)

- **Dead clicks, fixed**. The transcript's scroll view reached up under the Mac toolbar strip and took the clicks on Share, Copy, ⋯ and the inspector toggle (clipping stops drawing, not clicks): the strip is `.zIndex(1)` over the pane (`MacTranscriptPaneLayout`), as the top bar is (`MacHomeView`). The toggle also disabled itself once the inspector was closed: `inspectorFits` now asks whether there is room, open or not. Hide and Show Sidebar remove their own button, which lost the next click: they change the setting in a `Task`, after the click. Keep all three. `MacGlassShellTests.testTheTranscriptToolbarAnswersClicks` and `testTheSidebarHidesAndShows` cover them.
- **Record key** (Liam: "i liked the record button when it was the main logo icon"): the top bar has the logo `RecordKey` at `.toolbar` (44 pt, `window.scaled(by: 0.6875)`) instead of the red capsule, with the Record From chevron (also the key's right-click). While recording the same key is red with the live meter, the time beside it; its label is "Stop recording". The first-launch pane has the key too (`.compact`). `RecordCapsule` stays in the kit, unused by the apps.
- **New Space** is the spaces list's last row, as board Main draws it; Manage Spaces… is on the heading's ⋯ (under the pointer) and right-click. Ids unchanged.
- **A picked contact needs no typed name**: `contact-sharing-new.md`.
- **Alignment pass**, screen by screen (four areas, then sheets), with every before and after picture read. What is now shared: the list columns' insets (`MacHomeMetrics.listEdgeInset` 8, `listTextInset` 20, People too), Library and Today on one line, the spaces' names on the Library labels' edge, the inspector's 12 pt inset, Settings' page inset and 28 pt pills, one Mac sheet style (`sheetChrome` in `SpacesCommon.swift`: title at the cards' edge, pills at the bottom right). Small windows (700 × 520): the search prompt is "Search", the recording pill keeps the dot and the time, People's list is at least 312 pt.
- **Pictures**: `design/glass-shots/G3/` (fake engine; light, with `80`, `81`, `24`, `31` and `32` dark).
- **The full Mac UI suite was stopped at Liam's request** on 2026-12-19, in `MacSharingTests`, on the build before this round: 19 of 30 classes complete, 122 tests passed, 17 failed. Never run on the glass build: the rest of `MacSharingTests`, `MacShortcutsTests`, `MacSmokeTests`, `MacSummaryTests`, `MacSyncTests`, `MacTranscriptTests`, `MacTranscriptRedesignTests`, `MacUpdatesTests`, `MacVoiceGroupsTests`, `MacVoicesTests`.
- **Run for this round**: both apps build; kit tests of the changed suites 85 of 85; Mac `MacGlassShellTests` 6 of 6, `MacCallPromptRedesignTests` 4 of 4, `MacSharingTests` 4 of 4 (two steps now open the Info tab), `MacHomeRedesignTests` 8 of 9 (`testDraggingARowOntoASpaceFilesItThere` fails, as it did before this round); iPhone `ContactsRedesignTests` and `InviteContactTests` 12 of 12. `UITestApp.launch` now always opens a 1280 × 820 Mac window: the remembered size of an earlier run hid the sidebar. `MacNameSpeakerTests`, `MacPeopleRedesignTests` and the Settings classes were not rerun after the alignment pass.

## What was built (by workstream)

- **W1 design kit**: the glass wrappers every screen draws glass through (`GlassSidebar`, `GlassToolbarGroup`, `RecordCapsule`, `GlassInspector`, `GlassToast`, `CapabilityRow`). `redesign-kit.md` "The glass build's kit".
- **W2 kit logic**: `NamingCoach`, `RecordMenuModel`, `MacSidebarModel`, `TranscriptInspector`, `SettingsCapabilities`, `LiveChat`, the 11 Settings panes, and the wording ("From" for "Whose", "Record From", "AI app access", "Summaries & Models"). `redesign-skeleton.md` "Glass build names".
- **W3 Mac window shell**: a glass sidebar that only navigates (Recordings, Shared with Me, People, spaces, the pinned Now area, Settings), a top bar with one Record capsule and its Record From menu, the search scope bar only while searching, the first-launch pane. `mac-shell-glass.md`.
- **W4 record in place**: a recording started inside the app shows in the detail pane (`recording.screen`); Pop Out moves it to the Recording window and Show in Transcribe brings it back; captions under Pause, Stop and Mark; chat while recording (⌘J, Mac). `recording-in-place.md`.
- **W5 transcript**: the Mac inspector (Summary, Info, Chat; open by default), selectable text with play on the time, the name or a double-click, the split Copy button, the ⋯ menu's "AI" group; the iPhone's Share button and Ask capsule. `transcript-redesign.md` "Glass build".
- **W6 naming**: the one-time "Who’s speaking?" card, the Mac naming popover, the payoff toast after every naming save, the iPhone Name sheet with More options. `naming-coach.md`.
- **W7 Mac Settings**: 11 panes by job (no Shortcuts or Models row; Calls is new; Summaries & Models has two halves), Record From as cards, the Overview's capability rows. `settings-glass.md`.
- **W8 shared Settings sections and the iPhone root**: Summaries & Models, AI app access with per-space switches, iCloud, Sharing; the iPhone root grouped by job, Models inside Summaries & Models. `settings-sections-glass.md`, `model-providers-ui.md` "Glass build".
- **W9 Mac menus**: the Record, Recording and Speakers menus, the menu bar item's Always-On submenu, the call prompt and Last Dictation looks. `mac-menus.md`, `call-prompt.md` "Glass build".
- **W10 iPhone home and lists, People**: the first-run home, the plain "Home" title until a space exists, "Needs a name · N" and "People", the person page's tiles and Advanced group, Mac People. `iphone-glass.md`.
- **W11 glass sweep**: surfaces of spaces, tags, share, always-on sheets; `spaces.md` split (`spaces-options.md`).
- **W12 UI tests and this file** (below).

## What was left out

Each rule file above lists its own ("Not built", "Left out"). The larger ones: the window's traffic lights inside the sidebar, search chips inside the field, the space page in the detail pane (`mac-shell-glass.md`); the record key's white square while recording, the waveform meters (`recording-in-place.md`); a separate "Ask to stop when the call ends" switch, Always-on's "While it’s on" card in Settings (`settings-glass.md`); the floating pending-request card, the iPhone Always-on page's extra rows (`settings-sections-glass.md`); menu commands with no call behind them, such as Delete Recording…, Share…, Change Speaker… and invented keys (`mac-menus.md`); the wash behind the iPhone's tab roots, P-Home's "All ⌄" title menu (`iphone-glass.md`); Undo on the naming toast (no store path; `naming-coach.md`).

## UI tests (W12; edited by reading the views and id files; both bundles compile, only the iPhone classes in "Gate G1" have run)

New files are picked up by `project.yml`'s folder sources (`UITests/Mac`, `UITests/iPhone`, `UITests/Shared`) at the next `xcodegen generate`.

- **Added**: `MacGlassShellTests` (5: sidebar and top bar with the scope bar, Hide and Show Sidebar, the first-launch pane, record in place with Pop Out and back, the inspector's tabs) and the iPhone's `NamingCoachTests` (3: the card names a voice and shows the payoff; Not now ends it; no card once a person is saved). The card needs zero saved people, so those tests record with `empty` + `newVoices`; `twoSpeakersUnnamed` has Liam saved and never shows it.
- **New helpers**: Mac `showSearchScopeBar()`, `showTranscriptInfo()`, `showTranscriptSummary()`, `chooseFromPlainMenu(_:path:)`, `waitForRecordingPane()`, `popOutRecording()`, `chooseSummariesSegment(_:)`; shared `openNameSheetMoreOptions()` and `openPersonAdvanced()`. `openSettings(tab:)` and `PortBPane` map `shortcuts` to General and `models` to Summaries & Models' Models half; the iPhone's `portAOpenSettingsPage("models")` goes through the Summaries & Models row.
- **Updated, Mac**: `MacSettingsRedesignTests`, `MacSettingsTests`, `MacRecordingTests`, `MacRecordingSourceTests`, `MacChatTests`, `MacModelListTests`, `MacSummaryTests`, `MacSmokeTests`, `MacHomeRedesignTests`, `MacSearchTests`, `MacLibraryTests`, `MacPeopleRedesignTests`, `MacNameSpeakerTests` and `MacVoicesTests` (headings and Advanced only), `MacVoiceGroupsTests`, `MacSyncTests`, `MacCallPromptRedesignTests`, `MacCallPromptTests`, `MacCrossDeviceTests`, `MacShortcutsTests`, `MacCopyTests`, `MacAlwaysOnTests`, `MacTranscriptRedesignTests`.
- **Updated, iPhone**: `SummaryFlowTests`, `TranscriptTitleFlowTests` (the AI group), `VoiceDetailFlowTests`, `PeopleRedesignTests`, `VoiceGroupsFlowTests`, `VoicesFlowTests`, `ContactsRedesignTests`, `NameSpeakerRedesignTests`, `NameSpeakerFlowTests`, `ModelListFlowTests`, `SettingsFlowTests`, `LibraryFlowTests`, `HomeRedesignTests`.
- **Left as they are, expected to fail** (the flow is gone or the fix is not certain; none was skipped, disabled or deleted):
  - `MacChatTests.testThePanelClosesFromItsOwnCloseButtonAndEsc`: the inspector's Chat tab has no × and no Esc close.
  - `MacSearchTests.testTheFilterRowAlwaysShows`: the filter menus show only while searching.
  - `MacNameSpeakerTests` (naming from a chip or turn), the "Karan?" chip step of `MacCrossDeviceTests` and `MacRecordingSourceTests.testCallTranscriptShowsTheGlyphAndTheNotLearnedLine`: these now open the naming popover (`namingPopover.*`), not the Name sheet.
  - `MacTranscriptTests.testClickingATurnPlaysFromItAndClickingAgainPauses`, `testSpacePlaysAndPausesAfterClickingATurn`, `testBackToNowAfterScrollingAway`: a click on a turn no longer plays (the time, the name or a double-click does).
  - `MacAlwaysOnTests.testMenuBarItemListensAndSaves`: the Save items are inside the Always-On submenu, and the Record menu has the same titles.
  - Not reviewed line by line: the rest of `MacTranscriptTests` and `MacLibraryTests`, `MacSharedWithMeTests`, `MacSharingTests` (chips, tags and the Summary card are on inspector tabs; `showTranscriptInfo()` is the fix where one fails for that), and the iPhone's `TranscriptRedesignTests`, `ChatFlowTests`, `ChatRedesignTests`, `SearchFlowTests`, `SharingFlowTests`.
- **Uncertain in what was updated**: whether XCUITest reads a value from container groups (`settings.recording.source` cards, `inspector.tabs`, `settings.summaries.segment`), so the helpers click and read leaves instead; `MacRecordingSourceTests`' picker value and disabled checks still read the group. The record capsule has no value (the source is `mac.home.source`'s). The iPhone payoff toast under the Name sheet's follow-up (the test closes the sheet first, with a 15 s toast hold).

## The smallest run that covers this build

- Mac (fake engine, one run at a time, `/Applications/Transcribe.app` quit; how in `ui-redesign.md`): `MacGlassShellTests`, `MacSmokeTests`, `MacRecordingTests`, `MacRecordingSourceTests`, `MacSettingsRedesignTests`, `MacTranscriptRedesignTests`, `MacChatTests`, `MacSearchTests`, `MacShortcutsTests`.
- iPhone simulator: `NamingCoachTests`, `HomeRedesignTests`, `NameSpeakerRedesignTests`, `PeopleRedesignTests`, `SettingsFlowTests`, `ModelListFlowTests`, `TranscriptRedesignTests`, `SmokeTests`.
- Logic first: `swift test` (the gate's list is in `contracts.md` E).

## Not yet verified

- On the Mac, the classes named under "Polish round" as never run or failing; the iPhone UI classes not in "Gate G1", the full `swift test`, real devices and real iCloud. Each rule file above names what it is least sure of.
- Never launch this build's Debug Mac app without `-useFakeEngine` (CLAUDE.md's hard rule; the UI tests' launcher always passes it).
- The numbers in `redesign-status.md` and CLAUDE.md "Not yet verified" predate this build and do not cover it.
