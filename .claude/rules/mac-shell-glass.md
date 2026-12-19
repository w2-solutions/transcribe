---
paths:
  - "Apps/Mac/Sources/Home/**"
  - "Apps/Mac/Sources/App/MacRootView.swift"
  - "Apps/Mac/Sources/App/MacSelection.swift"
  - "Apps/Mac/Sources/Recording/MacRecordControl.swift"
  - "Apps/Mac/Sources/Recording/MacAudioExplainerSheet.swift"
  - "Apps/Shared/AccessibilityIDs/AX+MacShell.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/MacSidebarModel.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/RecordMenuModel.swift"
---

# Mac window shell (glass build of 2026-12-19, workstream W3)

The Mac main window as boards Main, M-FirstLaunch, M-RecordMenu and M-Search draw it. Written without a Swift
toolchain: never compiled, run or seen on screen. It replaces the layout in `home-timeline-built.md` "Mac home as
built" (the timeline's data, rows, keys and menus there still hold). The kit rules are `MacSidebarModel`,
`MacSidebarNow`, `MacHomeLayout`, `RecordMenuModel` and `SettingsCapabilities.firstLaunch` (`redesign-skeleton.md`
"Glass build names"); the glass wrappers are `redesign-kit.md`'s.

## What is built

- **`MacHomeView`**: on `glassWash()`, `GlassSidebar { MacHomeSidebar }` (212 wide with its insets) and the content, a
  `ZStack(alignment: .topLeading)` of the list column, `MacListDivider` and `MacHomeDetail` (or `MacPeopleView`) with
  `MacTopBar` on top. `MacHomeLayout.fit` (window width, the kept list width, `!settings.macSidebarHidden`, the
  inspector open on Recordings) drops the inspector first, then the sidebar; the list and the pane share what is left
  after the inspector's 280. The window's minimum is `MacHomeLayout.minWindow` (700 × 520; `TranscribeMacApp`).
  It also loads `MacSelection.inspector` once from `settings.macInspectorOpen` / `macInspectorTab` and saves every
  change (here, not in `MacHomeDetail`, which People replaces), and turns `MacHomeState.getStartedRequested` into
  Recordings with nothing selected.
- **Sidebar** (`MacHomeSidebar`, in `MacSpacesSidebar.swift`): only navigates. Hide Sidebar (`mac.shell.sidebarToggle`,
  `settings.macSidebarHidden`), "Library" rows from `MacSidebarModel` (Recordings `mac.home.recordings`, Shared with Me
  `mac.shell.sharedWithMe` calling `MacRootView.showShared(copyKey: nil, ownerKey: nil, …)`, People `mac.home.people`;
  counts as the row's value; Recordings also takes From → Shared with me off), "Spaces" with `MacSpacesSidebar`
  (unchanged; hidden while `showsSpaces` is false), then `MacSidebarNowArea` and Settings (`mac.home.settings`).
- **Now area** (`MacSidebarNowArea`, `mac.shell.now`): the recording line while a recording runs
  (`mac.toolbar.recordingPill`: red dot, "Recording" or "Recording paused", the time; a click shows the recording in
  the pane, or its window when `recordingPlacement == .window`), `NowCardView()` (left out only while it would show
  the recording and nothing else), "Always-on · Off" with Turn On (`AlwaysOnMenuItem.choose`), and the place line
  (`MacHomeFooter`, `mac.home.footer`, opens Settings → iCloud).
- **Top bar** (the logo `RecordKey` at `.toolbar` replaced the `RecordCapsule` described here on 2026-12-19, same ids: `redesign-glass-status.md` "Polish round") (`MacTopBar(sidebarShown:)`, given `fit.showsSidebar` by `MacHomeView`; `mac.shell.topBar`, 52 high; it keeps the window's edge while no sidebar shows, and offers Show Sidebar only while the sidebar is hidden by choice): `RecordCapsule` "Record" (`mac.home.recordControl`; menu
  `mac.home.source`, label "Record From", value the source) with `MacRecordMenuItems` (the three verbs of
  `RecordMenuModel`, ids `mac.toolbar.record.source.<raw>`, then Import Audio… and Always-On Listening…); while
  recording "Stop · 12:04" (`mac.toolbar.stop`, `starter.stop()`). Then the search field in `GlassSearchField`
  (`mac.home.search`, `.search.clear`, a ⌥⌘F cap while idle; on People the "Search People" field). On Recordings the
  trailing `MacHomeMetrics.toolbarReserve` (300) stays free for the transcript's toolbar; on People the bar keeps to
  the list's width. While the sidebar is hidden a Show Sidebar button leads.
- **`MacHomeHeader`** is now the 52 pt strip the list columns leave for the top bar (People's column uses it too), and
  on Recordings the **scope bar** (`MacSearchScopeBar`, `mac.shell.scopeBar`) while `MacHomeState.searchActive`: the
  four menus as `ScopeToken`s (ids `mac.home.menu.<slug>` and their items unchanged; a chosen one reads
  "Person: Karan"), "3 results" (`mac.shell.scope.count`, from `MacHomeState.searchResultCount`, set by the column)
  and Clear (`mac.shell.scope.clear`). `searchActive` = the field has the focus, the pointer is on the bar, or the
  search holds words or a choice (`MacSearchActiveTracker`). The bar is in the list column, not across the window:
  the transcript draws its toolbar in the strip beside it.
- **`MacHomeDetail`** (`mac.home.pane`), the first that applies: `MacRecordingPane()` (recorder active,
  `selection.showsLiveRecording`, placement `.pane`); the shared or own transcript, with no card of its own
  (`MacTranscriptPaneLayout` draws it) and `\.transcriptInspector`, `\.transcriptInspectorFits`; a withdrawn notice;
  `MacFirstLaunchPane()` (no recordings and no senders, or `getStartedRequested`); "Select a recording". Panes that
  are not transcripts sit under the strip with an 8 pt gap.
- **`MacFirstLaunchPane`**: headline (`mac.shell.firstLaunch`, on the text: the pane has no container id, which
  `mac.home.pane` would fold), the setup card while the library is empty, three steps, Record
  (`mac.home.newRecording`) with the source menu (`mac.shell.firstLaunch.source`), the record key and Import…
  (`mac.shell.firstLaunch.import`), "When you want more" (`mac.shell.capability.<raw>` and `.action`). "Allow Mac
  Audio…" sets `settings.macAudioExplained = true` (decision 2); the others open their Settings pane. Dropped audio
  files are imported.
- **Timeline column**: no Now card; the capturing row selects the live recording in the pane (the window when popped
  out). `MacSelection.showsLiveRecording` is cleared by `showLibraryRecording` and when a shared copy is chosen.
- **`MacAudioExplainerSheet`** restyled as M-AudioExplainer (accent tile, a card naming the two sources, pill
  buttons); ids, keys and actions unchanged.
- Gone: `MacHomeRecordControl` (file deleted), `MacLiveStripDock`, the search field's in-field menus.

## Home fixes after the first look (2026-12-19)

- **Pinned headings** draw `glassWashSlice()` (kit, `Glass.swift`): the window's own wash, lined up with the window, so
  a heading hides the rows under it and shows no band. They start where the rows' times start. The sidebar has
  `.zIndex(1)`, so its shadow falls on them too.
- **One "Spaces" heading**: the kit's `SpaceSidebar` draws it (small capitals). Manage Spaces… is its ⋯ (under the pointer) and right-click; "+ New Space" is the list's last row (Liam, 2026-12-19).
- **One filled row**: the place (Recordings, People, Shared with Me). The chosen space is semibold with a 3 pt accent bar
  at its edge, no fill; it keeps the selected trait.
- **The time is one line**: the Mac's `TimelineRail` is 70 wide (was 62) and shrinks to 0.85 at most. The iPhone's is
  unchanged.
- Left for a design call: the search field (at most 420) runs past the list column's edge.
- Seen on screen (canvas seed, light, 1280 × 820, `design/glass-shots/G1/mac-02-home.png`) except the `zIndex`, added
  after that screenshot. Not looked at: headings while scrolling, dark mode.

## Not built

- The window still has its system title bar: the boards' traffic lights inside the sidebar need the window style
  changed in `TranscribeMacApp` (not this workstream's).
- M-Search's chips inside the field, "Suggested" tokens, Cancel and the match bar; M-RecordMenu's footnote line (a
  menu item cannot wrap; `RecordMenuModel.footnote` is unused); the steps' little pictures on M-FirstLaunch;
  M-Spaces' space page in the detail pane and the space header's ⋯ menu ("Space Settings" stays).
- With an empty library the list column still shows beside the first-launch pane (the board draws the pane alone).

## Not yet verified

- Everything: compiling, the layout at 700 × 520 and 1280 × 800, glass on the wash, the Now card at 176 pt.
- Whether a click on a scope menu takes the focus from the search field (the hover rule is the guard), and whether
  clicks pass through the top bar's empty trailing part to the transcript's toolbar under it.
- The record capsule's button carries no accessibility value (the old key's value was the source;
  `MacCallPromptRedesignTests` read it): the source is the menu's value (`mac.home.source`).
- UI tests expected to need changes are in the workstream's hand-back (W12).
