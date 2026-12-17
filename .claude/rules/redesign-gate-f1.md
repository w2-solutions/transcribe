---
paths:
  - "Apps/iPhone/Sources/App/TabShell.swift"
  - "Apps/Shared/Sources/App/LibraryViewCache.swift"
  - "Apps/Shared/Sources/Search/SearchTab*.swift"
  - "design/redesign-shots/F1/**"
  - "design/LOGO-RENDER.md"
---

# Gate F1 (2026-12-17): the 0.10.0 follow-ups, built and run

Liam on 0.10.0, 2026-12-17: the logo was not the canvas's; Group by Day, Week, Month or Year was "basically useless";
Search and switching tabs on the iPhone felt laggy; after the first Search filter the other kinds were hard to find.
Four changes were written without a compiler (`claude/project-thread-s7gsb5` at 6aaf394): (a) the six-bar logo
(`ui-redesign-rounds.md` "The logo of 2026-12-17"), (b) relative date headings in place of Group by
(`home-timeline.md`, `TimelineDateSections`), (c) Search's filter line and memo (`search-tab.md`), (d) `TabShell`
making only the chosen tab and People's caches (`redesign-status.md` "Performance"). F1 built and ran them on branch
`claude/project-thread-7exiu1`, fake engine, iPhone 15 simulator (iOS 27.0) of its own, fresh DerivedData. No Mac UI
test ran (Liam's rule for this gate); no Mac app was launched; `/Applications/Transcribe.app` was not touched. The full
status of the redesign stays in `redesign-status.md`.

## What ran

- **Builds:** `xcodegen generate`, then the iPhone app, the Mac app and both UI test targets (`build-for-testing`)
  built at 6aaf394 with no change: the app code of all four blind changes compiled first time.
- **Logo:** `design/render-icon.sh --mac-fallback`, then `swift scripts/make-debug-icon.swift` (`design/LOGO-RENDER.md`).
  `Assets/Bars.svg` came out unchanged; only the 14 PNGs of `AppIcon.appiconset` and `AppIconDebug.appiconset` changed
  and were committed. Looked at by eye in all six looks on both platforms: six bars, one solid colour each (green,
  yellow, orange, red, purple, cyan), lit separately on the glass lens; tinted and clear draw white bars; dark draws the
  slate lens. Nothing looked wrong. The menu bar SVGs (rendered with `rsvg-convert`, 18 pt at 2x, light and dark) show
  six bars, the hollow ring (listening) and the dot (recording). ImageMagick's own SVG renderer drops the ring's stroke;
  that is the renderer, not the file.
- **Logic tests** (the brief's filter, `swift test`): 196 tests in 18 suites passed after one test compile fix:
  `SearchTabFilterBarTests` had `#expect(all.allSatisfy(\.isActive))`, which the `#expect` macro expands into a throwing
  call; it is now a closure.
- **iPhone UI tests** (the 13 classes the changes touch: `HomeRedesignTests`, `SearchFlowTests`,
  `SearchTabRedesignTests`, `TagsFlowTests`, `TagIconsFlowTests`, `PeopleRedesignTests`, `SettingsRedesignTests`,
  `SpacesRedesignTests`, `VoiceDetailFlowTests`, `VoiceGroupsFlowTests`, `SharedWithMeFlowTests`,
  `NameSpeakerRedesignTests`, `SmokeTests`; 3 workers): **88 of 88 passed on the first run**, so no fix rounds. That
  includes `HomeRedesignTests.testRelativeHeadings` and `SearchFlowTests.testTheFilterLineAddsAFilterAfterTheFirst`.
- **Screenshots** (`design/redesign-shots/F1/`, canvas seed on the boards' day): `01-app-icon-looks` (iOS default,
  dark, tinted light and dark, clear light and dark, then macOS default and dark), `02-mac-icon` (the Mac fallback at
  1024), `03-menu-bar-icons` (idle, listening, recording on a light and a dark bar; rendered from the SVGs, not a
  screen capture: no Mac app was launched in this gate), `04-iphone-home-relative-headings` (Today 2, Yesterday 3),
  `05-iphone-search-filter-line` (Work chosen: the chip, Clear, Space in accent, Person, and Tag cut off at the edge),
  `06-record-key` (the key's six bars, cropped from 04).

## The lag check (143de5e, 0.10.0's merge, against F1's tree)

Both apps Debug, simulator, canvas seed (5 recordings, 5 voices), the same simulator, one run at a time.

- **XCUITest timing** (`LagProbeTests`, a throwaway test kept out of the tree: tap a tab, wait for its screen's id;
  5 rounds of Settings, People and Search with Recordings between, 2 runs each; median ms):

  | Step | 143de5e | F1 |
  |---|---|---|
  | People, first open | 2,525 | 1,487 |
  | People, later | 1,452 | 1,438 |
  | Settings, first / later | 1,607 / 1,457 | 1,647 / 1,427 |
  | Search, first / later | 1,520 / 1,462 | 1,481 / 1,453 |
  | Back to Recordings from Settings, first | 1,874 | 1,548 |
  | Back to Recordings, later | about 1,510 | about 1,500 |
  | Each key typed in Search | 277 to 399 | 288 to 399 |

  About 1.4 s of every step is XCUITest's own floor (waiting for idle, querying the tree), so only the first People
  open (−1.0 s: People's library work now done once) and the first return from Settings show a change.
- **App CPU per step** (`ps` CPU time of the app over the same steps driven by `axe` taps, 1.2 s apart, 3 rounds,
  before 1 run (its other run read the wrong process and is dropped) and after 2 runs): Settings 0.27 to 0.56 s,
  People 0.27 to 0.40 s, Search 0.27 to 0.61 s, back to Recordings 0.11 to 0.25 s, typing "surveyor" 0.42 to 0.45 s,
  the same before and after within noise. The first switch of each kind costs about twice the later ones.
- **Where the time goes** (Time Profiler on F1's app, 18 switches, main thread, 3,105 ms sampled):
  - 58 % (1,795 ms) was the accessibility queries of the driving tool itself. `axe`'s and XCUITest's
    `AXCopyAttributeValue` reaches `_accessibilityCustomActionNamesAndIdentifiers`, which rasterises and PNG-encodes
    every custom action's image (`_UIImageDataRepresentation`, 540 ms). Only an accessibility client pays this (the
    tests, VoiceOver, Voice Control, Switch Control); it is why the tests and the CPU numbers above overstate a tap.
    Worth a look on its own: the row actions' images under VoiceOver cost the same.
  - The rest, about 1,500 ms, is about 80 to 110 ms of main thread per switch on this Mac: SwiftUI building the new
    tab's screen (the `List`'s collection view creating and sizing its cells, about 12 %; `sizeThatFits` through stacks,
    padding and frames, about 18 %; display list render and Core Animation commit the rest). The app's own code is a
    few ms in all (`HomeView.timeline` 24 ms over every return, `SearchTabContext.init` 4 ms, `PeopleView.body` 6 ms).
- **Reading:** on the canvas seed the library work was never the cost; (d) removes it where it grows with the library
  (People's first open, the hidden tabs redrawing on every save). What remains is that every switch builds the chosen
  tab from nothing and, on return, the whole Recordings list again: (d) makes only the chosen tab, and the 0.10.0 code
  rebuilt the tab left as well, so both pay one full screen build per switch. On an iPhone 15 (slower than this Mac,
  but Release, where Debug's unoptimised Swift does not apply to SwiftUI itself) that is plausibly 150 to 250 ms per
  switch, which is the lag Liam sees. The fix is to keep each tab's screen alive once made and only show or hide it
  (a system `TabView` with its bar hidden under `TabShell`'s own bar keeps every tab's hierarchy, removes the hidden
  ones from the accessibility tree and keeps scroll positions; G3's duplicate ids came from `hidden()` and opacity, not
  from `TabView`). Not done in F1 (not in the brief); measure it the same way when it is.

## F2: tabs kept alive (2026-12-17; branch `rd/f2-tabs`; written without a compiler; built and run in "F2 as run" below)

`TabShell` now holds the four stacks in a system `TabView(selection:)`, each `NavigationStack` tagged with its slot,
and draws its own bar and record key over it as before. The system bar is hidden with `toolbarVisibility(.hidden, for:
.tabBar)` on each tab's root, on every `Route` destination and on the stack itself (so the pages Spaces pushes by
itself, `navigationDestination(isPresented:)` and `item:`, should keep it hidden too). A tab is made the first time it
is chosen and kept: a switch only shows it, scroll positions and each screen's state stay, and Search keeps its chips
and words across leaving and coming back ("the same selection keeps the search" now holds; `onAppear` still runs
`reopenIfNeeded` on each return). `UITabBarController` takes the tabs not shown out of the window, so they are not
drawn and not in the accessibility tree (G3's duplicate ids came from a `ZStack` at opacity 0). Unchanged: `TabPaths`
and `Router.path` (the shown stack follows it, the others keep theirs), `Router.tabRequest`, the bar hiding on a
transcript and with the keyboard, every accessibility id. A tab not shown keeps the bar's full bottom room, so the
shown tab's keyboard or pushed transcript does not lay the others out again.

To check when it is built (simulator, then an iPhone 15):

- No system tab bar anywhere: every tab's root, a pushed transcript, a person, Settings' pages, a space's People and
  Devices pages (pushed by `SpaceDetailView` itself), Manage Spaces, and at launch (no flash).
- The last rows clear the bar exactly once (no double room, which would mean `TabView` passes the bar's
  `safeAreaInset` on to its stacks where a bare `NavigationStack` did not).
- VoiceOver and XCUITest see only the shown tab (no id matched twice).
- Measure as above: the second and later opens of each tab, and back to Recordings, should lose the ~80 to 110 ms of
  screen building per switch; whether a tab not shown still evaluates its body on a library save (Time Profiler
  during processing with Search open once and Recordings shown).
- Behaviour now different: a transcript's tag chip adds its tag to the chips Search already holds (before, Search
  always opened fresh); `Router.dropGone` prunes only the shown tab's path, so a tab not shown can keep a gone
  transcript pushed (its `@Query` finds nothing; as before, it shows on return).

## F2 as run (2026-12-17; branch `claude/project-thread-f2tabs` from 9cfdcb0)

9cfdcb0 is F1 plus (a) the `TabView` above and (b) Search's two-row filter bar (`search-tab.md`). Fake engine, the
same iPhone 15 simulator (iOS 27.0) as F1; `/Applications/Transcribe.app` (open during the run) was neither quit nor
touched.

- **Builds:** the iPhone app with its UI test target and the Mac app built at 9cfdcb0 with no change.
- **Logic tests:** `swift test --filter 'SearchTabFilterBar|SearchTabModel|SearchTabScreen|SearchTabQuery'`: 50 of 50.
- **iPhone UI tests** (the 17 classes of the brief: `HomeRedesignTests`, `SmokeTests`, `LibraryFlowTests`,
  `PeopleRedesignTests`, `SettingsRedesignTests`, `SpacesRedesignTests`, `ContactsRedesignTests`, `SearchFlowTests`,
  `SearchTabRedesignTests`, `TagsFlowTests`, `TagIconsFlowTests`, `SummaryFlowTests`, `SharedWithMeFlowTests`,
  `ProcessingFlowTests`, `VoiceDetailFlowTests`, `VoiceGroupsFlowTests`, `NameSpeakerRedesignTests`; 3 workers):
  **122 of 122 on the first run.** No test assumed Search opens fresh on a second visit, so none needed changing.
  After the pill fix below, the four classes that open Search again (`SearchFlowTests`, `SearchTabRedesignTests`,
  `TagsFlowTests`, `TagIconsFlowTests`): 27 of 27.
- **Mac UI tests** (Liam's OK, 2026-12-17 "can do it now"; `TRANSCRIBE_MAC_BUNDLE_ID=ai.w2solutions.transcribe.mac.redesign`,
  fresh DerivedData, F2's tree with the pill fix): `MacHomeRedesignTests`, `MacVoicesTests`, `MacVoiceGroupsTests`
  **21 of 22** (7 min). The one failure is `testDraggingARowOntoASpaceFilesItThere`, the synthesized drag that has
  failed under XCUITest since G4 (`redesign-status.md`); not rerun. So Group by's removal from the Mac's menus, the
  relative headings and People's caches pass on the Mac.
- **By eye** (simulator, light and dark; `axe` for the tree):
  - No system tab bar at launch, on each tab's root, Manage Spaces, a space's page, its People page and its Devices
    page (pushed by `SpaceDetailView` itself): only `TabShell`'s bar shows, and no `UITabBar` is in the tree.
  - The last rows of Recordings, People and Settings clear the bar once (no double room).
  - No accessibility id is matched twice from two tabs. One id does repeat, from before F2: `home.timeline` is on the
    list and on the Now card's zero-size probe in its background (`HomeView`, `NowCardKindProbe` inherits it).
  - Search keeps its chip after a trip to People and back (the brief's "same selection keeps the search").
  - The filter bar in dark mode: the kinds on dark capsules, the chosen kind in accent, the chips row below; reads
    well (`design/redesign-shots/F2/02-…-dark.png`).
  - **Fixed:** at the default text size "Whose" read "Who…" and "Person" had shrunk in their 70 pt capsules. The
    capsule's inner padding went from 7 to 5 pt and the icon gap from 4 to 3 pt (`SearchTabChips.swift`, `Metrics`):
    "Person" now draws at full size and "Whose" whole, a little smaller (its two-person icon is the widest).
- **Lag** (Debug, simulator, canvas seed; F1's tree 7f531c5 against F2 with the pill fix):
  - XCUITest timing: every step 1.43 to 1.53 s on both, within 40 ms of each other. XCUITest's own wait is the floor,
    so this probe cannot see the difference; not used further.
  - App CPU over each step, taps by coordinate so `axe` queries nothing while a step is measured (3 runs each, mean,
    ms; first, second, later opens):

    | Step | 7f531c5 | F2 |
    |---|---|---|
    | Settings | 246 / 93 / 88 | 270 / 83 / 88 |
    | People | 230 / 123 / 120 | 250 / 113 / 111 |
    | Search | 433 / 116 / 103 | 456 / 96 / 98 |
    | Back to Recordings (from Settings, People, Search; later) | 125, 128, 123 | 105, 108, 106 |

    First opens cost the same (both build the screen once). Second and later opens and returns are 5 to 20 % cheaper.
    The CPU counted is the whole 1.5 s after the tap, the bar's selection animation included.
  - What the user waits for (Time Profiler, main thread, 18 warm switches each, the burst of work that answers each
    tap): **7f531c5 median 70 ms busy over 94 ms; F2 52 ms over 71 ms**, about a quarter less.
  - Where F2's warm switch goes (1,333 ms over 18): `UITabBarController`'s own transition about 4.5 ms a switch; the
    home `List` diffing its rows again on every return to Recordings, about 13 ms a return
    (`UICollectionViewListCoordinatorBase.performUpdates`: `HomeView` rebuilds its rows in `body` when it shows again);
    trait collections and environment pushed into the shown tab; render and Core Animation commit. The app's own code
    is under 2 ms a switch. Next steps, if the remaining 50 ms matter on a device: keep `HomeView`'s rows from being
    rebuilt when nothing changed (equatable rows or a row cache keyed by saves, as People's), and measure on an
    iPhone 15 in Release before anything else, since this Mac's Debug simulator is neither.
- **Screenshots** (`design/redesign-shots/F2/`): `01-search-one-filter-five-kinds` (Work chosen: Space shows "Work" in
  accent, then Person, Tag, When, Whose, all in view; the Work chip and Clear below) and `02-…-dark`.

## Still to run

- The menu bar icons and the Dock icon in a real Mac app; the logo on a real Home Screen.
- Timing on a real iPhone 15 (Instruments' SwiftUI template), Release.
- The full iPhone and Mac UI suites on the F2 tree (only the classes above ran).
