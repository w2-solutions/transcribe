---
paths:
  - "Apps/Mac/Sources/Settings/**"
  - "Apps/Mac/Sources/Shortcuts/ShortcutsSettingsSection.swift"
  - "Apps/Mac/Sources/Shortcuts/DictationWordsSettings.swift"
  - "Apps/Mac/Sources/Shortcuts/PasteSetupGuide.swift"
  - "Apps/Mac/Sources/Shortcuts/ShortcutRecorderField.swift"
  - "Apps/Mac/Sources/Recording/CallPromptSettingsSection.swift"
  - "Apps/Mac/Sources/Recording/RecordingSourceSection.swift"
  - "Apps/Mac/Sources/Updates/UpdatesSettingsSection.swift"
  - "Apps/Shared/AccessibilityIDs/AX+MacSettings*.swift"
  - "UITests/Mac/MacSettings*.swift"
---

# The Mac Settings window of the glass build (2026-12-19)

Built on 2026-12-19 (workstream W7 of the glass build) on the branch `claude/project-thread-vx2bjo`, not released. **Written without a Swift toolchain: never compiled, never run, no test has run.** It replaces the layout of the sidebar window of 2026-12-16 (`settings-redesign.md` "Mac"); the kit side (`MacSettingsPane.calls`, `SettingsPanes`, `SettingsCapabilities`, the wording) is in `redesign-skeleton.md` "Glass build names", and the shared sections (Summaries, Models, iCloud, Sharing, AI app access, Always-on) in `settings-sections-glass.md`. Boards: S-Mac-*.

## The window

- `MacSettingsSidebarWindow`: a `GlassSidebar` (232 wide, a 216 panel) with "Search Settings" (a plain field, `AX.MacSettings.search`; `SettingsPanes.matches` filters the rows, Return opens the first left) and the 11 panes in the groups Overview, Record (Recording, Calls, Always-on), Dictate (Dictation), After recording (Summaries & Models), Your data (iCloud, Sharing, AI app access), App (General, About). Row ids are still `AX.Settings.pane(raw)`; there is no `shortcuts` or `models` row any more. Suffixes come from `SettingsPanes.suffix(for:rows:input:)` (Calls "On"/"Off", Dictation the hold-to-talk key).
- The window sits on `glassWash()`; panes are plain cards on it. The header is the pane's title (`AX.MacSettings.paneTitle`) with `pane.subtitle` under it (`paneSubtitle`). Ideal size 960 × 680, minimum 760 × 560.
- ⌘[ / ⌘] and ↑ / ↓ (while the row list has the focus) walk the 11 (`SettingsPanes.previous` / `next`).
- `MacSettingsNavigator.pane` only ever rests on a shown pane: its `didSet` sets `summariesSegment` from the pane asked for (`SettingsPanes.segment(for:)`), then assigns `SettingsPanes.shown(pane)` when that differs, behind a flag so the mapped assignment does not choose the segment again. So `show(.models)` opens Summaries & Models at Models, `tab = .shortcuts` opens General, and a stored "shortcuts" or "models" restores to the pane that holds it. `MacSettingsTab(_ pane:)` maps `.calls` to `.recording`. The window's `select` does nothing for the pane already shown (a click on Summaries & Models keeps its segment).
- `MacSettingsOverviewRows.input(env:claude:updater:shortcuts:permissions:)` builds the one `SettingsOverview.Input` the sidebar and the Overview read: `recordKey` and `dictateKey` are the bindings' `display`, `pastingNeedsPermission` is "a dictation shortcut is set and `postEventAllowed` is false". `recordingsCount` is not passed (the This Mac step keeps "All audio is processed on this device.").

## Where every control is

| Pane (view) | Holds |
|---|---|
| Overview (`MacSettingsOverviewPane`; `MacOverviewPane` is an alias) | "What Transcribe can do": seven `CapabilityRow`s from `SettingsCapabilities.overview` in `AX.MacSettings.capabilities` (`capability(raw)` label the title, value the state; `capabilityAction(raw)` the button). A button opens the row's pane; Record calls `MacRecordingStarter.start(origin: .recordControl)` and is disabled while recording, starting or dictating. One accent button: the first problem's, else Record. Then "Where your recordings are" as four tiles in a row (`AX.Settings.whereCard`, `whereStep(_:)`), then Speech models and Version (`AX.Settings.row(_:)`). The "Always-on listening" state row is gone: it is the "Keep the last hour" capability. |
| Recording (`MacSettingsRecordingPane`) | "Record From": `RecordingSourceSection`, three choice cards (`AX.RecordingSource.picker` on the group with the chosen title as its value, `.option(raw)` on each, `.footnote`, `.section` round both), drawn only where this Mac can record Mac audio. "Shortcut": the Start or stop a recording recorder (`ShortcutRowsCard`, `AX.MacSettings.recordingShortcut`). "Language and speakers": `SpeakersSettingsSection(includesLanguage: true)`. "Speech models": `ModelSettingsRow`. |
| Calls (`MacSettingsCallsPane`) | `CallPromptSettingsSection(onOpenRecording:)`: the one switch (`AX.CallPrompt.setting`), "Calls record from" (`AX.MacSettings.callsSource`) with "Change in Recording" (`callsChangeSource`), the old footnote (`AX.CallPrompt.footnote`). "What you’ll see": the two panels drawn as pictures (one VoiceOver image, `callsExamples`). "How it knows there’s a call": three lines. |
| Always-on (`MacSettingsAlwaysOnPane`) | `AlwaysOnSettingsSection()`, "It pauses by itself" (six lines, `alwaysOnPauses`), then the consent sheet's "Nothing is turned into text…" paragraph (`alwaysOnNothing`) and its law paragraph in an amber note (`alwaysOnLaw`), both read from `AlwaysOnCopy.consentParagraphs(platform: .mac, …)`. |
| Dictation (`MacSettingsDictationPane`) | The "Try it" card with a plain text field (`dictationTry`, `dictationTryField`); `DictationShortcutsAndPermissions`: "Shortcuts" (both dictation recorders, `dictationShortcuts`) and "Permissions" (`ShortcutPermissionsBlock`, `dictationPermissions`: Accessibility, `PasteSetupGuide`, Input Monitoring, Clipboard, ids as before), which sets `introSeen` when it comes on screen and polls permissions every 2 s while there; `DictationWordsSettings(inPane: true)`; the privacy link. |
| Summaries & Models (`MacSettingsSummariesPane`) | `MacSummariesSegmentControl` in the header (`AX.MacSettings.summariesSegment`, value the raw segment; `summariesSegmentOption(raw)` each). Summaries: `SummariesSettingsSection(onOpenModels:)`, whose "Models…" row sets the segment. Models: `ModelsSettingsSection(onAddServer:)`. |
| iCloud, Sharing, AI app access | `SyncSettingsSection()`, `SharingSettingsSection()` (in the window's own `NavigationStack`), `ClaudeSettingsSection(showToast:)`, as before. |
| General (`MacSettingsGeneralPane`) | One card (Appearance, Copy when a recording finishes, Hide filler words, Tag icons) and its two footnotes; then `ShortcutsSettingsSection` = "Keyboard shortcuts" with Reset to Defaults in the heading (`AX.Shortcuts.reset`), one table (`AX.Shortcuts.section` on the whole block): the three recorders, then "In Transcribe · fixed" (`FixedShortcutsList`, `fixedShortcuts`, `fixedShortcut(i)`), the refused-shortcut note, the privacy `MoreText` and the fn-key help. |
| About (`MacAboutPane`) | Unchanged: `UpdatesSettingsSection`, Acknowledgements…, Troubleshooting, the footer. |

A recorder for one action is drawn in two panes (Recording or Dictation, and General); only one pane is on screen at a time, so `AX.Shortcuts.recorder(_:)` is never there twice. Each card of recorders shows its own refused-shortcut note (`AX.Shortcuts.problem`).

`FixedShortcutsList.items` is written by hand from the menus: ⌘N, ⌘., ⌘O, ⇧⌘E, ⌥⌘F (search all recordings), ⌘F (find in this transcript), ⇧⌘C, ⌥⇧⌘C, ⌘T, ⌘J, ⇧⌘N (Name Next Unnamed Speaker), ⌘R, ⌘1, ⌘2, Space, ⌘,. ⌥⌘F and ⇧⌘N are the glass build's new keys (W9's menus): check the list against `MacCommands` and `MacHomeCommands` whenever a key changes.

## Left out (boards drew them)

- "Ask to stop when the call ends" as its own switch (decision 6: one switch covers both prompts).
- Always-on's "While it’s on" card in Settings (Save the last…, Keep going): they stay on the Now card and the menu bar item.
- The sidebar under the window's traffic lights (a hidden title bar is the app scene's, not this window's file), and "Works here now" in the Try it field.
- The paste guide's three steps side by side: `PasteSetupGuide` is unchanged (stacked).
- The recordings count in the This Mac step ("18 recordings. …").
- Board captions under Language, Identify speakers and Recognise saved voices (the shared rows have titles only).

## Not yet verified

- Nothing here has been compiled or run. Most at risk: `MacSettingsNavigator.pane`'s `didSet` under `@Observable` (it assigns the property inside its own observer, guarded by a flag); the focus of the row list beside the new search field (↑ / ↓ and the first focus on opening); `GlassSidebar` in a `Settings` scene under a normal title bar; `LazyVGrid` rows inside a `ListCard`.
- The Record From group is a container with a value: whether XCUITest reads its value and its disabled state while recording (`MacRecordingSourceTests` reads both) is not known.
- UI tests that will need changes (W12): anything clicking `settings.pane.shortcuts` or `settings.pane.models`; `MacSettingsRedesignTests` (the sidebar's rows, the Overview's `settings.row.alwaysOn`, the pane titles "AI app access" and "Summaries & Models"); `MacShortcutsTests` (recorders and Reset are in General, permissions and the paste guide in Dictation); `MacRecordingSourceTests` and `MacSettingsTests` (the source is cards, not a menu; "Ask to record calls" is in Calls; Language is under "Language and speakers"); `MacModelListTests` and `MacSummaryTests` where they open the Models pane from the sidebar (use the Models segment); `MacCallPromptRedesignTests` where it opens the setting in Recording.
