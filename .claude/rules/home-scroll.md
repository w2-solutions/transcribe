---
paths:
  - "Apps/Shared/Sources/Home/HomeView.swift"
  - "Apps/Shared/Sources/Home/TimelineRowView.swift"
  - "Apps/Shared/Sources/Home/HomeRowActions.swift"
  - "Apps/Shared/Sources/App/GoneModelObserver.swift"
  - "Apps/Mac/Sources/Home/MacTimelineColumn.swift"
  - "Apps/iPhone/Sources/App/TabShell.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/HomeTimeline.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/GoneModels.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/HomeTimelineTests.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/GoneModelsTests.swift"
---

# Home: the tab named Home, and smooth scrolling (2026-12-17)

Built on the branch `rd/g-scroll` on 2026-12-17 at Liam's request, written without a Swift toolchain: **never compiled,
built or run**, no test of it has run, nothing measured. The home's spec is `home-timeline.md`, what the tranches built
`home-timeline-built.md`; this file wins where they disagree on the points below.

## The tab and screen are "Home"

- The iPhone's first tab was labelled "Recordings", which ran off the screen under the bar's 64 pt capsule. It is now
  **Home** (`TabShell.title(_:)`), and so is the screen's navigation title (`HomeView`, iPhone only; kept for back
  buttons, the navigation bar stays hidden). Liam's pick. The id stays `tab.recordings` (`AX.Tabs.recordings`) and the
  slot `.recordings`, so UI tests are unchanged.
- The processing panel's iPhone button while a recording waits for setup says **"Back to Home"** (was "Back to
  Recordings"; `DeviceCopy.processingLeaveButton`, `DeviceCopyTests`, `ProcessingCardTests`,
  `FirstRunFlowTests.swift`).
- Left as they were (shared with the Mac, whose header still says "Recordings | People"): the accept toast "Sam's
  recordings now show in Recordings." and Space detail's "Show all 42 in Recordings". Open for Liam whether the
  iPhone should say "Home" there too.

## Why the timeline scrolled badly, and what changed

- **The list was made from every recording on every draw.** `HomeView.body` built a `TimelineRecording` per
  recording (summary overview, ask candidates, tags), sorted and sectioned them, then a dictionary of recordings and
  tags, and every row's view built its VoiceOver summary and read the summary cache again. Any draw paid it: a save,
  a Now card change, a toast, a processing tick read by the screen. Now `HomeTimeline.build` (kit) makes the whole list
  once (`HomeTimelineContent`: sections of `HomeTimelineEntry`, each with its row, index across sections, last-row flag,
  tag chip, tag names, the people it is shared with, whether the preview is an overview, and the VoiceOver summary),
  and `HomeTimelineMemo` keeps it while its `Key` is equal: the library's save count (`ModelContext.didSave` of the
  store's context, counted a turn of the main queue later, as Search's), the recordings, tags and voices counts, the
  start of today (bumped at midnight by `NSCalendarDayChanged`), the locale, the place and Show, the shared copies'
  revision, the owner's sharing revision and the dismissed asks. The recordings-by-id dictionary is kept the same way
  (`LibraryViewCache`). What a row shows live (status, progress, the unseen dot) its view still reads itself.
- **Every row drew again on every draw.** Rows carried closures, so SwiftUI could not compare them. Each is now a
  `HomeTimelineRowCell` drawn with `.equatable()`: equal when its entry, its `Recording` (identity), the spaces and
  the selection are; its handlers (`HomeRowHandlers`) are left out of the comparison, since each only sets the
  screen's state or calls the store. Sections and rows are iterated directly (no `Array(enumerated())`).
- **Swipe buttons with icons made accessibility clients draw images.** UIKit offers a row's swipes as accessibility
  custom actions; an action with an image is drawn and PNG-encoded on every accessibility query (58 % of the main
  thread under XCUITest and `axe` in F1's profile, `redesign-gate-f1.md` "Where the time goes"; Voice Control pays it
  too). The swipes (`HomeRowSwipes`) are now **words only** ("Tags", "Delete", "Move to Space"), same ids, tints and
  actions: a visible change, for Liam to keep or revert. The row's own custom actions (`RowAccessibilityAction`) were
  already text only. The context menus keep their icons (not known to be offered as custom actions).
- **`GoneModelObserver` fetched every recording, voice and tag after each save** (three `@Query`s compared by id).
  It now listens to the store's saves and checks only what is on screen: the path's transcripts and people, the name
  sheet's recording and the tag request, one counted fetch each (`GoneModels.missingRecordings`, `missingProfiles`,
  `missingTags`), plus one count of the recordings; the player stops when that count fell (or a watched recording
  went) and its file is gone, as before.
- **The Mac's column** (`MacTimelineColumn`) keeps its `Content` in a `LibraryViewCache` keyed by the same saves and
  counts, the day and locale, the header's query (`SearchTabQuery`), the switcher's space, the shared copies'
  revision and a count of `searchableShared` rebuilds; the row offsets and the keyword's shared lookup moved into it.
  The selection's check for a deleted recording moved from an `onChange` over every recording's id on every draw to
  the save notification (`env.libraryRecording`). `MacTimelineRow` is unchanged (not made equatable: it reads the
  selection itself, and its rows are in a `LazyVStack`).
- Behaviour, wording (but the tab, title and button above) and every accessibility id are meant to be unchanged.

## Tests

- Kit: `HomeTimelineTests` (the rows equal the sections `HomeView` made before for every place and Show; indices,
  last row, sections' index and senders; chip, tag names, shared-with and summary; a shared copy's overview; dismissed
  asks and gone recordings left out; the memo makes the list only when its key changes, each key field checked, and
  keeps it until a save is counted), `GoneModelsTests.missingIDsAreOnlyThoseNoLongerInTheStore`, and the "Back to
  Home" lines of `DeviceCopyTests` and `ProcessingCardTests`.
- UI tests to run for this change (none edited but `FirstRunFlowTests`): iPhone `HomeRedesignTests`,
  `NowCardRedesignTests`, `FirstRunFlowTests`, `SharingFlowTests`, `SharedWithMeFlowTests`, `TagsFlowTests`,
  `SpacesRedesignTests`, `LibraryFlowTests`; Mac `MacHomeRedesignTests`, `MacSearchTests`, `MacSharedWithMeTests`,
  `MacLibraryTests`.

## Not yet verified

- Everything: written with no compiler. Compile doubts: `.NSCalendarDayChanged` as a `Notification.Name` in Swift;
  `HomeTimelineRowCell`'s plain `static func ==` on a main-actor view (the same pattern as `TurnRow` and
  `TranscriptPeopleChips`, which compile).
- Not measured: whether scrolling is smooth now on an iPhone 15 (Instruments' SwiftUI template, as F1), or how much
  the swipe icons cost VoiceOver users; a `List` row's swipe actions still build per row.
- A change that reaches the list without a save of the store's context or any key field would not show until the
  next one: every library write is one save of that context (`LibraryViewCache`'s note); `Sharing.store` changes come
  through the coordinators' revisions.
