---
paths:
  - "Apps/Mac/Sources/Recording/MacRecordingPane.swift"
  - "Apps/Mac/Sources/Recording/MacRecordingStarter.swift"
  - "Apps/Mac/Sources/Recording/MacRecordingWindow.swift"
  - "Apps/Shared/Sources/Recording/**"
  - "Apps/Shared/Sources/Processing/**"
  - "Apps/Shared/Sources/Transcript/ChatPanel.swift"
  - "Apps/Shared/AccessibilityIDs/AX+RecordingPane.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/LiveChat.swift"
---

# Record in place, Pop Out, chat while recording, the glass processing card

Glass build of 2026-12-19 (workstream W4; decisions 5 and 11 of the build; boards M-Recording, M-Recording-Chat, M-Recording-Silent, M-PopOut, M-Processing, P-Recording, P-Processing). Written without a Swift toolchain: **nothing here has compiled or run.** The recording screen's older rules (dark always, chips, live text, the ⋯ menu) stay in `transcript-redesign.md` "Recording"; chat itself in `summaries-ui.md`; the kit side of the live chat (`LiveChatContext`, `LiveChatSession`, `LiveChatCopy`, `TranscriptChat.replaceTranscript`, tests `LiveChatTests`) in `LiveChat.swift`.

## Where a Mac recording shows

- `MacHomeState.recordingPlacement` (`.pane` | `.window`) and `MacSelection.showsLiveRecording` decide; `MacHomeDetail` (W3) shows `MacRecordingPane()` while `env.recorder.isActive && selection.showsLiveRecording && home.recordingPlacement == .pane`.
- `MacRecordingStarter` sets them (`showRecording(origin:)`, private):
  - An in-app origin (`.recordControl`, `.menuCommand`, the launch route; `!origin.isBackground`): `.pane`, `showsLiveRecording = true`, Recordings shown, the main window opened. No Recording window, and `router.isRecordingPresented` stays false, so the Now card keeps showing the recording.
  - A background origin (`.shortcut`, `.menuBarItem`, `.callPrompt`): `.window` always; with Transcribe in front the small Recording window opens as before, otherwise the HUD.
  - `start()` while a recording runs, from inside the app, shows it where it already is (`showRunningRecording`). `showRunningRecording()` is also what the Now card's recording line calls.
  - `popOut()`: `.window`, `showsLiveRecording = false`, `liveChatOpen = false`, the Recording window opens. `showInApp()`: the Recording window closes, the app comes forward, `.pane`.
  - `stop()` also sets `liveChatOpen = false`.
- `MacRecordingPane` (`Apps/Mac/Sources/Recording/`): pads itself (top `GlassMetrics.topBarHeight`, bottom and trailing `GlassMetrics.sidebarInset`) and clips the dark view to radius 18, so its host gives it the whole detail area with no card, clip or padding. It sets no accessibility container (the dark view is `recording.screen`, the chat `chat.panel`).

## `RecordingView(placement:onPopOut:onChat:chatIsOpen:)`

- `RecordingPlacement.window` (default; the iPhone's cover and the Mac's Recording window) or `.pane`.
- **Never dismisses in the pane**: `dismiss()` there would close the main window. `close()` dismisses only for `.window`. A finished recording goes to the environment's `recordingFinished` (`@MainActor (UUID?) -> Void`, set by the pane: `selection.showLibraryRecording`), else to `router.showTranscript` as before. The system-stop alert is the view's own only in `.window`; in the pane `MacRootView`'s alert shows it (its condition is `!router.isRecordingPresented`).
- Top row. Window: minimise / Hide (`recording.minimiseButton`), the status capsule, ⋯ (unchanged). Pane: "Pop Out" (`recordingPane.popOut`), "Chat ⌘J" (`recordingPane.chat`, value open | closed, accent while open; only when the host passes `onChat`), the status capsule, ⋯. The buttons are `DarkPillButton` (plain fills on the dark surface, not glass).
- Controls: a caption under each of the three on **both** platforms: "Pause" / "Resume", "Stop" (`RecordingScreen.stopCaption`; the Mac adds a `KeyCap` "⌘.", Stop Recording's existing key), "Mark" / "3 marks" (`recording.markCount` once there is a mark). The captions are hidden from VoiceOver where they repeat the control. The controls row now has its natural height (the iPhone's captions used to hang below a fixed 84 pt row).
- Mac window only: "Show in Transcribe" (`recordingPane.showInApp`) under the controls, when the host sets `recordingShowInApp` (`MacRecordingWindow` → `starter.showInApp()`).
- ⌘J on the pane's button is a key cap only; the key itself is the menu's (W9, `MacCommands`), which toggles `MacHomeState.liveChatOpen` while the recording is in the pane.

## Chat while recording (Mac, decision 5)

- `MacRecordingPane` owns one `LiveChatSession(env:)` from the moment it appears. A zero-size child (`LiveTextFollower`) calls `session.follow()` on every change of `recorder.liveText.confirmed`, so only that child is rebuilt per word. `liveChatOpen` turning true calls `session.open()` and focuses the field.
- Shown as `ChatPanel(chat:…, showsHeader: true, live: LiveChatPanelInfo(coveredUpTo:beforeSend:))` in a `GlassInspector`, `MacHomeLayout.inspectorWidth` wide beside the dark view; when the pane is narrower than `paneMin + inspectorWidth + 8` it lies over the dark view's trailing side instead.
- Offered where the app has language models at all (`env.providers != nil || env.ranking != nil`), as a transcript's chat. No ready model: the panel's existing unavailable text and Open Settings (Models).
- It ends (`session.end()`) when the pane goes: Stop, Discard, Pop Out, or another recording chosen. Nothing is saved; the recorder is never touched; closing the panel keeps the chat while the pane stays.
- `ChatPanel`'s two new properties:
  - `showsHeader = false` (the transcript inspector's Chat tab, W5): no title row, New Chat as a small trailing button in a row of its own.
  - `live`: the title "Chat while recording" (`liveChat.title`) with New Chat and ×, "Live · up to 12:01" (`liveChat.live`, a `StatusDotLabel`), the live intro (`liveChat.intro`), "Names come after you stop…" (`liveChat.namesLater`; in the empty card and under the answers), `LiveChatCopy.suggestions` (ids `chat.suggestion.<i>`), and `LiveChatCopy.footnote` under the field (`liveChat.footnote`). `beforeSend` runs before every question and suggestion. No device explainer.
  - With either, the panel draws no ground of its own (it sits on the inspector's surface); as a sheet or with the plain header it keeps `screenBackground()`.
- Times in a live answer stay text (no audio plays while recording).

## Processing card

`ProcessingPanel` is the kit's `glassPanel(radius: DS.Radius.nowCard)` over a plain underlay (`DS.Colour.glassUnderlay`) on both platforms; contents, wording, buttons and every id are unchanged (`processing.card`, steps, `processing.showTranscript` "Hide" on the Mac).

## Not built

- **The key's white rounded square while recording**: `RecordKey` is the design kit's (W1) and draws the live bars; it needs a look of its own there. The key keeps `recording.stopButton` and its bars.
- The board's "The chat stays open after you stop", the model's name under the field, play chips on cited times, suggestions pinned above the field, and the waveform meters of M-Recording (the segment meters stay).
- Larger controls in the pane than in the window (one set of Mac sizes).

## Not yet verified

- Everything: no compile, no test, no run. First to check on the Mac: the pane's `GeometryReader` layout and the chat lying over a narrow pane; `@Entry` closures of type `(@MainActor …)?`; the top row fitting at a 400 pt pane (Pop Out, Chat, the capsule, ⋯); the captions' place under the key on the iPhone at accessibility sizes; the glass processing card's legibility over turns; that Stop in the pane lands on the processing transcript and that Discard leaves the pane cleanly; a click on the Now card's recording line (joined 2026-12-19: on the Mac `NowCardView` calls `starter.showRunningRecording()`, which shows the recording where it already is, the pane or the window, never both; the sidebar's recording line and the capturing row check `recordingPlacement` themselves).
- UI tests that will need changes (W12): Mac tests that start in the app and wait for `mac.recordingWindow` or press `recording.minimiseButton` (`MacRecordingTests`, `MacRecordingSourceTests`, `MacSmokeTests`, `MacAlwaysOnTests`' recording cases): the pane shows `recording.screen` and has no minimise; use `recordingPane.popOut` first, or the pane's ids.
