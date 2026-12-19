---
paths:
  - "Apps/Mac/Sources/App/MacCommands.swift"
  - "Apps/Mac/Sources/App/MacMenuBar.swift"
  - "Apps/Mac/Sources/Home/MacHomeCommands.swift"
  - "Apps/Shared/AccessibilityIDs/AX+MacMenus.swift"
  - "Apps/Mac/Sources/Shortcuts/LastDictationPanel.swift"
---

# The Mac's menus (glass build of 2026-12-19, workstream W9)

The app menus of board M-AppMenus and the menu bar item's menu of M-MenuBar, with only the commands that exist (decision 6 of the glass build: no invented shortcuts). Written without a Swift toolchain on 2026-12-19: never compiled or run. The menu bar item's rules and wording stay in `shortcuts-dictation.md` ("Menu bar item") and `TranscribeKit/Features/MenuBar.swift`; the call prompt's ⋯ is in `call-prompt.md`.

## The app menus (`MacCommands`, `MacHomeCommands`)

| Menu | Items (key) |
|---|---|
| Transcribe | Check for Updates… / Update Available…; Shortcuts… (opens Settings → General, where the shortcuts are) |
| File | New Recording (⌘N), New Space…, Import Audio… (⌘O) |
| Edit | Find in Transcript (⌘F), Search Library (⌥⌘F, new) |
| View | Recordings (⌘1), People (⌘2), Shared with Me; Show/Hide Sidebar, Show/Hide Inspector, Hide Filler Words; Manage Spaces…, Manage Tags…, Sync Now (⌘R) |
| Record (new) | New Recording; Record Mic and Mac Audio, Record Microphone Only, Record Mac Audio Only (the current source ticked); Pause / Resume, Mark This Moment, Stop Recording (⌘.), Pop Out Recording; the two dictation key lines, Copy Last Dictation…; Always-On ▸, Ask to Record Calls (ticked); Import Audio… |
| Recording (new) | Rename…, Tags… (⌘T), Move to Space ▸; Copy Transcript (⇧⌘C), Copy Transcript as Text (⌥⇧⌘C), Export Transcript… (⇧⌘E); Show Summary, Show Info, Show Chat / Hide Chat (⌘J); Redo Summary, Tags and Space, Download Audio Now |
| Speakers (new) | Name Next Unnamed Speaker (⇧⌘N, new); Show People |
| Playback | Play / Pause (no key: Space is the transcript's own) |
| Help | Get Started (above the system's help item) |

- **One key per command.** A command in two menus has its key in one: New Recording (⌘N) and Import Audio… (⌘O) on File, People (⌘2) on View; their copies in Record and Speakers show none. The only new keys are ⇧⌘N, ⌥⌘F and ⌘J's second job.
- **Moved, each with its key:** Stop Recording (File → Record), Tags… and Export Transcript… (File → Recording), Copy Transcript and Copy Transcript as Text (Edit → Recording), Copy Last Dictation… (Edit → Record), Show Chat / Hide Chat (View → Recording), New Space… and the View items of `MacHomeCommands` (into `MacCommands`, so File and View are in the boards' order; `MacHomeCommands` now holds only Help → Get Started). File → Record From ▸ became Record's three verbs. "Find" is now "Find in Transcript".
- **The verbs** (`MacRecordFromMenu`, `RecordMenuModel`): choosing one makes it this Mac's source and records (`MacRecordingStarter.record(from:origin: .menuCommand)`); toggles, so the current one is ticked, and any choice records (G4). Each is disabled while a recording runs or starts; none shows where the Mac cannot record Mac audio.
- **Pause / Resume and Mark This Moment** call `RecorderController.pause()`, `resume()` and `markMoment()` as the recording screen does; enabled while recording or paused. **Pop Out Recording** is `MacRecordingStarter.popOut()` (W4), enabled while a recording shows in the main window's pane (`MacHomeState.recordingPlacement == .pane`).
- **⌘J is one item** (`AX.Mac.menuChat`): while a recording shows in the pane (`recorder.isActive && selection.showsLiveRecording && recordingPlacement == .pane`) it toggles `MacHomeState.liveChatOpen`; otherwise `MacSelection.chatOpen`, enabled as before by the focused `transcriptOffersChat`.
- **Find in Transcript (⌘F)** opens the find bar of the transcript on screen whether or not it has the keyboard focus (it used to need the focus), and of the shared copy on screen or chosen; with no transcript shown it focuses the search field (`searchFocusRequest`). **Search Library (⌥⌘F)** brings the main window forward and bumps `searchFocusRequest` (on People that is People's own search field).
- **Move to Space ▸** reads `env.store.spaces()` when the menu's body is evaluated and files by hand (`moveRecording(_:toSpace:)`), as the row's menu; one disabled item with no recording or no space. A refused move beeps (the menu has no place for the row menu's error text).
- **Rename…** asks the transcript on screen (`TranscriptCommands.requestRename`); otherwise it selects the recording and asks again for half a second. Unlike the row's Rename… it has no alert to fall back to.
- **Show Summary / Show Info** set `MacSelection.inspector` open at that tab (Info only for the user's own recording); **Show/Hide Inspector** toggles `inspector.isOpen`; **Show/Hide Sidebar** toggles `AppSettings.macSidebarHidden`. **Shared with Me** is `MacRootView.showShared(copyKey: nil, ownerKey: nil, …)`, enabled while someone shares with this account.
- **Redo Summary, Tags and Space** is `SummaryJobs.redoAll(id)` with this Mac's first ready model, enabled by `offersRedo` (the transcript's ⋯ keeps the choice of model). **Download Audio Now** is `AudioSync.downloadNow(id)`, enabled while the recording's audio is in iCloud and not here (`.inICloud`, `.failed`).
- **Name Next Unnamed Speaker (⇧⌘N)** opens the Name sheet (`router.nameSpeaker`) for the first of `Recording.speakersNeedingName` of the ready recording on screen or selected, with no follow-ups.
- **Always-On ▸** holds what the menu bar item's submenu holds (`MacAlwaysOnMenuItems`) while always-on is on, else "Always-On Listening…" (the consent sheet the first time; disabled where it is not offered).
- **Get Started** opens the main window and sets `MacHomeState.getStartedRequested` (W3's home clears the selection and shows the first-launch pane).
- `MacShortcuts.showShortcutSettings()` (the Now card's "Shortcuts need permission", the HUD's Accessibility click, Last Dictation's "Word list…") opens Settings → Dictation; `showSettings(pane:)` is new; `showSettings(_ tab:)` stays.

## The menu bar item (`MacMenuBarMenu`), in M-MenuBar's order

New Recording / Stop Recording; Record From ▸ (the verbs, origin `.menuBarItem`, so with another app in front it starts as the item's New Recording does; one plain disabled line while recording); "Dictate (hold fn X)" and "Dictate Hands-Free (fn ⇧ X)" (`MacDictationKeyLines`, keys from `MenuBarState.keyHints`, no key when Off); Copy Last Dictation… (activates Transcribe first); Always-On ▸ while it is on (status line, Save items, Keep Going, Turn Off Always-On: the items that were at the top of the menu), or "Always-On Listening…" while it is off and offered; Ask to Record Calls (ticked); Open Transcribe; Settings…; Quit Transcribe.

- Both dictation lines are disabled: a menu cannot hold a key, and a hands-free press is dispatched only by `ShortcutCenter` (the simulation menu's `simulate` is DEBUG and simulated runs only), so there is no call a menu may make that is exactly a key press (open issue 5 of the contracts).
- The key hint is in the line's title, in brackets. New Recording carries no hint: its title is what tests and the rules (`MenuBarState.recordTitle`) name, and a menu item cannot show fn Z as a key equivalent.

## Last Dictation (`LastDictationPanel`)

Beside Cancel and Copy: "Word list…" (a link, `dictationWords.panel.wordList`; opens Settings → Dictation, the panel stays open) and "Learn from my fixes is on" / "…is off" (`dictationWords.panel.learning`, from `ShortcutSettings.learnFromFixes`). Copy, the consent and learning are unchanged. The HUD's capsule is the kit's `glassCapsule()` (the same form).

## Left out (the boards draw them; no call exists, or decision 6 excludes them)

- Record: keys on Pause (⌘P) and Mark This Moment (⌘K); a Dictate or Dictate Hands-Free item that starts a dictation.
- Recording: Add Section Here (⇧⌘K; a turn's own action, view state), Share… (⇧⌘S; the share sheet is the transcript's and the row's own state), Separate Voices Again… (no such command), Delete Recording… (⌘⌫; the confirmation is the list's and the transcript's own state, and ⌫ on the list still asks), the keys ⌥⌘1 and ⌥⌘2 on Show Summary and Show Info, the ellipsis on Redo (it acts at once, as in ⋯), a choice of model for Redo.
- Speakers: Change Speaker… (needs a turn), Answer "Is this Priya?" ▸, Discard Voice.
- View: ⌘3 on Shared with Me, ⌃⌘S on Hide Sidebar, ⌥⌘I on Hide Inspector.
- Help: Transcribe Help's own page, Keyboard Shortcuts…, What's New. Playback: Back and Forward 15 Seconds.
- Menu bar item: key hints shown as key equivalents (fn Z on New Recording, ⌘, and ⌘Q). Last Dictation: the "You changed “Neave” to “Niamh”…" line, the longer hint ("Kept for 10 minutes…"), the esc and ↩ key caps.

## Not verified

- Nothing here has compiled or run. Least sure: `CommandGroup(before: .help)`; the `Menu` inside `CommandMenu` built by a `@ViewBuilder` property that starts with a `let`; `MacRecordFromMenu` and the other small views used as menu items inside `Commands` and the `MenuBarExtra`; whether a `Commands` body re-reads `env.store.spaces()` after a space is added (the list may be stale until something it observes changes).
- UI tests expected to need a change: `MacChatTests` (View → Hide Chat is now Recording → Hide Chat), `MacRecordingSourceTests` (File → Record From ▸ is gone: the verbs are in Record, titled "Record …"), `MacShortcutsTests` (Shortcuts… opens General; comments say Edit → Copy Last Dictation…, found by title, still fine), any test choosing "Find", Tags…, Export or Copy Transcript through a named menu ("File", "Edit"), and `MacAlwaysOnTests.testMenuBarItemListensAndSaves` (the Save items are in the Always-On submenu; it already could not open the status item's menu).
