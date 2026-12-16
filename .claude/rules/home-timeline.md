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
  - "TranscribeKit/Sources/TranscribeKit/Features/LibraryStatusSlot.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/NowCard*.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/Timeline*.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/PeopleStack*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*Timeline*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*NowCard*.swift"
  - "Apps/iPhone/Sources/App/TabShell.swift"
  - "Apps/Shared/Sources/Home/**"
  - "Apps/Shared/Sources/AlwaysOn/AlwaysOnPanel.swift"
  - "Apps/Shared/Sources/Search/SearchTabView.swift"
  - "Apps/Mac/Sources/Home/**"
  - "Apps/Shared/AccessibilityIDs/AX+Home.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Search.swift"
  - "TranscribeKit/Sources/TranscribeFakes/Seeds+Canvas.swift"
  - "TranscribeKit/Sources/TranscribeFakes/FakeCloud+CanvasSharing.swift"
---

# Home: the timeline, the Now card and Search (redesign of 2026-12-16)

The new home of both apps. On the iPhone a tab bar (Recordings, People, Search, Settings, with the record key in the middle) replaces the Library and its dock; on the Mac one window with Recordings and People in the header replaces the sidebar. Decided 2026-12-16 (Liam: "go with your recommendations"; the lead's `contracts.md` in the project files, decisions 4 and 7). Boards: Main (iPhone home), A2-Now-states, R-iPhone-AlwaysOn, A2-iPhone-Search, A2-Mac. Status: specified 2026-12-16; the timeline (1.1), the Now card (1.2) and Search (1.5) logic and the design kit (1.10) written the same day without a compiler ("Timeline logic as built", "As built (tranche 1.2)", "Search logic as built", `redesign-kit.md`); the Now card's views and the restyled panel written in tranche 2.2 ("As built (tranche 2.2)"); the other screens not built (tranche 2.1, 2.3 and 2.12). It is built beside the old Library behind `-newHome` (LaunchConfig, lead) until the swap (tranche 3.1). Spaces and the switcher are `spaces.md`; People is `people.md`; the transcript and recording screens are `transcript-redesign.md`; Settings is `settings-redesign.md`. What stays from the 2026-11-30 redesign (the record key, tags, Copy, the calm unnamed voices) is `ui-redesign.md`.

## Principles kept

- Words first; one home per job; unnamed voices are a finished state; accent blue only for playing, selected, links and the unseen dot; record red only for recording; amber only for warnings (`ui-redesign.md` "Principles"). New: one place for what is live or waiting (the Now card), and the list is a timeline you scroll through by day.

## iPhone shell (`Apps/iPhone/Sources/App/TabShell.swift`)

- Tab bar (glass), in order: **Recordings**, **People**, the record key (centre, label "Start recording"; the existing `RecordKey`, 7 bars, decision 8), **Search**, **Settings**. Ids `tab.recordings`, `tab.people`, `tab.search`, `tab.settings`, `home.recordKey`. The record key starts a recording from any tab; while a recording is minimised it shows the red live strip as today.
- Settings is a tab (no gear button). The old Library's title menu goes; its items move to the ⋯ menu below and to Search.

## Recordings tab (`Apps/Shared/Sources/Home/HomeView.swift`)

Top to bottom (board Main, 390 wide):

1. **Header row:** the space switcher (`spaces.md`) filling the width, then a 44 pt round glass "More" button (⋯, id `home.more`). The ⋯ menu: "Import Audio File…", "Always-On Listening…" (opens the always-on panel, or the consent sheet the first time), "Manage Spaces…", "Manage Tags…", and under All only "Show: Everything / Mine / Shared with me" (the Whose choice; default Everything). No large title: the switcher is the title.
2. **The Now card** (below), when there is something live or waiting. When there is nothing, it is absent and the list starts at the first heading.
3. **The timeline.**

### The timeline (`Features/Timeline.swift`, `TimelineModel`)

- One list from the library and, under All only, the shared copies from `Sharing.store` (a read-only union; nothing is copied; decision 4). Within a space only that space's own recordings show. Newest first by `createdAt` (a shared copy by the time it was recorded, not received).
- **Grouping (decision 7): Day, Week, Month or Year** is how the list is grouped, never a filter: every recording stays in the list. A segmented control "Group by" sits at the right of the first section's heading only (ids `home.groupBy`, `home.groupBy.day|week|month|year`), remembered per device (`AppSettings.timelineGrouping`, default Day, never synced).
- Section headings (20 pt bold): Day: "Today", "Yesterday", then "Thu 10 Dec", with the year added when it is not this year ("Thu 4 Dec 2025"); the boards' "Thu 10 Dec · 18 min" uses the same date form. Week: "This week", "Last week", then "7–13 Dec" (Monday to Sunday by the locale's first weekday). Month: "December", then "November", with the year when not this year ("December 2025"). Year: "2026", "2025".
- Each heading but the first shows its count at the right in secondary text ("3"); the first shows the Group by control instead. Headings stick while scrolling. Ids `home.section.<i>`, value the heading.
- Empty: with no recordings at all, "No recordings yet" and "Tap the record button to start. Transcribe works on this iPhone, even offline." (`DeviceCopy` for Mac wording). Inside a space with none: "Nothing in Work yet" and "Recordings with Work people, or made on a device Work files, land here." With Whose → Shared with me and none: "Nothing shared with you yet".

### A row (view `Home/TimelineRowView.swift` over the kit's `TimelineRail`, `TimelineCard`, `PeopleStack`, `InlineAskBar`; model `TimelineRow`; `redesign-kit.md`)

- **Gutter** (58 wide, left of the card): the time ("2:24 pm", 12 pt tabular, secondary); under it the space name (11 pt semibold, secondary) when the list shows All and the recording has a space; under that a 2 pt vertical line in 10 % ink joining the rows. A shared copy shows only its time (decision 4; the board's "Personal" under "Quote for the deck" is wrong). In Week, Month and Year grouping the time becomes "Wed 2:24 pm", "16 Dec", "16 Dec" respectively.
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

"One place for what is live or waiting. When nothing is, it is not there and the list starts at Today." It replaces: the always-on pill (iPhone) and sidebar chip (Mac), the Library's status capsule (`LibraryStatusSlot`: setting up, setup failed, importing, iCloud needs a decision, iCloud sync paused), the "Audio now syncs with iCloud" card, the Mac sidebar's update chip, "Mac audio needs a one-time OK" and "Shortcuts need permission". `NowCard.resolve(...)` is one pure function: it returns at most one **main state** and at most one **notice line**.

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

- Setting up and setup failed show only when the library has recordings, as `LibraryStatusSlot` does (an empty library keeps the full setup card). While both setup and always-on apply, the always-on state is the main state and setup is not shown as a notice (it has its own place in Settings' overview); this is a deliberate simplification: what the user can act on wins.
- Ids: `home.nowCard` (value: recording | keepGoing | listening | paused | settingUp | setupFailed | importing | notice), `home.nowCard.options`, `home.nowCard.save5`, `.save15`, `.saveAll`, `.stopAndSave`, `.tryAgain`, `home.nowCard.notice` (value: syncQuestion | syncPaused | audioSyncIntro | update | macAudioOK | shortcuts), `home.nowCard.noticeOK`, `home.nowCard.noticeTurnOff`.
- Saving from the card makes the same recording and toast as the panel's buttons (`always-on.md`).

#### As built (tranche 1.2, 2026-12-16; kit only, written without a compiler, `NowCardTests`)

- `NowCard.resolve(_ input: NowCard.Input) -> NowCard` (`main`, `notice`, `isSaving`, `platform`). The view fills `Input` from the environment; `input.readAlwaysOn(env.alwaysOn, enabled: settings.alwaysOn)` and `input.readSetup(env.models, isLaunched:)` (both `@MainActor`, call `readSetup` again on the view's own timer for the percent) fill those parts; the rest are plain flags: `libraryIsEmpty`, `recordingActive` (`recorder.isActive`), `recordingMinimised`, `recordingElapsed`, `recordingPaused`, `recordingSources`, `isImporting`, `hasSyncQuestion` (`SyncQuestion(status) != nil`, sync on), `syncPaused`, `audioSyncIntroDue` (`AudioSync.introPending`), Mac only `updateVersion` (`AppUpdater.pendingVersion`), `macAudioNeedsOK` (`macAudioAvailable && settings.macAudioNeedsOK`), `shortcutsNeedPermission` (`MacShortcuts.showsPermissionNote`). `Input` differs from the skeleton: `alwaysOnListening`, `alwaysOnPausedText` and `bufferMinutes` became `alwaysOnStatus`, `bufferedSeconds`, `saveChoices` and `alwaysOnSaving`, so the wording is decided here, not in the view.
- Main order: minimised recording; always-on while its setting is on (Keep going, listening, else the grey card); setup failed, then setting up (both only with recordings); importing. A failure wins over setting up, as in `LibraryStatusSlot`. Every always-on status has a home: paused and waiting for the user show `AlwaysOnCopy.status`; starting (and `.off` while the setting is on, the moment before the controller catches up) shows "Always-on is starting…"; unavailable shows `AlwaysOnCopy.unavailableFootnote` ("This Mac has no built-in microphone, so always-on can't run here."). All three are `.alwaysOnPaused(reason:)` (value `paused`), so the skeleton's cases and `NowCardView`'s switch stay as they were. A recording whose screen is up is not the card: on the Mac always-on then shows "Paused while recording", as the sidebar chip did.
- Recording: "Recording" or "Recording paused"; detail "Always-on is paused" while always-on is on and not unavailable, else on the Mac the source (`RecordingSourceCopy.title`), on the iPhone nothing (it records the microphone only); trailing `DisplayFormat.duration` ("12:04", "1:02:03"); the card opens the recording.
- Listening: minutes = All's N when the save choices have one (so "Last 48 min kept" and "All 48" agree), 60 once full, else the reach rounded; detail "Last 48 min kept on this iPhone", "Last 1 h kept on this Mac", "Under 1 min kept on this iPhone". Pills (`NowCard.saves`, from `AlwaysOnController.saveChoiceValues`, the panel's own choices, so a pill saves exactly what the panel would): "5 min" and "15 min" when offered and shorter than everything kept (at exactly 5 min kept "5 min" would equal "All 5" and is left out), then "All N" ("All 60" for a full buffer's last hour); none under 3 s heard. Ids from `NowCardSave.Slot.rawValue` (`save5`, `save15`, `saveAll`). The options button opens the panel. While a save is written (`isSaving`) the detail reads "Saving…" and `savesEnabled` is false (listening and Keep going).
- Keep going: "Keep going" / "1 h 12 min kept" ("Under 1 min kept"); "Stop and save" is `setKeepGoing(false)`; the card opens the panel.
- Setting up: `DeviceCopy.setupHeadline` with the percent rounded down at the right and `setupRecordNow` under the bar; at 100 % "Ready on this iPhone" and no percent. Setup failed: an empty detail reads `ModelManager.Copy.loadFailed`; "Try Again".
- Notices: sync question, sync paused, audio intro on both; then Mac only, update and Mac audio OK (both hidden while any recording runs, as their sidebar lines were), shortcuts. Sync notices also show under a recording card. Copy: `NowCardNotice.title`, `linkTitle` ("See what's new"), `offersTurnOffAndOK`, `target` (`NowCardTarget`), accessibility label and hint (the update's are `UpdateCopy`'s).
- Accessibility labels: "Always-on is listening. Last 48 minutes kept on this iPhone.", "Keep going is on. 1 hour 12 minutes kept.", "Recording, 12 minutes 4 seconds. Always-on is paused.", "Always-on. Paused · Low Power Mode", "Getting ready on this iPhone, 60%"; pills "Save the last 5 minutes", "Save all 48 minutes", "Save the last hour".
- New wording only here (`NowCardCopy`): "Recording paused", "Always-on is starting…", "Under 1 min kept", the accessibility sentences. The sync and setup titles duplicate `LibraryStatus`'s until the swap deletes it.

#### As built (tranche 2.2, 2026-12-16; written without a compiler, not yet built or run)

- Views: `Home/NowCardView.swift` (`NowCardView()` reads the app; `NowCardView(card:)` draws a fixed card with no actions), `Home/NowCardContent.swift` (`NowCardContent(card:actions:)`, `NowCardActions`, `NowCardMark`, `NowText`), `Home/NowCardPresenter.swift` (`NowCardPresenter.shared` with `alwaysOnPanelOpen` and `openAlwaysOnPanel()`, the environment value `homeIsImporting`, `View.homeAlwaysOnToast()`). The input comes from the kit's `NowCard.Input.current(_:app:)` (`Features/NowCard+Environment.swift`, `NowCardEnvironmentTests`): `AppState` carries what `AppEnvironment` does not (library empty, the recording screen up, an import, the Mac's update, Mac audio and shortcut state); `readRecorder` (a recording is the card only while its screen is down; starting and stopping count as running), `readSync` (nothing about iCloud with sync off; the question for another account or many missing items, as `SyncQuestion`), `readMac` (iPhone clears the Mac notices; Mac audio OK only where Mac audio can be recorded).
- Actions are the old screens' calls: the pills `alwaysOn.save(_:)`, Stop and save `setKeepGoing(false)`, Try Again `models.retry()`, the recording card `router.presentRecording()`, the iCloud decision `SyncQuestionSheet` (else Settings → iCloud: the iPhone pushes `.settingsPage(.icloud)`, the Mac sets `MacSettingsNavigator.tab` and opens Settings), the update line `AppUpdater.checkForUpdates()` (disabled while Sparkle cannot act, as the chip), Mac audio `MacRecordingStarter.explainWithoutRecording()`, shortcuts `MacShortcuts.showShortcutSettings()`, the audio intro `AudioSync.dismissIntro(turnOff:)` with its upload line (`SyncCopy.audioIntroBody`) kept under the title.
- The panel: an iPhone sheet bound to `NowCardPresenter.alwaysOnPanelOpen` (Open in its toast shows the transcript); a Mac popover from the card (trailing arrow) bound to `MacSelection.alwaysOnPanelOpen`, which `MacRootView`'s toast host already reads; the presenter's flag is only a request there. Both flags clear when the card goes or always-on turns off. The card is one child (a `TimelineView` that ticks every 0.5 s only while setup shows its percent, else hourly), so the sheet survives a change of state. The buffer is refreshed once when always-on turns on; the panel keeps its own 15 s refresh.
- Home's toast: `homeAlwaysOnToast()` (iPhone; nothing on the Mac, whose root hosts it), quiet while the panel is open. HomeView or TabShell (2.1) applies it and sets `homeIsImporting`; the ⋯ menu's "Always-On Listening…" calls `openAlwaysOnPanel()` while always-on is on.
- The leading mark is the board's six bars (3 wide, 2 apart, heights 6.1 to 26 in 34 × 28; Mac 0.75), prism on ink, white on red, secondary on grey. The setup bar is a 4 pt capsule (divider track, accent fill). The notice symbol is amber only on the two iCloud lines, accent on the update line.
- New ids (`AX+NowCard2.swift`): `home.nowCard.heading` (the two lines; on setting up, one element with the detail), `home.nowCard.open` (the part that opens something: the red card, the grey card, Keep going's heading; label the card's sentence).
- The panel (R-iPhone-AlwaysOn) restyled in place: 22 pt title and a 32 pt Close in 6 % ink; the status line 15 pt; the save buttons equal widths on accent fill (48 high, radius 16; two rows of two when four don't fit); one list card with "Last [ 10 ] min" (56 × 36 field, a 16 % outline, Save as an accent pill) and the Keep going switch (52 high); the footnotes as `ListFootnote`; a card with "Turn Off Always-On" in red at the leading edge; the sheet on `DS.Colour.ground` (the board's #F7F8FA is close). Wording, behaviour, detents, the Mac's 340 width and every `AX.AlwaysOn` id are unchanged; Keep going is still a `Toggle` with `alwaysOn.keepGoing`.
- UI tests: `UITests/iPhone/NowCardRedesignTests.swift` (`-newHome`, `empty` seed, real clock): no card when nothing is live; listening with its pills and a save's toast; options → panel → Keep going → Stop and save; the Low Power Mode card opening the panel. They need 2.1's home to place `NowCardView()` and host the toast.
- Not yet verified: none of it compiled; the card's container `accessibilityValue` reaching XCUITest (as `home.nowCard`'s value); `@Query` with `fetchLimit` in the card; the popover anchored to the whole card on the Mac and its flag hand-off; the sheet's `presentationBackground` with the redesign's glass; the four save buttons' fallback grid at large text; the Mac-only types (`AppUpdater`, `MacRecordingStarter`, `MacShortcuts`, `MacSettingsNavigator`, `MacSelection`) used from a shared file under `#if os(macOS)` (both apps compile `Apps/Shared` as the module `Transcribe`, so they resolve only in the Mac target); the dark cards' colours on screen.

### The always-on panel (R-iPhone-AlwaysOn; `AlwaysOn/AlwaysOnPanel.swift`)

A sheet over home (iPhone; a popover from the card on the Mac): title "Always-on" with a Close button; "Listening · last 48 min"; buttons "Last 5 min", "Last 15 min", "All 48 min"; a row "Last [10] min" with Save (the existing custom save and its hints); "Keep going" switch; footnote "Nothing is deleted while this is on. Turning it off saves everything it kept as a recording. Every 3 hours, and after a break of an hour or more, it saves a recording and carries on."; "Recordings saved while Transcribe is in the background are transcribed when you open it."; "Turn Off Always-On" (red text). Wording is the existing `AlwaysOnCopy`; only the layout changes. Existing ids of the panel stay.

## Search (iPhone tab, A2-iPhone-Search; `Search/SearchTabView.swift`)

- Title "Search". The search field sits at the bottom above the tab bar (iOS search tab), placeholder "Search words, people, tags, dates" (label "Search recordings").
- Before typing, sections of tappable pills, each adding a filter chip to the field: **Spaces** (in space order), **People** (named voices, disc and name, ordered by recordings in the last 30 days, the user last), **Tags** with "Manage tags…" at the right of the heading, **When** ("Today", "Yesterday", "Last 7 days", "Last 30 days", "Month ▾", "Time of day ▾", "Custom range…", the existing date filters), **Whose** ("Mine", "Shared with me"). The space selected in the switcher is a filter chip when Search opens.
- Results are timeline rows grouped by Day, newest first, with the matched words highlighted in the preview (the existing search highlighting). Shared copies are in the results unless Whose → Mine, and are never matched by a Spaces filter.
- Ids: the existing `search.*` ids, plus `search.space.<i>`, `search.whose.mine`, `search.whose.shared`, `search.manageTags`.

### Search logic as built (tranche 1.5, 2026-12-16; no compiler, not yet run)

- `Features/SearchWhose.swift`: `SearchWhose` (= `WhoseFilter`; `.all` is "Everything"), `includes(isShared:)`, `title`, `slug` (`everything`, `mine`, `shared`), `searchPills` ([mine, sharedWithMe]), `menuChoices` ([all, mine, sharedWithMe]); `SearchSpaces.matches(spaceID:isShared:selected:)`: empty selection keeps all; a shared copy never matches a space; an own recording matches when its space is any chosen one (no space, or a space not here, matches none).
- `Features/SearchSpaces+Spaces.swift`: `SearchTabFilter` (`.space(UUID)`, `.whose(WhoseFilter)`, `.library(SearchFilter)`; `Kind` space, person, tag, when, whose), `SearchTabChip`, and `SearchTabQuery` (`library: LibraryQuery`, `spaceIDs`, `whose`). The Library's `SearchFilter`/`LibraryQuery` are wrapped, not changed. `opening(selectedSpace:)` is the switcher's preset; `toggle` adds or removes (Whose is a choice of one; `.whose(.all)` clears it); `chips(spaces:people:tags:environment:)` in board order (spaces in switcher order, then people, tags, date, time, then Whose; a gone space reads "Unknown space"); `removeLastChip`, `clearAll`, `pruned`. Results: `ownResults(_:tags:profiles:spaceNames:environment:)` (`@MainActor`: `LibraryQuery.apply`, then the spaces; with `spaceNames` the keyword also finds a recording by its space's name, as by a tag's; pass tags of kind tag only), `sharedResults(_:environment:)` and `items(own:shared:)` (newest first, for `TimelineModel.sections(… grouping: .day, scope: .all …)`). `admitsShared` is false under Whose → Mine and whenever a space, person or tag is chosen (a copy has no space, no tags and names no voice of the user's: speaker names are text only); When filters a copy by when it was recorded (Night as the Library's). `SearchTabCopy` holds the words (section titles, "Manage tags…", `noResults(keyword:chips:)` with "Nothing shared with you yet" for Shared with me alone).
- `Features/SearchShared+Spaces.swift`: `SearchSharedCopy` (the `SharedItem`, sender name, transcript text, `searchText` = title, transcript, the sent speaker names and the sender's name; `excerpt(keyword:)` within one turn; `timelineItem`); `make(_ sections:copies:)` reads `Sharing.store`'s `SharedCopy` rows (decodes each transcript once: build it when the store changes, never per keystroke). Read only; nothing is copied.
- `Features/SearchSuggestions+Spaces.swift`: `SearchTabSuggestions.make(for:query:spaces:spaceCounts:people:tags:environment:limit:)` (`SearchSuggestions.make` with each space not chosen ranked as a tag; "Space, Work, 3 recordings"), `SearchTabSuggestion` (`kindName`), `SearchTabQuery.accept(_:)`.
- `Features/SearchTabModel.swift`: `SearchTabModel.sections(query:spaces:people:tags:months:environment:peopleLimit:)` → `[SearchTabSection]` (Spaces and People left out when empty; Tags with `showsManageTags` and "No tags yet"; When; Whose), each with `SearchPill`s (`action` `.toggle(filter)`, `.menu([SearchMenuItem])` for Month ▾ and Time of day ▾, `.customRange`; `isSelected`; a chosen month, time or range names itself on its pill: "Nov 2026", "Evening", "12–18 Nov"). People: `peopleLimit` 5, the rest in `more`; order `orderedPeople`: recordings in the last 30 days, then the newest recording, then name; the user last. `macMenus(query:people:tags:months:environment:)` gives the Mac's Person ▾, Tag ▾ (the view adds "Manage Tags…"), When ▾ (the When pills) and Whose ▾ (Everything, Mine, Shared with me). Store readers (`@MainActor`): `people(_:environment:)` (named or auto-labelled speakers only) and `tags(_:recordings:)` (never a space). `dateSlug(_:)` as the old `SearchCopy.slug`.
- Time of day keeps the Library search's buckets (`TimeOfDay`): morning 5–12, afternoon 12–17, evening 17–22, night 22–5 (with a date, that day's night).
- On the Mac the header has no Spaces menu: the view puts the switcher's selection in `spaceIDs` (and keeps it in step).
- Tests: `SearchWhoseTests`, `SearchTabQueryTests` (chips, toggles, shared copies with and without filters, When on copies, excerpts, the merge, the empty line), `SearchSpacesTests` (on the `library` seed with two spaces: the space chip, combinations, Whose, the keyword finding a space by name, `people`, `tags`), `SearchTabModelTests` (sections, People order and More, pills' state, When menus, the Mac menus, space suggestions).

## Screens as built (tranche 2.1, 2026-12-16; written without a compiler, never built or run)

- **`TabShell`** draws its own bar, not `TabView` (the record key cannot live in a system tab item): a 64 pt glass capsule inset 16 with the four tabs (ink when selected, secondary otherwise) and the 84 pt `RecordKey` centred over it, over a 150 pt fade to the ground. Each tab is a `NavigationStack` made the first time the tab is chosen and kept (hidden ones at opacity 0), so a tab keeps its scroll and its path: the selected stack follows `Router.path`, the others keep theirs in `TabPaths` (kit, `HomeScreenModel.swift`); choosing the tab on screen pops it to its root. The bar hides while the selected stack's top is a transcript or a shared transcript, and ignores the keyboard. The key records as the Library's key does (haptics, `MicDeniedSheet` whose "Import instead" opens home's file picker, the "Can't record" alert); while a recording runs it is the live red key ("Show recording"), not the live strip (196 pt would not fit between the tabs; the Now card shows the minimised recording). No touch-and-hold menu on the key (its items are in the ⋯ menu). Ids: `tab.shell`, `tab.bar`, `tab.<name>` on the tab buttons, `home.recordKey`.
- **`HomeView(onOpen:selectedItemID:)`** (both default nil; `HomeView()` pushes on the router; the Mac passes its own to fill the right pane): the switcher and ⋯ in a top inset over the ground, the navigation bar hidden (its title "Recordings" kept for back buttons), then a plain `List`: `NowCardView()`, the empty state (`home.empty`) or the sections with sticky headings (the first with Group by, the others their count). The rows are rebuilt in `body` from `@Query` (recordings, tags, voices) and `env.sharedWithMe?.sections()`; the ask's candidates are the ready recording's speakers not dismissed on this device (`AskDismissals`), named from the voices. Show is `@State` (the session only) and resets to Everything in a space. ⋯ menu (`HomeScreen.moreItems`): Import Audio File… (`HomeImport.shared`, whose `isImporting` the Now card reads), Always-On Listening… (`HomeScreen.alwaysOnAction`: the panel, the consent sheet, or turn on then the panel; left out when always-on cannot run), Manage Spaces…, Manage Tags…, Group By ▸ and, under All, Show ▸. Pull to sync as the Library's. Ids `home.more.*`.
- **The ask** answers through `RowAsk.answer`; the toast (`home.askToast`, `HomeToastHost`, announced to VoiceOver) says "Saved as Priya" (only when the naming went through) or "Not Priya". **No Undo** (the 2.1 brief overrides "Undo for 5 s" above; `home.askUndo` is unused): a wrong Yes is fixed on the transcript.
- **Rows** (`TimelineRowView(row:index:recording:chip:tagNames:showsLine:isSelected:onOpen:onAsk:accessibilityActions:)`; `init(row:index:)` stays): line 3 shows the live status (`LibraryRowStatus.make`, `RecordingRow`'s words, ring and dot) instead of the people while not ready; the ask only on a ready row. VoiceOver: one summary element over the title line (`home.row.<i>.status`, label `accessibilitySummary` plus the status text, value the status or `shared`, the menu's actions as custom actions), inside `home.row.<i>.unseen` while new; the overview is its own element (`.preview`); the people line and tags carry `.people`, `.tags` but are hidden from VoiceOver (the summary reads them).
- **Row actions** (`HomeRowActions`, `HomeSharedRowActions`): menu Open, Copy (ready with words), Share… (the share sheet, while a share transport exists), Tags… (the picker), Move to Space ▸ (checkmarks; "No Space" last; by hand: `moveRecording(_:toSpace:)`), Rename… (opens the transcript and its title field, as the Library's), Delete… (confirmation with the sharing suffix); nothing while capturing or gone. Swipes (iPhone, off under VoiceOver and Switch Control): leading Tags, trailing Delete and Move to Space (a dialog of spaces). Shared copy: Open (marks it seen), Copy (transcript levels), Stop Receiving from Sam… (confirm; leaves every zone of that sender). Ids `home.rowMenu.*`, `home.row.<i>.swipe.*`, `home.moveDialog.*`, `home.deleteConfirm`, `home.leaveConfirm` (`AX+Home2.swift`).
- UI tests: `UITests/iPhone/HomeRedesignTests.swift` (6; canvas seed, `-newHome`, 2026-12-16 3:30 pm): the shell and first rows, Group by Week, the ask's Yes and toast, Work's two rows, the shared copy and Show → Mine, a transcript hiding the bar and tabs keeping their stacks. Kit: `HomeScreenModelTests`.
- Not handled yet (lead): `Router.libraryTagRequest` (a transcript's "Show recordings tagged…") and Manage Spaces' "No space" row (`TimelineScope.noSpace`) have no way into home; routes set by launch routing and accepts land on the selected tab; a shared copy's sender colour (`senderSlots`) is always slot 1 (nothing maps an owner key to a linked voice yet).

## Mac home (A2-Mac; `Apps/Mac/Sources/Home/`)

- **Header** (one row): the Sections control "Recordings | People" (segmented, ids `mac.home.recordings`, `mac.home.people`; ⌘1 and ⌘2), the search field (placeholder "Search words, people, tags, dates", max 560 wide) with four menus inside it: "Person ▾", "Tag ▾", "When ▾", "Whose ▾" (the existing Mac search menus plus Whose), then a Settings button (gear, label "Settings", ⌘,).
- **Left column** (384 wide): the space switcher; the Now card (Mac sizes: the Save pills 28 high); the timeline as on the iPhone (the gutter, the cards, the inline ask). At the bottom, over a fade, the record control: the record key (58 pt) and "New Recording" with the source under it ("Microphone and Mac audio ▾", the menu that chooses the source, `mac-audio.md`) in one glass capsule; under it the privacy footer as a button ("Transcribed on-device · synced with iCloud", `SyncCopy.footer`; it opens Settings → iCloud).
- **Right pane:** the selected recording's transcript (`transcript-redesign.md`), white, radius 18, inset 12. With nothing selected: "Select a recording".
- The old sidebar's Tags section, Shared with me list and chips go: tags are in Search's Tag menu and Manage Tags…, shared copies in the timeline under All and in Whose, the chips in the Now card. View menu: "Group by ▸ Day / Week / Month / Year" (⌃⌘1 to ⌃⌘4), "Manage Spaces…", "Manage Tags…".
- Ids: `mac.home`, `mac.home.search`, `mac.home.menu.person|tag|when|whose`, `mac.home.settings`, `mac.home.recordControl`, `mac.home.source`, `mac.home.footer`; the timeline and Now card ids as on the iPhone.

## Seed (`TRANSCRIBE_SEED=canvas`)

`Seeds+Canvas.swift` builds the boards' library, dated from the run's clock (use `TRANSCRIBE_NOW`, an ISO 8601 time with its offset, for stable screenshots, e.g. `TRANSCRIBE_NOW=2026-12-16T15:30:00+11:00`), with the fake engine (`-useFakeEngine`):

- Voices: Liam (the user, green), Karan (cyan; 5 samples in two groups, "Close" on the iPhone and three heard through Mac audio), Priya (purple; "Needs a new sample"), Mei (red), Sam (orange).
- Spaces Work, Personal, Footy club, Renovation (in that order) and tags Clients, Health, Home, Ideas; Work's rules name the MacBook Pro.
- Recordings: "Physio appointment" today 2:24 pm, 27 min, Personal (by hand), tag Health, new, Liam and an unnamed voice suggested as Priya ("Is this Priya?"); "Site handover with Karan" yesterday 4:10 pm, 42 min, Work, tag Clients, the transcript boards' turns and summary; "Weekly sync" yesterday 11:30 am, 1 h 4 min, Work, with an unnamed Speaker 4; "Kitchen tiles with Sam" yesterday 9:05 am, Renovation, tag Home; "Footy club committee" six days ago 7:30 pm, Footy club (by hand), with an unnamed Speaker 3. All summaries by "qwen3:14b" on "MacBook Pro".
- People you share with: Sam (linked to his voice; all of Work at the transcript level and the site handover at the summary level) and Dana (nothing shared).
- The shared copy "Quote for the deck" from Sam (today 11:05 am, 18 min) and Sam's accepted state exist only in a UI-test run: `-uiTesting -useFakeEngine` with `TRANSCRIBE_SEED=canvas` and `TRANSCRIBE_SHARING=canvas` (sharing scenarios are read only with `-uiTesting`, whose stores are in memory).
- Differences from the boards, kept on purpose: speaking times are the scripts' own (the Name board's "spoke for 0:13" is longer here); Karan's short Mac sample is 10.4 s of speech in a 6 s clip (an automatic sample needs 10 s); "In N recordings" counts are what the seed holds, not the boards' 61, 12, 9; Karan has no contact ("Northside Build" is release 2); Sam has shared one copy, not two.

## Timeline logic as built (tranche 1.1, 2026-12-16; `Features/Timeline.swift`, `TimelineModelTests`)

Written without a compiler; first built and run at gate G1.

- **Items:** `TimelineModel.items(own:shared:scope:whose:spaces:)`. `spaces` (the ids of the spaces that exist; nil trusts
  every `spaceID`) makes a recording whose space is gone count as no space, and its item carries `spaceID` nil. Shared
  copies come in under `.all` only; `whose` applies under `.all` only (the ⋯ menu offers it there only), so in a space
  or in no space it changes nothing. Newest first by `createdAt`, the same time by item id. `sharedItems(_:)` turns
  `SharedListModel.items(...)` sections into items with the sender's name (one copy per recording and sender).
- **Sections:** `sections(_:grouping:scope:spaceNames:now:calendar:locale:senderSlots:)`, one pass (an item's
  interval is worked out only when it leaves the current one; the input is sorted only if it is not already). Day,
  week, month and year are `calendar`'s intervals in its time zone; "Yesterday" and "Last week" step back from `now`,
  not from the interval's start. The week starts on `calendar.firstWeekday`: build the calendar with
  `TimelineModel.calendar(timeZone:locale:)`, which sets it from `Locale.firstDayOfWeek` (Monday for en_AU, Sunday for
  en_US, the user's choice where set). Week headings off this and last week: "7–13 Dec", "30 Nov – 6 Dec", "15–21 Dec
  2025", "29 Dec 2025 – 4 Jan 2026" (as Search's date range chips). A future day shows its date. The count at a
  heading's right is `TimelineSection.count`; the view leaves it off the first section.
- **Row:** `TimelineRow(item:time:spaceName:senderSlot:locale:timeZone:)` works out the card's text: `title` (a shared
  copy sent without one: its date, "Thu 10 Dec · 2:24 pm"), `duration` (`TimelineRow.duration`: "45 s", "27 min",
  "1 h", "1 h 4 min", rounded down), `preview`, `people` (the stack), `peopleParts`/`peopleLine`, `tagIDs` with
  `primaryTagID` and `moreTagCount`, `isUnseen`, `sender` (`TimelineSender`: name, initial, slot; "From Sam"; slot 1
  unless `senderSlots[ownerKey]` gives the linked voice's), `ask` (`RowAsk.resolve` over
  `TimelineRecording.askCandidates`), `kind` ("recording" | "shared") and `accessibilitySummary(tagNames:)`.
- **People (`TimelinePeople`):** named and recognised people (one per voice profile, their speaking time added when
  two speakers carry the same voice) and voices not named with at least 3 s of clean speech
  (`MatchPolicy.minIdentifySeconds`); named first, each by speaking time. The line names everyone up to three, else
  the first two and "N others"; only voices: "1 voice", "2 voices". The stack is the first three of the same order.
- **Gutter:** "2:24 pm" (Day), "Wed 2:24 pm" (Week), "16 Dec" (Month, Year), fixed patterns with a lower-case am/pm as
  `DisplayFormat`; the space name under `.all` for own recordings whose space is in `spaceNames`.
- **Empty:** `TimelineModel.emptyState(scope:whose:spaceName:platform:)`; in no space: "No recordings outside a space"
  (not on a board).
- **From a stored recording:** `TimelineRecording(_:overview:tagIDs:askCandidates:)` (`@MainActor`) reads the title,
  the preview (`LibraryCardPreview.make`, so processing and failed rows keep today's placeholders), the space, the
  speakers (`LibraryRowText.rowSpeakers`) and the unseen flag. The row's status (processing, waiting, failed,
  recording) is not in the model: the view reads it live as `RecordingRow` does (`LibraryRowStatus.make`).
- **Performance:** no paging is needed for the list itself (the sections of 5,000 recordings are one sort and one
  pass with eight formatters made once per call). The cost is in the reader: `SummaryPreviewCache` keeps 128
  overviews, so a library much larger than that decodes summaries again on every rebuild; tranche 2 should rebuild on
  change only, and raise the cache's capacity or read overviews only for rows on screen if that shows.

## Tests (to write with the logic)

- `TimelineModelTests`: the union under All only, sections and headings for each grouping across year ends and the locale's first weekday, counts, shared copies' gutter without a space, Whose.
- `NowCardTests` (written, tranche 1.2; not yet run): every row of the table, its wording and order, every always-on status, the notice order and the Mac-only notices, setup hidden for an empty library, saving, and the Save pills at the buffer's edges through the real `SaveChoices.resolve`.
- `RowAskTests`: which speaker is asked, discarded and answered speakers skipped, Yes and No reaching the existing confirm and reject.
- `SearchWhoseTests`, `SearchSpacesTests`, `SearchTabQueryTests`, `SearchTabModelTests`: written ("Search logic as built").
- UI tests (tranche 3.2 and 3.3) on the canvas seed: the home rows, the Now card states through the always-on fakes, Search's sections.

## Not yet verified

- Nothing here is built. It will be built and tested with fakes only (the fake engine, the fake always-on capture, the fake sharing scenario, `swift test`, the iPhone simulator), never on a real device with the real engine before the swap, and the Mac screens only after the tranche 3.3 run Liam schedules. The canvas seed itself was written without a compiler (workstream 0.4) and is not yet wired into `SeedName`.
- Open: whether "Show: Everything / Mine / Shared with me" in the ⋯ menu is wanted on home, or Whose stays in Search only (built as specified until Liam says otherwise).
