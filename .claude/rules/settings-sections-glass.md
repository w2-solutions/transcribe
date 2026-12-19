---
paths:
  - "Apps/iPhone/Sources/Settings/**"
  - "Apps/Shared/Sources/Sync/SyncSettingsSection.swift"
  - "Apps/Shared/Sources/Settings/Sections/SettingsListRows.swift"
  - "Apps/Shared/AccessibilityIDs/AX+AIAccess.swift"
  - "Apps/Mac/Sources/Claude/ClaudeSettingsSection.swift"
---

# Shared Settings sections and the iPhone's Settings in the glass build (workstream W8, 2026-12-19)

Built on the branch `claude/project-thread-vx2bjo` on 2026-12-19 **without a Swift toolchain: nothing here has been compiled or run.** The Mac Settings window and its panes are in `settings-glass.md` (W7); Summaries & Models is in `model-providers-ui.md` "Glass build"; the AI app access pane's summary is in `claude-access.md`. A new file because `claude-access.md` and `sharing-ui.md` are at their size limit.

## What was built

- **AI app access (`ClaudeSettingsSection`, Mac)**: see `claude-access.md` "AI app access pane (glass build)". Details: the section measures its own width (`onGeometryChange`) and puts "What they can read" beside "Add Transcribe to an app" from 560 pt, one under the other below that. A space's count is every recording whose `spaceID` is that space; "Recordings in no space" counts those with no space or a space that is not here (the rule `ClaudeSpaceGate.reads` uses). A switch that cannot be saved shows the alert "Couldn't save the space. Try again." Allow is `PillButtonStyle(.primary)`. Under Allowed apps: "Adding an app with a button above also allows it, for 10 minutes. Any other app asks first, with a code to check." (`AX.AIAccess.allowedFootnote`), then How allowing works as before.
- **iCloud (`SyncSettingsSection`)**: each switch has a line under its title; on the Mac the status card sits under the heading "Now"; a new block "What syncs" (iPhone: Transcripts, summaries and titles; People and their voice profiles; Audio, only while this iPhone's Sync audio is on) or, on the Mac, "What syncs, and what never does" as two cards ("Syncs through your private iCloud", "Stays on this Mac" with the note that a voice learned on another device is asked about first). It shows with sync on or off. The words are `SyncWhatSyncs` in that file; each restates a product rule of `CLAUDE.md`, so change one only with its rule. Ids `AX.PhoneSettings.whatSyncs`, `.staysHere`. Every control, dialog and id of the page is as before.
- **Sharing (`SharingSettingsSection`, `AddPersonForm`, `PasteInviteLinkSheet`)**: not edited. PR 112's Contacts-first rows are exactly as they were (`contact-sharing-new.md`); the only change it sees is the row kit's capsule pill on the Mac.
- **Always-on (`AlwaysOnSettingsSection`)**: not edited.
- **iPhone root (`SettingsHome`)**: the where card, then `SettingsPagesModel.phoneGroups`: a small heading and a `ListCard` per group ("Record": Recording, Always-on; "After recording": Summaries & Models; "Your data": iCloud, Sharing; "App": General, About). iCloud and Sharing are both steps of the where card (`AX.Settings.whereStep`) and rows under "Your data" (`AX.Settings.row("icloud")`, `row("sharing")`). Headings: `AX.PhoneSettings.groupHeading(i)`. No Calls, Dictation or AI app access on the iPhone; no Models row on the root.
- **Row kit**: `SettingsListToggle.subtitle`, the capsule pill (`model-providers-ui.md`).

## Left out (boards drew them)

- The pending request as a floating card with the code in a box (it stays a row of "Waiting for you"); the coloured dot before a space's name.
- iPhone Always-on page: the intro line, "It pauses by itself" chips, the orange-dot and Notifications rows and the law note (no kit copy for them; the consent sheet still says the law part).
- iPhone Sharing page: "Your name" as a first row, and "Never shared" on the Mac (PR 112's rows stay exactly).
- The root's coloured icon tiles and "English" as Recording's value (the rows are the kit's `SettingsStateRow` with `SettingsOverview`'s states).

## Not yet verified

- Nothing compiled. Least sure: `SyncSettingsSection.whatSyncs` (a `@ViewBuilder` property with `#if os` branches in an extension), `ClaudeSettingsSection.spacesCard` (`ForEach` over enumerated spaces inside `ListCard`, and `recordings.count { … }` with a multi-statement closure), and the `#if os(macOS)` row inside the Summaries `ListCard`.
- No UI test was changed or run. Expected to need W12: Mac tests that look for `AX.MacSettings.Claude.unreadSpaces` being present (none today; `MacSettingsRedesignTests.testClaudePaneShowsTheNoSpaceSwitchWhileOn` only asserts it is absent, and asserts the pane title "AI apps"); iPhone tests reading `AX.Settings.row("models")` (`model-providers-ui.md`); iPhone tests that expect one card of rows on the root still find each row by id.
- The two-column threshold (560 pt) and whether the setup rows' titles fit beside their pills at that width are guesses.
