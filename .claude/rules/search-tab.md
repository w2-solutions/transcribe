---
paths:
  - "Apps/Shared/Sources/Search/SearchTab*.swift"
  - "Apps/Shared/AccessibilityIDs/AX+SearchTab2.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SearchTabFilterBar.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SearchTabScreen.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/SearchTabFilterBarTests.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/SearchTabScreenTests.swift"
  - "UITests/iPhone/SearchFlowTests.swift"
  - "UITests/iPhone/SearchTabRedesignTests.swift"
  - "UITests/iPhone/PortAHelpers.swift"
---

# Search tab: the filter line and speed (2026-12-17)

Two changes to the Search tab of the redesign of 2026-12-16 (`home-timeline-built.md` "Search tab as built"), at Liam's request on 2026-12-17: "search section on phone is difficult to know other filter options after you select the first one. can it be more intuitive like it is for the mac app", and "performance is a bit clunky when in search section on phone". Built on the branch `rd/f-search`, written without a compiler; nothing here has been built or run. Where `home-timeline-built.md` disagrees, this file wins.

## The filter line (iPhone and the shared view)

- **Why.** Before, the pills (Spaces, People, Tags, When, Whose) showed only until the first chip; after that only typing in the field could add a filter, and nothing said so. The Mac home always shows its four menus (Person, Tag, When, Whose) beside the field.
- **What.** Two rows, always shown, above the bottom field (`SearchTabFilterBar` in `SearchTabChips.swift`; it replaces `SearchTabChipBar`). Row 1, the kinds: one menu button per kind in chip order, Space (only when a space exists), Person, Tag, When, Whose, as equal capsules sharing the width (`EqualWidthRow`, 12 pt in from each side, 5 pt apart: about 70 pt each on a 393 pt iPhone 15), so every kind is in view without scrolling; from xxLarge text and at accessibility sizes (capped at AX3) the row scrolls sideways instead, each capsule at its own width. Row 2, only once something is chosen: the chosen chips (ink, a tap removes one, as before) and Clear, one line scrolling sideways with faded edges. Second pass of 2026-12-17 (branch `rd/f2-filters`): the first pass put chips, Clear and the kinds on one sideways line, and on an iPhone 15 Tag, When and Whose fell off the edge after the first chip (gate F1's screenshot). On the iPhone the bar sits just above the bottom search field (`SearchTabField`'s bottom `safeAreaBar` holds the bar and the field); on the Mac's use of the view (none today, the Mac has its own home) it sits in the top bar. The top `safeAreaBar` now holds only the typed suggestions.
- **The menus** (`SearchTabKindMenu`) carry the Mac's names and entries, from one kit model so the two cannot drift: `SearchFilterMenus.menus(query:spaces:people:tags:months:environment:)` → `[SearchFilterMenu]` (`Features/SearchTabFilterBar.swift`). Person, Tag and Whose are `SearchTabModel.macMenus`' items; When is the When pills (Today, Yesterday, Last 7 days, Last 30 days, Month ▾ and Time of day ▾ as submenus, Custom range…); Space lists the spaces in switcher order. Person and Tag toggle (several at once), Whose is a choice of one, as on the Mac. An empty Person or Tag menu says "No people yet" or "No tags yet"; Tag ends with "Manage tags…". No `Section` inside the menus (ids do not reach XCUITest on iOS 27).
- **The button** reads the kind's icon (a space's stack, `person`, `face.smiling` for Tag as tag menus use, `calendar`, `person.2`) and name ("Tag"), no chevron (no room for five); once something in it is chosen, what is chosen (`SearchFilterMenu.valueTitle`: "Karan", "Clients" with the tag's emoji as the icon via `valueEmoji`, "Yesterday · Morning", "Mine"), truncating, with "+1" kept whole (`valueMore`), in `onAccent` on solid accent. 13 pt text that shrinks to 0.8 before truncating. VoiceOver: label the kind's name, value what is chosen (`MacHomeModel.menuValue`, the Mac's own: "Karan, Sam", "None"), hint "Shows choices", selected trait when active.
- **The offers stay** as they were before the first choice; the line is the way to add a second filter (the field's suggestions still work too).
- **Ids** (`AX+SearchTab2.swift`): the line `search.chips` (`AX.Search.chipLine`); the kind buttons `AX.Search.kindButton(kind)` = `search.space`, `search.person`, `search.tag`, `search.when`, `search.whose` (person, tag and when reuse the old filter row's ids in `AccessibilityID.swift`); menu items `AX.Search.filterMenuItem(kind, item)` = `search.menu.<kind>.<i>` (index), `search.menu.whose.<slug>`, `search.menu.when.<slug>`, `search.menu.when.custom`, `search.menu.tag.manage`. Items inside the Month and Time of day submenus are reached by label on the iPhone.

## Why Search was slow, and what changed

Found by reading the code (nothing was profiled; no device or Instruments run):

1. **`SearchTabView`'s body rebuilt everything on every run.** It built `SearchTabContext` (People walks every voice's speakers, which faults their recordings; Tags and Months count over every recording) and ran `SearchTabScreen.results` (`LibraryQuery.apply` over every transcript, a `TimelineRecording` with its summary overview per result, the sender colours) each time. The body runs on each debounced keystroke, each chip, each sheet shown or hidden, and on any library save, also while another tab is in front.
2. **`withAnimation(.snappy)` around every query change** animated the whole results `LazyVStack` (inserts, removals and moves of every row) on each chip.

Changes:

- **`SearchTabMemo`** (`Apps/Shared/Sources/Search/SearchTabMemo.swift`, a non-observed `@State` class, so filling it never re-runs the body): the context is rebuilt only when the library key changes (`LibraryKey`: the counts of recordings, folders and profiles, a counter of `ModelContext.didSave` for this context, and the start of today by the app's clock); the results only when the library key, the query (with the applied keyword), or the shared copies' generation changes.
- **Narrowing.** When only the keyword changed and the new one contains the old (`SearchTabScreen.narrows(from:to:)`, the same fold as `SearchFold.contains`: case and diacritics ignored), the search runs over the previous own results instead of the whole library. Every match is a "contains", so the results are the same (`SearchTabScreenTests.narrowingFromTheLastResultsFindsTheSame`). Shared copies are always searched in full (few).
- **Row cache** (`SearchTabRowCache`, kit): a result's `TimelineRecording` (with its summary overview) is made once per recording and kept until the library key changes, so typing more letters does not rebuild the rows.
- **No animation on query changes**: chips, Clear, accepting a suggestion, a library tag request and a custom range change the query plainly.
- Kept as it was: the 150 ms keyword debounce (`SearchKeywordDebounce`), the field's own text state that the body never reads, `LazyVStack` for results, `KeywordExcerptCache`, shared copies rebuilt only when `SharedWithMeCoordinator.revision` changes.
- **Risk.** The memo trusts the key: an edit that changes no count (a rename, a new summary, a tag added to a recording) is seen through `ModelContext.didSave`, delivered on the next main-queue turn. A change saved through another context (sync) that leaves the counts alone would show stale results until the next save on this context or a query change.

## Not changed here, and found on the way

- **`TabShell`'s `HiddenUnless`** (`if isOn { content } else { content.hidden() }`) gives a tab's content a new identity on every tab switch, so each tab's `NavigationStack` and root (Search, People, Settings) is destroyed and rebuilt on every switch: every `@Query` fetches again and every `@State` is lost. That is probably the general lag Liam saw when opening Settings or People, and it also means Search loses its search (and this memo) when the tab is left, against "the same selection keeps the search". Left for the agent on tab lag; a fix would keep one identity (`.opacity`/`.allowsHitTesting`/`.accessibilityHidden` on a single branch), checking G3's accessibility duplication.
- `SearchFilterRow.swift` (the old Library filter row) is dead code; untouched.

## Tests

- Kit: `SearchTabFilterBarTests` (every kind in chip order with the Mac's names; the entries are the Mac menus and the spaces in switcher order; no spaces leaves Space out while Person and Tag stay with their empty lines; choosing keeps every kind and marks its own with the Mac's value; entries toggle the query), `SearchTabScreenTests` (`longerWordsNarrowShorterOnes`, `narrowingFromTheLastResultsFindsTheSame`, `theRowCacheGivesTheSameRows`), and the unchanged `SearchTabModelTests`, `SearchTabQueryTests`.
- iPhone UI: `SearchFlowTests.testTheFilterLineAddsAFilterAfterTheFirst` (Karan from the pills; then Person, Tag, When and Whose are hittable, inside the screen, on one row above the chips, and Person's value reads "Karan"; Ideas from the Tag menu: one result; Person and When still on the line; Clear brings the offers back). Kit: `SearchTabFilterBarTests.theButtonsReadWhatIsChosen` and `aTagNamedOnlyByItsEmojiReadsOnlyItsEmoji`. The second pass (two rows) is written without a compiler and has not run. Pills and menu entries are scrolled clear of the line and the field first (`portASearchShowAboveFilterLine`, `PortAHelpers.swift`), in `SearchFlowTests` and `SearchTabRedesignTests`. Also affected: `TagIconsFlowTests`, `TagsFlowTests` (they open Search).
- None of these has been compiled or run.

## Not yet verified

Everything: that it compiles (the second pass: the two rows, `EqualWidthRow`, `valueTitle`); that five kinds fit an iPhone 15 without truncating "Person" or "Whose" (estimated, not measured); the line's look and its menus on screen, at accessibility text sizes (capped at AX3) and with VoiceOver; menu item ids reaching XCUITest; that the line above the bottom field leaves enough room for results with the keyboard up; the speed on a real iPhone 15 with a large library (no timing measured before or after).
