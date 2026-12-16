---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Features/SettingsOverview*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SettingsPanes*.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/SettingsStateRow*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*SettingsOverview*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*SettingsPanes*.swift"
  - "Apps/Shared/Sources/Settings/**"
  - "Apps/Shared/Sources/Sync/SyncSettingsSection.swift"
  - "Apps/Shared/Sources/Sharing/SharingSettingsSection.swift"
  - "Apps/Shared/Sources/AlwaysOn/AlwaysOnSettingsSection.swift"
  - "Apps/iPhone/Sources/Settings/**"
  - "Apps/Mac/Sources/Settings/**"
  - "Apps/Mac/Sources/Shortcuts/*Settings*.swift"
  - "Apps/Mac/Sources/Claude/ClaudeSettingsSection.swift"
  - "Apps/Mac/Sources/Updates/UpdatesSettingsSection.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Settings.swift"
---

# Settings (redesign of 2026-12-16)

Settings opens on "Where your recordings are": one card that says where the user's recordings live (this device, iCloud, the people they share with, and on the Mac Claude), each with its state; then one row per area with its state. The Mac gets a window with a sidebar instead of tabs. Decided 2026-12-16 (Liam: "go with your recommendations"; the lead's `contracts.md`). Boards: S-iPhone-Settings, -Recording, -General, -Summaries, -iCloud, -Sharing, -AlwaysOn, -About, -Person; S-Mac-Overview, -Recording, -AlwaysOn, -Shortcuts, -Dictation, -Summaries, -General, -iCloud, -Sharing, -Claude, -About. Status: specified 2026-12-16, not built (tranche 1.9 for the state text and pane list, 1.10 for the state row, 2.10 and 2.11 for the screens). The behaviour behind every control is unchanged and stays in its rule file (`sync.md`, `audio-sync.md`, `sharing-ui.md`, `always-on.md`, `model-providers-ui.md`, `shortcuts-dictation.md`, `dictation-words.md`, `claude-access.md`, `mac-updates.md`, `call-prompt.md`, `mac-audio.md`); this file is the layout, order and state wording. The person page for sharing is release 1 except its invitation controls (`contact-sharing.md`).

## Decisions

- **Panes keep their controls; only the shell changes.** Existing sections (`SyncSettingsSection`, `SharingSettingsSection`, `AlwaysOnSettingsSection`, `ClaudeSettingsSection`, `UpdatesSettingsSection`, the Shortcuts and Dictation sections, Settings → Summaries) are moved into the new panes with their wording; a pane's wording changes only where a board shows a different string (listed below). Existing control ids stay.
- **State text comes from one pure type** (`Features/SettingsOverview.swift`): every row's state string on both apps, so the iPhone list, the Mac sidebar and the Overview card never disagree. The Mac pane list and order is `Features/SettingsPanes.swift`.
- **Spaces are not in Settings.** They are managed from home (`spaces.md`).
- Settings is a tab on the iPhone (`home-timeline.md`); on the Mac a window opened by the header's gear, ⌘, and the app menu.

## State text (`SettingsOverview`)

| Row | States (first that applies) |
|---|---|
| This iPhone / This Mac | "All audio is processed on this device." (always) |
| iCloud | "Off"; "Not signed in"; "On · Needs a decision"; "On · Paused"; "On · Syncing…"; "On · Up to date" (the existing `SyncStatus`) |
| Sharing | "Needs iCloud" (sync off); "No one yet"; "2 people"; "2 people · Receiving from Sam"; "Receiving from Sam" (only receiving); "Receiving from Sam and Dana", "Receiving from 3 people" |
| Claude (Mac) | "Off"; "On · 1 app waiting" (a pairing request); "On · reads transcripts on this Mac, never audio" |
| Always-on listening | "Off"; "Not available"; "Listening" (iPhone list), "Listening · last 48 min" (Mac Overview); the `AlwaysOnCopy.status` paused text ("Paused · Low Power Mode") |
| Recording | "Language and speakers" (iPhone, static) |
| Summaries | "Off" (automatic summaries off); "No model ready"; the first ready row of the model list: "Apple’s model on this iPhone", "qwen3:14b on MacBook Pro" |
| General | "Appearance and copying" (static) |
| About | "Version 0.8.0" (iPhone list; the build in About: "Version 0.8.0 (412)") |
| Speech models (Mac Overview) | "Parakeet TDT v3 · Ready"; "Getting ready · 60%"; "Couldn't load" |

Mac sidebar suffixes (12 pt secondary, right-aligned): iCloud "On"/"Off", Sharing "2 people" (or "Off" with sync off, nothing with no one), Claude "On"/"Off", Always-on "On"/"Off", About "Update" in accent blue when an update is waiting. Short forms come from the same type.

## iPhone (`Apps/iPhone/Sources/Settings/SettingsView.swift`)

The Settings tab: large title "Settings" (34 pt bold), then:

1. **"Where your recordings are"** (a white card, radius 24, padding 16): heading "Where your recordings are", subtitle "This iPhone, your iCloud and people you share with", then three steps joined by a 2 pt vertical line between 32 pt round accent-tinted icons, each with a title, its state below in secondary and a chevron: "This iPhone" / "All audio is processed on this device." (opens Recording); "iCloud" / "On · Up to date" (opens iCloud); "Sharing" / "2 people · Receiving from Sam" (opens Sharing). A step whose state is a problem ("On · Needs a decision", "On · Paused", "Not signed in") shows its state in amber.
2. **Rows** (one white card, radius 20, rows 52 high, title with its state under it, chevron): "Always-on listening" / state; "Recording" / "Language and speakers"; "Summaries" / state; "General" / "Appearance and copying"; "About" / "Version 0.8.0".

Each pane is pushed with "Settings" as its back title and its name as a large title:

- **Recording:** "Language" / "Automatic" (the language list); "Identify speakers" switch; "Recognise saved voices" switch; footnote "Speaker separation runs on-device once a recording ends."; section "Speech models": "Parakeet TDT v3" / "Speech" with "Included · Ready", "Speaker separation" with "Included · Ready" (or "Getting ready · 60%", "Couldn't load" with Try Again); footnote "These come with Transcribe from the App Store. Speech and speakers are processed on this iPhone, even offline." The board ends with "Nothing is downloaded.", which is not true on the iPhone: its models are an Apple-hosted asset pack downloaded with the install (`iphone-models-pack.md`), so that sentence is left out.
- **General:** "Appearance" / "System" (menu: System, Light, Dark); "Copy when a recording finishes" / "With speakers and times" (menu: Off, Text only, With speakers and times; the existing auto-copy setting); "Hide filler words" switch; footnote "The Copy button always includes speakers and times. Touch and hold it to copy text only."; section "Tags": "Tag icons" / "Emoji" (menu: Emoji, Symbols); footnote "Emoji or Symbols. Symbols draws each tag’s emoji as a matching symbol; the tag’s name keeps its emoji. This iPhone only."
- **Summaries:** the existing Settings → Summaries (`model-providers-ui.md`) in this order: "Summarise recordings automatically" switch; section "Models" with "All your devices" at the right; the numbered rows ("1  qwen3:14b on MacBook Pro · Ready · seen 2 minutes ago", options "Options for qwen3:14b", drag "Drag to reorder"); "Add Model"; footnote "Summaries use the first model in your list that’s ready, on any of your devices. Chat uses the first one that’s ready on this iPhone. Drag to change the order; new models are added at the bottom."; "If a preferred model isn’t ready" / "Use the next one" (the wait); "Summary instructions" / "Default"; footnote "Summaries and titles are made on your own devices by the models in this list." with "More".
- **iCloud:** "Sync with iCloud" switch; "Sync audio" switch; then the status lines "Up to date · 2 min ago" and "Audio waits for Wi-Fi · 3 recordings" (the existing status and audio status texts); "Sync Now" and "Sync Audio Now" side by side; footnote "Transcripts, summaries, audio, speaker labels, tags and voice profiles sync through your private iCloud. Audio moves on Wi-Fi as a compressed copy, about 15 MB an hour, and counts towards your iCloud storage." with "More"; then "Remove iCloud Copy…" (red) alone in a card.
- **Sharing:** section "People you share with": rows with the person's disc, name, "3 recordings · Work" or "Nothing shared yet", and the state at the right ("Accepted", "Invited", "Waiting"); "Add Person…"; section "Shared with me": the sender's disc and name with "Stop Receiving…"; "Paste Invite Link…"; footnote "Each person gets a copy of what you share, on their own devices, through iCloud. Voices are never shared; speaker names go as text." with "More". A person row opens the person page.
- **Person (S-iPhone-Person):** back "Sharing", title the person's name. "Your name as Sam sees it" field (the existing `senderName`). Then a status card "Sam" / "Accepted" (or "Invited", "Waiting for Sam to accept"), "Manage Invitation…" and "Copy Invite Link", footnote "The link works only for the people you invited." Section "Tags" (a space counts as a tag here until spaces are shareable, `spaces.md` "Open"): a row per shared tag with its level ("Work" / "Transcript and summary"); section "Recordings": a row per shared recording with its level ("Site handover with Karan" / "Summary only"); tapping a row opens the share sheet for it. Bottom: "Stop Sharing with Sam…" (red). Release 2 adds the contact and the voice link (`contact-sharing.md`).
- **Always-on:** "Always-on listening" switch with the status under it ("Listening · last 48 min"); footnote "Listening with the built-in microphone, even with AirPods connected. Only the last hour is kept on this iPhone. Turning this off deletes what wasn’t saved." (the existing `AlwaysOnCopy.settingsFootnote` variants for other states).
- **About:** "Version 0.8.0 (412)"; "Acknowledgements"; section "Troubleshooting": "Copy voice matching log", "Copy sync log"; footnote "All audio is processed on this device."

## Mac (`Apps/Mac/Sources/Settings/MacSettingsWindow.swift`)

- A window 880 wide (minimum 760 by 560), resizable in height, with a sidebar 216 wide (55 % white, a hairline at its right). Its list (`SettingsPanes`), each row 30 high with a symbol, the name and the suffix above:
  - "Overview"
  - heading "Your data": "iCloud", "Sharing", "Claude"
  - heading "Recording": "Recording", "Always-on", "Shortcuts", "Dictation"
  - heading "App": "Summaries", "General", "About"
- The selected row is accent-tinted (12 % accent, text `#1B45C9`, semibold). ⌘[ and ⌘] or ↑/↓ in the sidebar move between panes; the last pane shown is remembered per Mac. Opening Settings from a notice opens its pane (the Now card's "iCloud needs a decision" opens iCloud, "Shortcuts need permission" opens Shortcuts, `home-timeline.md`).
- The pane (padding 16/24): title (20 pt bold), then cards (white, hairline border, radius 14) and footnotes as below.

Panes:

- **Overview:** the "Where your recordings are" card as on the iPhone ("This Mac", "iCloud", "Sharing", and a fourth step "Claude" / "On · reads transcripts on this Mac, never audio"); then a card of state rows: "Speech models" / "Parakeet TDT v3 · Ready", "Always-on listening" / "Listening · last 48 min", "Version 0.8.0 (412)". Each step and row opens its pane.
- **Recording:** "Default source" / "Microphone and Mac audio" (menu); "Language" / "Automatic"; footnote "New recordings include your Mac’s audio, such as calls. Use headphones so the other side isn’t recorded twice. Let people know you’re recording." (with Microphone as the source: "New recordings use the microphone only."); section "Calls": "Ask to record calls" switch with the `call-prompt.md` footnote "When another app on this Mac starts a call, Transcribe asks at the top right of the screen whether to record it, and when a call it is recording ends, whether to stop. Nothing is recorded unless you choose Record. It notices a call only from which apps are using the microphone and speakers, without listening to the call or reading your screen or calendar."; section "Speakers": "Identify speakers", "Recognise saved voices", footnote "Speaker separation runs on-device once a recording ends."; section "Speech models": "Speech models" / "Parakeet TDT v3 · Ready" with "Details…" (the existing models sheet).
- **Always-on:** as on the iPhone, "on this Mac"; the menu bar icon setting stays in this pane if it exists today.
- **Shortcuts:** three rows, each title with a subtitle and the shortcut button and "×" ("Turn off this shortcut"): "Start or stop a recording" / "Works from any app" / "fn Z"; "Dictate (hold to talk)" / "Hold, speak, let go to paste" / "fn X"; "Dictate hands-free" / "Press to start, press again to paste. Esc cancels." / "fn ⇧ X"; "Reset to Defaults"; section "Permissions": "Accessibility" / "Dictation pastes by pressing ⌘V for you. Transcribe uses it only to paste your dictation." with "Allowed" (or the existing "Turn on pasting" setup), "Clipboard" / "Without this, dictated text replaces what was on your clipboard." with "Keep my clipboard…"; footnote "Shortcuts work while Transcribe is open, even behind other apps. Transcribe watches only for these key combinations; it never records, stores or sends anything else you type." with "More"; "No fn key, or one macOS can’t see?" (the existing help).
- **Dictation:** "Learn from my fixes" switch with "Fix a misheard word in Edit › Copy Last Dictation… and Transcribe adds it here."; section "Dictation words" with "Syncs with iCloud" at the right (or "On this Mac" with sync off): rows "Niamh" / "heard as Neave, Neve" with a delete button ("Delete Niamh"); the field "Add a word or name" and "Add"; footnote "Transcribe uses this list to recognise these words when you dictate on this Mac. The list syncs with iCloud when Sync with iCloud is on. Dictated text itself is never saved."; "How dictation pastes, and what stays on this Mac". (Moved out of today's Shortcuts tab.)
- **Summaries:** as on the iPhone, Mac wording ("on this Mac"), with a row's action button when it has one ("gemma3:12b on this Mac · Server not running" with "Open Ollama"), "Add Model…", footnote with "More", section "When a model isn’t ready": "If a preferred model isn’t ready" / "Use the next one", section "Summary instructions" with "All your devices": "What to put in a summary" / "Default" with "Edit…".
- **General:** as on the iPhone, with the footnotes "The Copy button always includes speakers and times. Use its menu to copy text only. Hide filler words also applies to dictation." and "Emoji or Symbols. Symbols draws each tag’s emoji as a matching SF Symbol in the sidebar, lists and tag picker; the tag’s name keeps its emoji. This Mac only." (The board says "sidebar": after the swap there is no sidebar, so the text reads "in lists, menus and the tag picker".)
- **iCloud:** the switches; "Up to date · 2 min ago" with "Sync Now" on the same row; "Audio waits for Wi-Fi or Ethernet · 3 recordings" with "Sync Audio Now"; footnote "Transcripts, summaries, audio, speaker labels, tags and voice profiles sync through your private iCloud. Audio moves on Wi-Fi or Ethernet as a compressed copy, about 15 MB an hour, and counts towards your iCloud storage. Speech is still processed on each device." with "More"; a card "Remove iCloud Copy…" / "Deletes the copy in iCloud. This Mac keeps its library and its audio." with the "Remove iCloud Copy…" button.
- **Sharing:** as on the iPhone, footnote adding "Shared audio is kept once in your iCloud, even when Sync audio is off."; the person page opens in the pane with a back button.
- **Claude:** "Let Claude read transcripts" switch with "On"; the existing explainer ("Claude Code and Claude Desktop on this Mac can list your recordings, and those others share with you, and read their transcripts and summaries, with times and speaker names. They can’t change anything or play audio. What Claude reads is sent to Anthropic, and Claude keeps it in its own chats and logs; deleting a recording here doesn’t remove those copies. This includes recordings synced from your other devices."); when a space has Claude off, a line "Claude doesn't read: Personal" with each space's name opening its page (`spaces.md`); section "Waiting for you" (only with a request): "“Claude Code” wants to read transcripts" / "Code 4127" with "Don’t Allow" and "Allow"; section "Add Transcribe to Claude": "Add to Claude Code" / "Copy Command", "Add to Claude Desktop…" / "Install", "Copy Claude Desktop Config" / "Copy"; section "Allowed apps": "Claude Desktop" / "Allowed 30 Nov" / "Remove…"; "How allowing works".
- **About:** "Transcribe" / "Version 0.8.0 (412)" with "Update Available… 0.8.1" when one waits (else "Check for Updates…"); "Check for updates automatically" switch; footnote "Transcribe asks w2solutions.ai whether a newer version exists: once a day if automatic checks are on, and whenever you choose Check for Updates. It sends no recordings, transcripts or names." with "More"; "Acknowledgements…"; section "Troubleshooting": "Copy voice matching log" / "Copy", "Copy sync log" / "Copy"; footnote "All audio is processed on this device." (Updates are in About; there is no Updates pane.)

## Accessibility identifiers (`AX+Settings.swift`)

`settings.screen`, `settings.where` (the card), `settings.where.device`, `settings.where.icloud`, `settings.where.sharing`, `settings.where.claude` (Mac), each with its state as value; `settings.row.alwaysOn|recording|summaries|general|about` (value: the state); Mac sidebar `settings.pane.overview|icloud|sharing|claude|recording|alwaysOn|shortcuts|dictation|summaries|general|about` (value: the suffix); `settings.person.<i>` for Sharing's people; `settings.person.senderName`, `.manageInvitation`, `.copyLink`, `.stopSharing`. Controls inside panes keep their existing ids.

## Tests (to write with the logic)

- `SettingsOverviewTests`: every state of the table, the problem states, the short forms for the Mac sidebar, the first ready model in Summaries, sharing counts and the "Receiving from" forms.
- `SettingsPanesTests`: the pane list and order, the pane a notice opens.
- UI tests (tranche 3.2, 3.3): each pane opens from the list and the sidebar with the canvas seed and shows its state.

## Not yet verified

- Nothing here is built. It will be built and tested with fakes only (`swift test`, the iPhone simulator, Mac UI tests only when Liam schedules tranche 3.3). The Mac window size and the sidebar's keyboard paths have not been tried on a real Mac. The version strings on the boards ("0.8.0 (412)", "0.8.1") are examples; the real ones come from the bundle (no version bump, decision 8).
