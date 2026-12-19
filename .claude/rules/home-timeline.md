---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Features/Timeline*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/NowCard*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/Search*+Spaces.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SearchWhose*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SearchTabModel.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/SearchTab*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/SearchSpaces*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/SearchWhose*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/RowAsk*.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/NowCard*.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/Timeline*.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/PeopleStack*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*Timeline*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*NowCard*.swift"
  - "Apps/iPhone/Sources/App/TabShell.swift"
  - "Apps/Shared/Sources/Home/**"
  - "Apps/Shared/Sources/AlwaysOn/AlwaysOnPanel.swift"
  - "Apps/Shared/Sources/Search/SearchTab*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SearchTabScreen.swift"
  - "Apps/Shared/AccessibilityIDs/AX+SearchTab2.swift"
  - "UITests/iPhone/SearchTabRedesignTests.swift"
  - "Apps/Mac/Sources/Home/**"
  - "Apps/Shared/AccessibilityIDs/AX+Home.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Search.swift"
  - "TranscribeKit/Sources/TranscribeFakes/Seeds+Canvas.swift"
  - "TranscribeKit/Sources/TranscribeFakes/FakeCloud+CanvasSharing.swift"
---

# Home: the timeline, the Now card and Search (redesign of 2026-12-16)

The glass build of 2026-12-19 changed parts of this (the iPhone's Home header, first run and rows, the Now card's glass shell, People's headings and filter, the person page's tiles and Advanced, the Mac's inline naming): `iphone-glass.md`, which wins where it disagrees.

What each tranche actually built (kit and screens, with names, tests and what is not verified) is in `home-timeline-built.md`, split out on 2026-12-16 to keep this file under 40,000 characters. The iPhone tab and screen named Home, and the memoised timeline for smooth scrolling (2026-12-17), are in `home-scroll.md`.

The new home of both apps. On the iPhone a tab bar (Recordings, People, Search, Settings, with the record key in the middle) replaces the Library and its dock; on the Mac one window with Recordings and People in the header replaces the sidebar. Decided 2026-12-16 (Liam: "go with your recommendations"; the lead's `contracts.md` in the project files, decisions 4 and 7). Boards: Main (iPhone home), A2-Now-states, R-iPhone-AlwaysOn, A2-iPhone-Search, A2-Mac. Status: specified 2026-12-16; the timeline (1.1), the Now card (1.2) and Search (1.5) logic and the design kit (1.10) written the same day without a compiler ("Timeline logic as built", "As built (tranche 1.2)", "Search logic as built", `redesign-kit.md`); the Now card's views and the restyled panel written in tranche 2.2 ("As built (tranche 2.2)"); the iPhone home, Search and the Mac home in tranches 2.1, 2.3 and 2.12 (`home-timeline-built.md`). Since the swap of 2026-12-16 (tranche 3.1) it is the only home in every build; what ran and what has not is `redesign-status.md`. Spaces and the switcher are `spaces.md`; People is `people.md`; the transcript and recording screens are `transcript-redesign.md`; Settings is `settings-redesign.md`. What stays from the 2026-11-30 redesign (the record key, tags, Copy, the calm unnamed voices) is `ui-redesign.md`.

### Removed at the swap (2026-12-16)

Tranche 3.1 made this home the only root in every build (the flag is gone: `redesign-skeleton.md`). What moved here from the deleted screens: an empty library shows the full setup card (`ModelsCard`) above the empty message while setup runs or failed (iPhone `HomeView`, Mac `MacTimelineColumn`); "Shared with me" (an accept, People's sender row, the `shared` route, `Router.showSharedWithMe()`) opens Recordings at All with Show → Shared with me (`Router.homeWhoseRequest`; no per-sender filter on the iPhone); a transcript's tag chip opens Search with that tag (`Router.showLibrary(tag:)`, `libraryTagRequest`); the routes `voices` and `voice:<name>` open the People tab and the person (`Router.show(tab:path:)`, `tabRequest`). The update reminder, "Mac audio needs a one-time OK", "Shortcuts need permission" and the audio intro are Now card notices. Group by Tag (⌃⌘G) left the Mac's View menu. The duplicate-voice and update-other-devices banners moved to People (`people.md`).

## Principles kept

- Words first; one home per job; unnamed voices are a finished state; accent blue only for playing, selected, links, the unseen dot, a screen's one primary action and switches (widened 2026-12-16, CLAUDE.md "Design tokens"); record red only for recording; amber only for warnings (`ui-redesign.md` "Principles"). New: one place for what is live or waiting (the Now card), and the list is a timeline you scroll through by day.

## iPhone shell (`Apps/iPhone/Sources/App/TabShell.swift`)

- Tab bar (glass), in order: **Home** (labelled "Recordings" until 2026-12-17, which ran off the screen; `home-scroll.md`), **People**, the record key (centre, label "Start recording"; the existing `RecordKey`, decision 8; 6 bars since the logo of 2026-12-17), **Search**, **Settings**. Ids `tab.recordings`, `tab.people`, `tab.search`, `tab.settings`, `home.recordKey`. The record key starts a recording from any tab; while a recording is minimised it shows the red live strip as today.
- Settings is a tab (no gear button). The old Library's title menu goes; its items move to the ⋯ menu below and to Search.

## Recordings tab (`Apps/Shared/Sources/Home/HomeView.swift`)

Top to bottom (board Main, 390 wide):

1. **Header row:** the space switcher (`spaces.md`) filling the width, then a 44 pt round glass "More" button (⋯, id `home.more`). The ⋯ menu: "Import Audio File…", "Always-On Listening…" (opens the always-on panel, or the consent sheet the first time), and under All only "Show: Everything / Mine / Shared with me" (the Whose choice; default Everything). No large title: the switcher is the title. (Manage Spaces… and Manage Tags… left the ⋯ menu on 2026-12-18 at Liam's request: the switcher's Edit and a space name's menu hold the space options, and Manage Tags is in Search's Tag menu; `spaces.md` "Space options".)
2. **The Now card** (below), when there is something live or waiting. When there is nothing, it is absent and the list starts at the first heading.
3. **The timeline.**

### The timeline (`Features/Timeline.swift`, `TimelineModel`)

- One list from the library and, under All only, the shared copies from `Sharing.store` (a read-only union; nothing is copied; decision 4). Within a space only that space's own recordings show. Newest first by `createdAt` (a shared copy by the time it was recorded, not received).
- **Relative date headings, no grouping choice** (decided 2026-12-17 at Liam's request: "the group by day, week and month and year filter is basically useless… remove it altogether and we just have relative dates for scrolling the list"; this replaces decision 7's Group by Day, Week, Month or Year, its control, its ⋯ and View menu items and `AppSettings.timelineGrouping`, whose stored value is no longer read). Every recording stays in the list.
- Section headings (20 pt bold), newest first, in the user's calendar, locale and first weekday (`TimelineDateSections`): "Today" (a recording dated later, from a clock that runs ahead, too), "Yesterday", each earlier day of this week by name ("Monday"), "Last week" (the rest of the previous calendar week), "Earlier this month" (only when this month has days before last week), then one per month: "November", with the year for another year's months ("December 2025"). A heading shows only when a recording falls under it.
- Every heading shows its count at the right in secondary text ("3"). Headings stick while scrolling. Ids `home.section.<i>`, value the heading.
- Empty: with no recordings at all, "No recordings yet" and "Tap the record button to start. Transcribe works on this iPhone, even offline." (`DeviceCopy` for Mac wording). Inside a space with none: "Nothing in Work yet" and "Recordings with Work people, or made on a device Work files, land here." With Whose → Shared with me and none: "Nothing shared with you yet".

### A row (view `Home/TimelineRowView.swift` over the kit's `TimelineRail`, `TimelineCard`, `PeopleStack`, `InlineAskBar`; model `TimelineRow`; `redesign-kit.md`)

- **Gutter** (58 wide, left of the card): the time ("2:24 pm", 12 pt tabular, secondary); under it the space name (11 pt semibold, secondary) when the list shows All and the recording has a space; under that a 2 pt vertical line in 10 % ink joining the rows. A shared copy shows only its time (decision 4; the board's "Personal" under "Quote for the deck" is wrong). Under "Last week" the time is "Wed 2:24 pm"; under "Earlier this month" and the months, "16 Dec".
- **Card** (white, radius 20, padding 14/16, soft shadow):
  - Line 1: the unseen dot (8 pt accent blue, label "New", only while `hasUnseenResult`) and the title (17 pt semibold, one line), with the duration at the right ("27 min", "1 h 4 min", "45 s"; 13 pt tabular, secondary).
  - Line 2: the preview, 2 lines, 15 pt secondary: the summary's overview when there is one, else the transcript preview (`previewText`).
  - Line 3 (when the recording has speakers): the **people stack** (24 pt discs overlapping by 8: a named person as a filled disc in a tint of their colour with their initial in the colour's dark shade; an unnamed or suggested voice as a dashed disc in its slot colour with "?"; at most 3 discs, then no "+N" disc) and the **people line** (13 pt): "Karan and Liam", "Liam and 1 other", "Karan, Liam and Priya", "Karan, Liam and 2 others", "2 voices" (only unnamed), with the user named as their own name (as the board: "Liam"), people in order of speaking time. Then the recording's tags as chips at the right (12 pt semibold on 6 % ink, radius 10): the primary tag, then "+1" when there are more.
  - **The inline ask** (`Features/RowAsk.swift`): when a speaker in the recording is `suggested` and not answered or discarded, a divider and "Is this Priya?" (15 pt semibold) with "No" (grey pill) and "Yes" (accent pill), both 44 high. One ask per row: the suggested speaker with the most speaking time. Yes runs the existing confirm path (names the speaker, learns as the Name sheet with Remember on), No the existing reject path (stores the negative, leaves "Speaker 2"); the ask then goes, with a toast "Saved as Priya" or "Not Priya" and Undo for 5 s. The ask shows on the home row and in the transcript (the transcript's chip "Priya?"), never as a badge or a count. Ids `home.row.<i>.ask`, `.askYes`, `.askNo`.
  - Processing, waiting, failed and recording rows keep the existing states and copy of `RecordingRow` (`library.card.<i>.status` values new | ready | processing | waiting | failed | recording), drawn in the new card.
- **A shared copy's card** is outlined instead of filled (1.5 pt border in 16 % ink, no fill, no shadow). Its first line is the sender: a 22 pt disc with the sender's initial in the sender's colour (orange for Sam on the board; the sender's linked voice colour when the person is linked to a voice, else slot 1) and "From Sam" in that colour, semibold, then the unseen dot. Then the title and duration, then the preview. No people stack and no tags (the sender's speaker names are in the transcript).
- Tap opens the transcript (iPhone: pushed; Mac: the right pane). Swipe actions (iPhone): leading "Tags", trailing "Move to Space" and "Delete". Context menu (both): Open, Copy, Share…, Tags…, Move to Space ▸, Rename…, Delete…. A shared copy's menu: Open, Copy, Stop Receiving from Sam….
- Ids: `home.timeline`, `home.row.<i>` (value: "recording" or "shared"), `home.row.<i>.title`, `.preview`, `.people`, `.tags`, `.space`, `.unseen`, `home.row.<i>.status` as today's card status.

### The Now card (`Features/NowCard.swift`; view `Home/NowCardView.swift`)

"One place for what is live or waiting. When nothing is, it is not there and the list starts at Today." It replaces: the always-on pill (iPhone) and sidebar chip (Mac), the Library's status capsule (`LibraryStatusSlot`, removed 2026-12-16: setting up, setup failed, importing, iCloud needs a decision, iCloud sync paused), the "Audio now syncs with iCloud" card, the Mac sidebar's update chip, "Mac audio needs a one-time OK" and "Shortcuts need permission". `NowCard.resolve(...)` is one pure function: it returns at most one **main state** and at most one **notice line**.

Main state, the first that applies:

| State | Look | Text | Controls |
|---|---|---|---|
| Recording (minimised) | red card `#C8363C`, white text | "Recording" / "Always-on is paused" when always-on is on, else the source ("Microphone", "Microphone and Mac audio") | the elapsed time "12:04" (17 pt tabular) and a chevron; the whole card opens the recording screen |
| Keep going | ink card | "Keep going" / "1 h 12 min kept" | "Stop and save" (white pill): saves what it kept and stays listening |
| Listening | ink card | "Listening" / "Last 48 min kept on this iPhone" (`DeviceCopy`; "Last 1 h kept…" once full) | "Always-on options" (44 pt round, opens the panel); a row "Save the last" with "5 min", "15 min", "All 48" (equal pills, 44 high; a pill whose span is more than what is kept is hidden; "All N" always shows) |
| Always-on paused | grey card (8 % ink), ink text | the existing `AlwaysOnCopy.status` text: "Paused · Low Power Mode", "Paused while dictating", "Paused · open Transcribe to listen"… | the whole card opens the panel |
| Setting up | white card | "Getting ready on this iPhone" with "60%" at the right, a 4 pt accent progress bar, "You can record now. Recordings are processed when setup finishes." | none |
| Setup failed | white card, amber title | "Speech models couldn't load" / the existing setup failure detail | "Try Again" |
| Importing | white card | "Importing audio…" | none |

When no main state applies but a notice does, the notice shows alone as a white card with the notice's text and chevron.

Notice line (inside the card under a 16 % divider, 15 pt semibold with a leading symbol and trailing chevron; on a white card in ink), the first that applies: "iCloud needs a decision" (opens the iCloud decision), "iCloud sync paused" (opens Settings → iCloud), "Audio now syncs with iCloud" (with "Turn Off" and "OK" in place of the chevron; once per device, as the old card), Mac only: "Update available · 0.8.1" with "See what's new ›" (opens the update window; replaces the sidebar chip), "Mac audio needs a one-time OK" (opens the explainer), "Shortcuts need permission" (opens Settings → Shortcuts).

- Setting up and setup failed show only when the library has recordings, as `LibraryStatusSlot` did (an empty library keeps the full setup card). While both setup and always-on apply, the always-on state is the main state and setup is not shown as a notice (it has its own place in Settings' overview); this is a deliberate simplification: what the user can act on wins.
- Ids: `home.nowCard` (value: recording | keepGoing | listening | paused | settingUp | setupFailed | importing | notice), `home.nowCard.options`, `home.nowCard.save5`, `.save15`, `.saveAll`, `.stopAndSave`, `.tryAgain`, `home.nowCard.notice` (value: syncQuestion | syncPaused | audioSyncIntro | update | macAudioOK | shortcuts), `home.nowCard.noticeOK`, `home.nowCard.noticeTurnOff`.
- Saving from the card makes the same recording and toast as the panel's buttons (`always-on.md`).

### The always-on panel (R-iPhone-AlwaysOn; `AlwaysOn/AlwaysOnPanel.swift`)

A sheet over home (iPhone; a popover from the card on the Mac): title "Always-on" with a Close button; "Listening · last 48 min"; buttons "Last 5 min", "Last 15 min", "All 48 min"; a row "Last [10] min" with Save (the existing custom save and its hints); "Keep going" switch; footnote "Nothing is deleted while this is on. Turning it off saves everything it kept as a recording. Every 3 hours, and after a break of an hour or more, it saves a recording and carries on."; "Recordings saved while Transcribe is in the background are transcribed when you open it."; "Turn Off Always-On" (red text). Wording is the existing `AlwaysOnCopy`; only the layout changes. Existing ids of the panel stay.

## Search (iPhone tab, A2-iPhone-Search; `Search/SearchTabView.swift`)

- Title "Search". The search field sits at the bottom above the tab bar (iOS search tab), placeholder "Search words, people, tags, dates" (label "Search recordings").
- Before typing, sections of tappable pills, each adding a filter chip to the field: **Spaces** (in space order), **People** (named voices, disc and name, ordered by recordings in the last 30 days, the user last), **Tags** with "Manage tags…" at the right of the heading, **When** ("Today", "Yesterday", "Last 7 days", "Last 30 days", "Month ▾", "Time of day ▾", "Custom range…", the existing date filters), **Whose** ("Mine", "Shared with me"). The space selected in the switcher is a filter chip when Search opens.
- Results are timeline rows under the home's relative headings (2026-12-17; they were grouped by Day), newest first, with the matched words highlighted in the preview (the existing search highlighting). Shared copies are in the results unless Whose → Mine, and are never matched by a Spaces filter.
- Ids: the existing `search.*` ids, plus `search.space.<i>`, `search.whose.mine`, `search.whose.shared`, `search.manageTags`.

## Mac home (A2-Mac; `Apps/Mac/Sources/Home/`)

- **Header** (one row): the Sections control "Recordings | People" (segmented, ids `mac.home.recordings`, `mac.home.people`; ⌘1 and ⌘2), the search field (placeholder "Search words, people, tags, dates", max 560 wide) with four menus inside it: "Person ▾", "Tag ▾", "When ▾", "Whose ▾" (the existing Mac search menus plus Whose), then a Settings button (gear, label "Settings", ⌘,).
- **Left column** (384 wide): the space switcher; the Now card (Mac sizes: the Save pills 28 high); the timeline as on the iPhone (the gutter, the cards, the inline ask). At the bottom, over a fade, the record control: the record key (58 pt) and "New Recording" with the source under it ("Microphone and Mac audio ▾", the menu that chooses the source, `mac-audio.md`) in one glass capsule; under it the privacy footer as a button ("Transcribed on-device · synced with iCloud", `SyncCopy.footer`; it opens Settings → iCloud).
- **Right pane:** the selected recording's transcript (`transcript-redesign.md`), white, radius 18, inset 12. With nothing selected: "Select a recording".
- The old sidebar's Tags section, Shared with me list and chips go: tags are in Search's Tag menu and Manage Tags…, shared copies in the timeline under All and in Whose, the chips in the Now card. View menu: "Manage Spaces…", "Manage Tags…" (Group by ▸ and ⌃⌘1 to ⌃⌘4 went on 2026-12-17).
- Ids: `mac.home`, `mac.home.search`, `mac.home.menu.person|tag|when|whose`, `mac.home.settings`, `mac.home.recordControl`, `mac.home.source`, `mac.home.footer`; the timeline and Now card ids as on the iPhone.

## Seed (`TRANSCRIBE_SEED=canvas`)

`Seeds+Canvas.swift` builds the boards' library, dated from the run's clock (use `TRANSCRIBE_NOW`, an ISO 8601 time with its offset, for stable screenshots, e.g. `TRANSCRIBE_NOW=2026-12-16T15:30:00+11:00`), with the fake engine (`-useFakeEngine`):

- Voices: Liam (the user, green), Karan (cyan; 5 samples in two groups, "Close" on the iPhone and three heard through Mac audio), Priya (purple; "Needs a new sample"), Mei (red), Sam (orange).
- Spaces Work, Personal, Footy club, Renovation (in that order) and tags Clients, Health, Home, Ideas; Work's rules name the MacBook Pro.
- Recordings: "Physio appointment" today 2:24 pm, 27 min, Personal (by hand), tag Health, new, Liam and an unnamed voice suggested as Priya ("Is this Priya?"); "Site handover with Karan" yesterday 4:10 pm, 42 min, Work, tag Clients, the transcript boards' turns and summary; "Weekly sync" yesterday 11:30 am, 1 h 4 min, Work, with an unnamed Speaker 4; "Kitchen tiles with Sam" yesterday 9:05 am, Renovation, tag Home; "Footy club committee" six days ago 7:30 pm, Footy club (by hand), with an unnamed Speaker 3. All summaries by "qwen3:14b" on "MacBook Pro".
- People you share with: Sam (linked to his voice; all of Work at the transcript level and the site handover at the summary level) and Dana (nothing shared).
- The shared copy "Quote for the deck" from Sam (today 11:05 am, 18 min) and Sam's accepted state exist only in a UI-test run: `-uiTesting -useFakeEngine` with `TRANSCRIBE_SEED=canvas` and `TRANSCRIBE_SHARING=canvas` (sharing scenarios are read only with `-uiTesting`, whose stores are in memory).
- Differences from the boards, kept on purpose: speaking times are the scripts' own (the Name board's "spoke for 0:13" is longer here); Karan's short Mac sample is 10.4 s of speech in a 6 s clip (an automatic sample needs 10 s); "In N recordings" counts are what the seed holds, not the boards' 61, 12, 9; Karan has no contact ("Northside Build" is release 2); Sam has shared one copy, not two.

## Tests (to write with the logic)

- `TimelineModelTests`: the union under All only, the sections and their gutter, counts, shared copies' gutter without a space, Whose. `TimelineDateSectionsTests`: the headings' boundaries at midnight, the week's first day (en_AU, en_US), a month that began this week or last, the year's end and a daylight-saving day.
- `NowCardTests` (written, tranche 1.2; not yet run): every row of the table, its wording and order, every always-on status, the notice order and the Mac-only notices, setup hidden for an empty library, saving, and the Save pills at the buffer's edges through the real `SaveChoices.resolve`.
- `RowAskTests`: which speaker is asked, discarded and answered speakers skipped, Yes and No reaching the existing confirm and reject.
- `SearchWhoseTests`, `SearchSpacesTests`, `SearchTabQueryTests`, `SearchTabModelTests`: written ("Search logic as built").
- UI tests (tranche 3.2 and 3.3) on the canvas seed: the home rows, the Now card states through the always-on fakes, Search's sections.

## Not yet verified

- All of it is built (`home-timeline-built.md`) and tested with fakes only. The kit passed `swift test` and both apps built at gate G2, before the swap; the iPhone home, Search and People were seen only in G2's simulator screenshots (canvas seed, `design/redesign-shots/G2/`); the Mac home has not been looked at. The swap and tranche 3b's changes have not compiled yet (G3 running), and no UI test of these screens has run (`redesign-status.md`). Nothing has run on a real device, with the real engine or against real iCloud.
- Open: whether "Show: Everything / Mine / Shared with me" in the ⋯ menu is wanted on home, or Whose stays in Search only (built as specified until Liam says otherwise).
