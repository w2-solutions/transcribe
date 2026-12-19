---
paths:
  - "Apps/iPhone/Sources/App/TabShell.swift"
  - "Apps/iPhone/Sources/App/RootView.swift"
  - "Apps/iPhone/Sources/Settings/SettingsRootView.swift"
  - "Apps/Shared/Sources/Home/**"
  - "Apps/Shared/Sources/People/**"
  - "Apps/Shared/Sources/Spaces/**"
  - "Apps/Shared/Sources/Search/SearchTabView.swift"
  - "Apps/Shared/AccessibilityIDs/**"
  - "Apps/Mac/Sources/Home/**"
  - "Apps/Mac/Sources/People/**"
  - "Apps/Mac/Sources/Settings/MacSettingsSidebarWindow.swift"
  - "Apps/Mac/Sources/App/MacRootView.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/Timeline.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/NowCard.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/Spaces.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SpaceFiling.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SearchWhose.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/PeopleListModel.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/RowAsk.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/ShareSheetModel.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/Settings*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Spaces.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Discard.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/**"
---

# Redesign skeleton (workstream 0.3, 2026-12-16)

The compiling skeleton of the redesign of 2026-12-16 (boards and tranches in the project's `redesign/` files; feature
rules in `home-timeline.md`, `spaces.md`, `people.md`, `settings-redesign.md`, `transcript-redesign.md`,
`contact-sharing.md`, `schema-v11.md`; what is built, what ran and what is not yet verified: `redesign-status.md`). It fixes the names every tranche codes against. Names and signatures below are
final: change one only through the lead. Every stub says `SKELETON (workstream 0.3 …)` in its doc comment; the owner
replaces the body and that line.

## The new home flag

- `-newHome` (`LaunchConfig.argNewHome`, `LaunchConfig.newHome`), off in both schemes (`project.yml`), or the Debug
  setting "Use new home" (`AppSettings.useNewHome`, key `debug.useNewHome`; a bar at the bottom of the iPhone's
  Settings in Debug builds, not in UI-test runs, `AX.Settings.useNewHome`).
- `AppEnvironment.usesNewHome` (`Apps/Shared/Sources/Home/NewHome.swift`) is the one switch: Debug builds only, always
  false in Release. With it off every screen is as before (iPhone: the Library's stack; Mac: the three columns).
- On: the iPhone root is `TabShell`; the Mac's main window shows `MacHomeView` in place of the split view, under
  `MacRootView`'s own menus, sheets and commands.
- UI tests of the new screens launch with `-newHome`; UI-test runs use a fresh defaults suite, so the Debug setting
  never leaks into them.
- The swap (tranche 3.1, lead) makes the new root the only one and removes the flag.

### Removed at the swap (2026-12-16)

Tranche 3.1 made `TabShell` (iPhone) and `MacHomeView` with `MacSettingsSidebarWindow` (Mac) the only roots in every
build. Gone: `LaunchConfig.argNewHome` and `newHome`, `AppSettings.useNewHome` (the key `debug.useNewHome` is never
read; a stored value stays harmlessly), `AppEnvironment.usesNewHome` with `Home/NewHome.swift`, the Debug "Use new
home" bar and `AX.Settings.useNewHome`. Tranche 3a then removed `-newHome` from both schemes (`project.yml`) and
from every UI test. The bullets above are history. The old screens that went with
it are listed in `ui-redesign.md` "Removed at the swap (2026-12-16)".

## Stubs and their owners

Kit logic (TranscribeKit, tranche 1; each has a minimal test file of the same name plus `Tests` that the owner fills):

| Stub | Owner |
|---|---|
| `Features/Timeline.swift`: `WhoseFilter`, `TimelineScope`, `TimelineRecording`, `TimelineItem`, `TimelineRow`, `TimelineSection`, `TimelineModel.items(own:shared:scope:whose:)`, `.sections(_:scope:spaceNames:now:calendar:locale:)` (relative headings since 2026-12-17, `TimelineDateSections`; `TimelineGrouping` is gone) | 1.1 |
| `Features/NowCard.swift`: `NowCardState`, `NowCardNotice`, `NowCard`, `NowCard.Input`, `NowCard.resolve(_:)`, `NowCardState.resolve(_:)` | 1.2 |
| `Features/Spaces.swift` (`SpaceItem`, `SpaceCounts`, `Spaces`), `Store/LibraryStore+Spaces.swift`, the Spaces requirements of `LibraryStoring` (`createSpace`, `renameSpace`, `reorderSpaces`, `deleteSpace`, `setSpace(_:for:byHand:)`, `setPeople(_:inSpace:)`, `setRules(_:forSpace:)`, `spaces()`, `spaceCounts()`, `noSpaceCount()`; `moveRecording(_:toSpace:)` is an extension helper) | 1.3 |
| `Features/SpaceFiling.swift`: `SpaceFiling.decide(_:)`, `.space(for:)` | 1.4 |
| `Features/SearchWhose.swift`: `SearchWhose` (= `WhoseFilter`), `SearchSpaces.matches(spaceID:isShared:selected:)` | 1.5 |
| `Store/LibraryStore+Discard.swift` (`DiscardedVoice`, `discardSpeaker`, `undoDiscardSpeaker`), `Features/PeopleListModel.swift`, `Features/RowAsk.swift` | 1.6 |
| `Features/ShareSheetModel.swift`: `SharePairing`, `ShareSheetModel` | 1.7 |
| `Features/SettingsOverview.swift` (`SettingsArea`, `SettingsOverviewRow`, `SettingsOverview.rows(_:)`), `Features/SettingsPanes.swift` (`MacSettingsPane`, `SettingsPanes.groups`) | 1.9 |
| `TranscribeDesign/Components/`: `SpaceSwitcher`, `NowCardShell`, `TimelineRail` (the row's gutter; not `TimelineRow`, which is the kit's row model), `PeopleStack`, `RecordingDarkPalette`, `SettingsStateRow`, `LevelSegmentedControl`, `MoreText` | 1.10 |

Store stubs throw `StoreError.notImplemented` (or return empty) until their owner fills them. Store work stays inside the
rules of `schema-v11.md`; nothing here changes the schema, sync or CloudKit.

App screens (tranche 2; each sets its top-level `accessibilityIdentifier`):

| Stub | Owner |
|---|---|
| `Apps/iPhone/Sources/App/TabShell.swift` (`TabShell`; only the selected tab's stack follows `Router.path`, cleared on a tab change), `Home/HomeView.swift`, `Home/TimelineRowView.swift` (`init(row:index:)`), `Home/SpaceSwitcherView.swift` (`init(showsNewButton:onNew:)`), `Home/NewHome.swift` (deleted at the swap) | 2.1 |
| `Home/NowCardView.swift` (`init(card:)`) | 2.2 |
| `Search/SearchTabView.swift` | 2.3 |
| `People/PeopleView.swift`, `People/PersonView.swift` (`init(profileID:)`) | 2.4 |
| `Spaces/ManageSpacesView.swift`, `Spaces/SpaceDetailView.swift` (`init(spaceID:)`) | 2.9 |
| `Apps/iPhone/Sources/Settings/SettingsRootView.swift` (`SettingsHome` only since the swap; `AX.Settings.root`) | 2.10 |
| `Apps/Mac/Sources/Settings/MacSettingsSidebarWindow.swift` (the Settings scene since the swap) | 2.11 |
| `Apps/Mac/Sources/Home/MacHomeView.swift` | 2.12 |
| `Apps/Mac/Sources/People/MacPeopleView.swift` | 2.13 |

Routes: `Route.person(UUID)`, `.space(UUID)` and `.manageSpaces` (`Router.swift`). The iPhone's stacks go through
`PhoneRouteDestination` (`RootView.swift`); the Mac's `MacRootView.destination` shows the same views and
`MacSettingsSidebarWindow.absorb` (the tabbed `MacSettingsWindow`'s until the swap) brings the main window forward for
them. `Router.dropGone` drops a `.person` whose profile
went.

Test ids: one file per feature in `Apps/Shared/AccessibilityIDs/` (`extension AX`: `AX+Home`, `AX+Search`, `AX+Spaces`,
`AX+People`, `AX+NameSpeaker`, `AX+Settings`, `AX+Transcript`, `AX+Recording`, `AX+Sharing`), compiled into both apps
and both UI test targets (`project.yml`). Add new ids to the feature's file, never to `AccessibilityID.swift`.

Seeds: `SeedName.canvas` (the boards' library, `Seeds+Canvas.swift`) and `FakeSharingScenario.canvas`. The canvas
seed writes about 2.7 h of synthetic audio (about 300 MB) each time it is applied.

## Left for later (lead)

- Done in tranche 2: the timeline's data source (the library and `Sharing.store` together) and `TabShell`'s per-tab
  navigation (each tab keeping its own path; `home-timeline-built.md`).
- Contacts test ids (`AX+Contacts`) come with release 2 (tranche 4).

## Gate G3 (2026-12-16, after the swap; fake engine, iPhone simulator)

First build after the swap: two compile fixes (`TabShell.showsBar`'s return, a misplaced `@ViewBuilder` in `PersonView`); the iPhone app, the Mac app and both UI test targets build. `make test-fast` 4,441 tests pass after two test fixes (`SpaceFilingStoreTests` expected a named, discarded speaker to count as discarded; `MigrationV11Tests` picked a fetch's `.first` speaker, sometimes a named one). App fixes found by the UI tests and screenshots:

- `TabShell`: a tab not shown is `hidden()` (with `accessibilityHidden` alone its rows stayed in the tree and every id on two tabs matched twice); every tab screen gets `safeAreaPadding(.bottom, 88)` for the bar, since its `safeAreaInset` never reached content inside a `NavigationStack` (the last rows of lists and Search's field sat behind the bar; a tap on the field started a recording). A tab now keeps its path but not its scroll position.
- Home: the swipe's Delete had `role: .destructive`, which makes a List remove the row before the confirmation; the real delete then ended the app (UICollectionView "attempt to delete item 1 from section 1"). The Now card, setup card and empty state are now one always-present row.
- Chat: the iPhone's `chat.sheet` container folded with `chat.panel` into one element with the outer id (19 chat tests waited for `chat.panel`); only `chat.panel` remains.
- Share sheet rows keep their disabled state (an `accessibilityElement(children: .ignore)` over the Button lost it). Settings' Sharing step counts people who get a recording (`peopleSharedWithCount`), not everyone added.
- Seen and not fixed: the `TagPicker`'s swipe Delete… also has `role: .destructive` before a confirmation (the same pattern as home's, untested here); alert buttons with an id show twice in XCUITest (tests take `firstMatch`).

iPhone UI suite (258 tests, 3 workers): 54 failed on the first run; after three fix rounds (each rerunning only what failed) 5 still fail, none looked into to the end:
- `SummaryFlowTests.testSummaryCollapsedThenExpanded`: Show more stays Collapsed under XCUITest's tap (an axe tap at its centre expands it); possibly the overview's own tap gesture overlapping the button.
- `SummaryFlowTests.testSummariseAgainWithFromTheProvenanceLine`: the provenance menu's `transcript.summary.model.0` never appears.
- `PeopleRedesignTests.testSwipeToDiscardThenUndo`: no `people.discardUndo` after the swipe's Discard.
- `SyncSettingsFlowTests.testAudioIntroTurnOff`: the Now card shows no audio-sync notice with `remoteLibraryWithAudio` and `TRANSCRIBE_SYNC_AUDIO=intro` (the rows arrive; `introPending` waits for audio left to move, which may already be done).
- `SharedWithMeFlowTests.testWithdrawalOffScreenSaysNothing`: a timing race of the test, not the app: the withdrawal comes 8 s after the copies are listed, and walking the lazy list now takes longer than that.
The Mac UI tests were built, not run.

## Glass build names (kit logic, 2026-12-19; built without a compiler, never compiled or run)

The pure rules and wording of the glass build (`decisions.md` and `contracts.md` of that build), all in `TranscribeKit/Sources/TranscribeKit/Features/` unless said, each with a Swift Testing suite of the same name plus `Tests`.

- `NamingCoach.swift`: `NamingCoach` (`candidates`, at most 3 speakers that need a name, most talk first; `showsPrompt(savedPeople:coachDone:stageIsReady:candidates:)`; `promptTitle`, `promptBody(platform:)`, `nameButton`, `notNow` and `notNowTitle(platform:)`; `payoff(name:turns:remembered:)`; `recognisedLine(alreadySeen:speakers:)`) and `NamingPayoff` (a new id per save). The naming toast has no Undo: the store has no un-name.
- `RecordMenuModel.swift`: the Record capsule's menu, a verb per source ("Record Mic and Mac Audio", "Record Microphone Only", "Record Mac Audio Only") with the current one ticked; no verbs without Mac audio; disabled while busy.
- `MacSidebarModel.swift`: `MacSidebarItem`, `MacSidebarModel.make(pane:whoseIsShared:recordings:sharedCopies:hasSenders:spaces:)` (Shared with Me only while someone shares, or while it is the selection; spaces hidden on day one), `MacSidebarNow.make(card:alwaysOnOffered:placeLine:placeIsProblem:)` (the "Always-on · Off" offer never shows while the card's state is always-on's, or a recording that paused it), and `MacHomeLayout` (`minWindow` 700 × 520, `fit(…)` drops the inspector, then the sidebar; `listWidth(windowWidth:listWidth:fit:)` cuts the list so the pane keeps 400 pt).
- `TranscriptInspector.swift`: `TranscriptInspectorTab`, `TranscriptInspectorState` (`init(isOpen:tabRaw:)`, `tabRaw`, `showsChat`, `setShowsChat(_:)` for the Mac's `chatOpen`), `TranscriptInfo.people(_:meProfileID:)` (talk time from `totalSeconds`, discarded voices left out), `sections`, `sourceLine(source:platform:onThisDevice:)` (a recording from another device never says "this").
- `SettingsCapabilities.swift`: `SettingsCapabilities.overview(_:)` (seven rows) and `firstLaunch(_:)` (four), from `SettingsOverview.Input`. A row's `pane` is nil when its button does something other than open Settings (Record; "Allow Mac Audio…", which sets `macAudioExplained`). An Overview row's `detail` is empty.
- `SettingsPanes.swift`: `MacSettingsPane.calls`, `subtitle`; 11 shown panes in the groups Record, Dictate, After recording, Your data, App. `.shortcuts` and `.models` stay as cases (stored values, launch routes and `navigator.show(.models)` keep working) and `SettingsPanes.shown(_:)` maps them to General and Summaries & Models; `segment(for:)` gives the `SummariesSegment`; `all`, `next`, `previous` and `restored` use shown panes only; `matches(_:search:)` is the sidebar's search; "Shortcuts need permission" opens Dictation. Suffixes: `suffix(for:rows:)` as before, with About's version when no update waits; `suffix(for:rows:input:)` adds Calls ("On"/"Off") and Dictation (the hold-to-talk key).
- `SettingsOverview.swift`: `Input` gains `askToRecordCalls`, `recordingSource`, `recordKey`, `dictateKey`, `pastingNeedsPermission`, `recordingsCount`, `macAudioExplained` (defaults keep old callers; `Input(env:…)` takes the keys, the permission and the count as defaulted arguments and reads the rest from `env.settings`). `aiAppsTitle` is "AI app access", `aiAppsSubtitle` "Claude and other MCP apps", `alwaysOnTitle` "Always-on" (the row; the switch stays "Always-on listening"), `alwaysOnDetail` "Keeps the last hour".
- `SettingsPagesModel.phoneGroups(_:)`: the iPhone root by job; Models is not on the root.
- `MenuBar.swift`: `MenuBarCopy.dictate`, `dictateHandsFree`, `alwaysOnMenu`, `askToRecordCalls`, `recordFrom`, `holdHint(_:)`; `MenuBarState.keyHints(bindings:)`.
- `LiveChat.swift` (chat while recording, Mac): `LiveChatContext` stamps the confirmed live text against the recorder's elapsed time as it grows (`LiveTextStamps`: a piece is said up to 1 s before it arrives, and never longer than 5 characters a second plus one step, so text after a silence is stamped when it was said and text first seen late is spread over the time before it); `transcript()` gives lines of about 220 characters with the speaker "Speaker", never a name. `LiveChatSession(env:)` makes the chat with `ModelRanking.chatPick` as a transcript's chat does, reads the recorder and never changes it, and ends with the recording. `LiveChatCopy` holds the panel's words; its footnote names no place (the model may be Claude with the user's key) and says the chat ends when the recording stops.
- `Summaries/TranscriptChat.swift`: `TranscriptChat.replaceTranscript(_:)` (false while responding; the messages stay). The engine only swaps its input then; what was built from the old transcript goes at the start of the next `prepare()` or answer, which rebuilds the session from the kept exchanges (the path a refused tool call takes). This is the contract's first choice, not the fallback of a new chat per opening.
- `App/AppSettings.swift`: `namingCoachDone` ("coach.namingDone"), `firstAutoLabelSeen` ("coach.firstAutoLabelSeen"), `macInspectorOpen` ("mac.inspectorOpen", default true), `macInspectorTab` ("mac.inspectorTab", default "summary"), `macSidebarHidden` ("mac.sidebarHidden"); per device, never synced, each behind `fakeKeyPrefix` (`AppSettingsGlassTests`).
- Wording changed in the kit: the source picker is "Record From" (`RecordingSourceCopy.pickerTitle`), `macAudioLong` is "Mac audio (calls and other apps)" and the source footnotes say "(calls and other apps)"; search's "Whose" reads "From" (`SearchTabCopy.whose`, and the chips' accessibility labels; ids and enum names keep `whose`); `SummaryCopy.settingsTitle` is "Summaries & Models" (`summariesSegmentTitle` is "Summaries"); `RecordingScreen.stopCaption` is "Stop"; the call prompt's field is "Recording name (optional)"; People's empty list says "No people yet. …". No other "voice" string changed.
- Not verified: nothing here has been compiled. `LiveChatTests.theSessionChatsOnlyAboutARunningRecording` builds a whole fake-engine environment and is the test most likely to need a fix. The live stamps' constants (1 s lag, 5 characters a second) are untested guesses on real speech.
