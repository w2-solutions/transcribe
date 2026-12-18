---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Spaces.swift"
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Filing.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/Spaces*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SpaceFiling*.swift"
  - "TranscribeKit/Sources/TranscribeMCPHost/LibraryReader.swift"
  - "TranscribeKit/Sources/TranscribeMCPHost/ClaudeSpaceGate.swift"
  - "TranscribeKit/Tests/TranscribeMCPHostTests/*Space*.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/SpaceSwitcher*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*Space*.swift"
  - "Apps/Shared/Sources/Spaces/**"
  - "Apps/Shared/AccessibilityIDs/AX+Spaces.swift"
  - "Apps/Shared/AccessibilityIDs/AX+Spaces2.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/ManageSpacesModel.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SpaceDetailModel.swift"
  - "UITests/iPhone/SpacesRedesignTests.swift"
  - "TranscribeKit/Sources/TranscribeFakes/Seeds+Canvas.swift"
---

# Spaces

A space is a main category the user names (Work, Personal, Footy club, Renovation). A recording is in at most one space; tags stay as finer labels inside it. Decided 2026-12-16 with the rest of the redesign (Liam: "go with your recommendations"; the lead's `contracts.md` in the project files is the source, decisions 2, 3 and 4). Boards: Spaces-How (a space's page) and Spaces-Manage (the list of spaces), with the space switcher drawn on Main, A2-Mac, P-iPhone-People and P-Mac-People. Status: specified 2026-12-16; the store, the pure helpers, the share projection's space rules and the same-name repair (tranche 1.3, see "Store as built") and filing (1.4) built 2026-12-16 with no compiler; Claude (1.8) and the screens (2.9) are separate. All of it compiled and its tests passed at gate G2 (G1 fixed three space tests); since the swap of 2026-12-16 the switcher and the spaces screens are part of the only UI (`redesign-status.md`). The home screen that shows the switcher is `home-timeline.md`; People in a space is `people.md`; the tag set it shares is `schema-v6.md` and `voice-tags.md`.

## Decisions

- **A space is a tag of kind space.** No new record type: a space is a `Folder` (`Tag`) with `kindRaw == "space"` (`TagKind.space`; nil or "tag" is an ordinary tag; read it through `Folder.kind`). So spaces and tags share one namespace: a space cannot take a tag's name or the other way round (`Folder.nameKey`; the error reads "A tag is already called “Work”." or "A space is already called “Work”."). Names follow the tag rules (1 to 40 characters after trimming, an emoji allowed).
- **Order.** `Folder.spaceOrder` (Int, spaces only) is the order in the switcher and in Manage spaces. New spaces go last (max + 1). Reordering rewrites every space's order as 0, 1, 2… Two devices that reorder at once: the last write wins per field; equal orders sort by name (`Folder.displayOrder` as the tie-break) so the list never jumps.
- **A recording's space** is `Recording.spaceID` (a space's id, or nil), never a member of `Recording.tagIDs`. Tag filters, the tag picker, Manage tags and "Group by tag" list `kind == .tag` only; the space switcher and Manage spaces list `kind == .space` only. A recording keeps its tags when it moves between spaces.
- **People in a space** are the voices whose `VoiceProfile.tagIDs` (Tom's #86 field) holds the space's id. A person can be in several spaces. The user's own voice ("You", `isMe`) can be in a space but never counts for filing.
- **Voices are recognised in every space, as today.** A space never changes matching, suggestions or learning (board text: "Voices are recognised in every space, as today. A space only decides where a recording is filed and who can see it.").
- **Shared copies are never in a space** (decision 4): recordings others share with the user show under All only (and in Search under Whose → Shared with me). The Main board draws "Quote for the deck" with "Personal" in its time gutter; that is wrong by this decision: a shared copy's gutter shows its time only.
- **Rules** are `Folder.spaceRulesData`, JSON `SpaceRules { filingDeviceIDs: [String], claudeCanRead: Bool }` in TranscribeCore; nil or a missing key decodes to the defaults (`[]`, `true`), and unknown keys are ignored. A device id is `LibraryDevice.id.uuidString` (`DeviceRecordID`).
- **Everything syncs** (kind, order, rules, a recording's space and whether it was set by hand) as fields of the existing `Folder` and `Recording` records. `VoiceProfile.contactIdentifier` is the only new V11 field that does not sync (`contact-sharing.md`).

## Filing a new recording (decision 2; `Features/SpaceFiling.swift`, one pure function)

Built 2026-12-16 (tranche 1.4, branch `rd/t1-filing`): `SpaceFiling.decide(_ input: SpaceFiling.Input) -> SpaceFiling.Decision` (`.unchanged` or `.file(spaceID:reason:)`, the reason `.person(profileID:)` or `.device(deviceID:)`), `SpaceFiling.space(for:)`. `.file` may name the space the recording is already in (with its reason); the store then writes nothing. The input carries the speakers (profile, label, discarded, `totalSeconds`, the profile's space ids), "You" (`meProfileID`), this device's `LibraryDevice` id, the spaces in space order, `spaceSetByHand`, the current space, the `Trigger` (`.ready`, `.naming`), `madeOnThisDevice` and `spaceFieldsWritten`.

1. A recording whose `spaceSetByHand == true` is never changed. Filing writes `spaceSetByHand = false` only (`setSpace(_:byHand: false)`); it never sets it true. Nothing is filed while no space exists, or on a recording made on another device.
2. **Candidates** are the recording's speakers that are recognised (label `autoLabelled` or `named`, with a profile; never `suggested`, `unnamed`, a name kept with Remember off, or a discarded voice), whose profile is not `isMe` and is in at least one known space (space ids that name no space here are ignored). Seconds are `RecordingSpeaker.totalSeconds`; two speakers named as one person add up.
3. No candidate → the device rule (step 6).
4. Order candidates by seconds, most first (equal seconds by profile id, so input order never matters). If any other candidate has the same whole number of seconds as the first (rounded) and is not in exactly the same spaces → a tie → the device rule (every such candidate counts, not only the second, so a three-way tie never depends on profile ids).
5. The first candidate is in one space → that space ("Filed in Work, because Karan is a Work person."). In several → score each of those spaces by the seconds of every candidate in it (whole seconds); the highest wins (same reason line, naming the first candidate); equal scores → the device rule.
6. **Device rule:** the spaces whose `filingDeviceIDs` hold this device's id. One → that space ("Filed in Work, because it was recorded on MacBook Pro.", the device's name from its `DeviceReport`, else "this iPhone" / "this Mac" from `DevicePlatform(channel: localChannel)`). Several → the first in space order. None → unchanged (no space, or the space it already has).

When filing runs (`Store/LibraryStore+Filing.swift`):

- `fileIntoSpace(recordingID:trigger:) throws -> SpaceFiling.Decision` (public, saves with `saveAutomatically()` only when it wrote), and `applyFiling(to:trigger:) -> (decision, changed)` (internal, no save, for hooks inside a store write that saves itself).
- Only on the device that made the recording. `.ready` is trusted (processing only runs on the recording's own device; sync inserts recordings ready). For `.naming` the store checks `isOwnCapture`: the audio file is a `.wav` that exists here (`AppPaths.newAudioFileName`; captures, imports and always-on saves all use it, audio sync's downloads are `.m4a`, a synced row's `.wav` is not here) and the recording's channel is this device's. Recordings that arrive by sync are never filed here.
- Once when the recording becomes ready, and again each time the user names, confirms or corrects a speaker in it, as long as `spaceSetByHand` is not true. A recording already in a space is not moved to "no space" by a later run that finds nobody; it is moved only to another space.
- On `.ready`, while at least one space exists, a recording whose space fields were never written gets `spaceSetByHand = false` even when no space is chosen: the mark that filing ran here. A naming files only a recording with that mark (`spaceFieldsWritten`), so recordings made before V11 (fields nil) are never filed, not even by a naming, and nothing files old recordings in bulk by itself (Sort Into Spaces, which the user starts, does: `spaces-sort.md`). With no space at all nothing is written, so a library without spaces syncs exactly as before.
- **Hooks (added by the lead when tranche 1 merged):** `applyFiling(to: r, trigger: .ready)` just before the `try context.save()` of `LibraryStore.applyMatches` and `finishWithoutMatching` (a recording with no speech still gets the device rule), and `applyFiling(to: r, trigger: .naming)` after `rebuildSearchText(r)` in `LibraryStore.nameSpeaker` (which `confirmSuggestion` and the Name sheet go through). Filing then rides the same save.

Reason lines (`SpaceFiling.Explanation`, `Features/SpaceFiling+Reason.swift`; `LibraryStore.spaceExplanation(recordingID:)` reads the store; shown on the transcript's space control, and as the first line of the space sheet):

| Case | Line |
|---|---|
| By person | Filed in Work, because Karan is a Work person. ("an" before a vowel: "an Office person") |
| By device | Filed in Work, because it was recorded on MacBook Pro. |
| By hand | You put this in Work. |
| No space, nothing matched (or a space not here) | Not in a space. Choose one to file it. |
| Synced from another device, filed there | In Work. |

The reason is computed when shown from what the recording holds now (no stored reason). If the space was set by hand it is "You put this in Work."; else if the person rule picks the current space, the person line (on any device); else if the current space's rules list this device and this device made the recording, the device line; else "In Work.".

## Let Claude read (decision 3; `TranscribeMCPHost/LibraryReader.swift`, `ClaudeSpaceGate.swift`)

Built 2026-12-16 (workstream 1.8, branch `rd/t1-claude`), without a compiler; compiled and `LibraryReaderSpaceTests` run at G2; never against a real Claude client.

- Each space's "Let Claude read Work" switch is `SpaceRules.claudeCanRead`, on by default (and for every space made before the switch existed). Off: Claude access does not list, search, read or count that space's recordings.
- **Recordings in no space** follow a per-Mac setting, "Let Claude read recordings in no space" (`AppSettings.claudeReadsNoSpace`, key `settings.claudeReadsNoSpace` behind `fakeKeyPrefix`, default on, never synced; shown in Settings → Claude, tranche 2.11). Only the Mac reads, so no synced place is needed. A recording whose `spaceID` names no space here (deleted on another device, not arrived yet, or a folder that is a tag) counts as in no space.
- **How** (`ClaudeSpaceGate`, a pure `Sendable` value built per tool call from every `Folder` and the setting): `LibraryReader` drops hidden recordings straight after its fetch (`readyRecordings(_:gate:)`), before any filter, search, snippet, summary or count, so nothing of them reaches a reply. `get_transcript` of a hidden recording answers exactly as for an id nothing has (as for an unfinished one); a shared copy with that id never stands in for it. The setting is a closure (`LibraryReader(…, readsNoSpace:)`) asked at every call, and the rules are read from the store at every call, so a change takes effect at the next call.
- **Names Claude sees.** A space is never a tag: the tag index holds `kind == .tag` only, so a space never shows in a recording's `tags:` or in the list of tags an unknown `tag` gets. A tag that hidden recordings carry and no readable recording (any stage) does is not named or matched (it would say what is in the space); tags on no recording and tags only voices carry stay named. `tag` given the name of a readable space finds the recordings in that space (Claude sees `space:` on a recording and has no other way to ask); a hidden space's name reads as a name nothing has. Claude may see the space of a recording it can read (`ClaudeSpaceGate.visibleName(of:)`), never the name of one it cannot: a list item and a transcript header carry "space: Work" (`MCPRecordingSummary.space`, set by `LibraryReader.summary` through the gate; nil for none and for shared copies), and the `tag` argument's description says it also takes a space's name. The setting reaches the reader through `ClaudeAccess(…, readsNoSpace:)`, which the Mac app passes from `AppSettings`.
- Shared copies are never in a space, so neither switch hides them; Claude's reading of shared copies is unchanged (`claude-access.md`).
- The space switch syncs (it is in the space's rules), so turning it off on the iPhone hides the space from Claude on every Mac. Settings → Claude on the Mac lists the spaces Claude cannot read ("Claude doesn't read: Personal") under its main switch: `ClaudeSpaceGate(folders:).unreadableSpaceNames` (space order).
- Tests (`TranscribeMCPHostTests/LibraryReaderSpaceTests`): `aHiddenSpaceDisappearsFromEveryTool` (canvas seed, Personal off: list, count, search by transcript and title, speaker filter, tag, read by id equal to an unknown id's reply, no word of it in any reply, and back on), `aReadableSpaceIsFoundByNameAndSharedTagsStayNamed`, `noSpaceSettingOffHidesRecordingsInNoSpace`, `aSpaceThatIsNotHereReadsAsNoSpace`, `searchSpeakersAndSummariesNeverReachAHiddenRecording`, `aSpaceIsNeverListedAsATag`, `sharedCopiesAreUntouched`, `theGateReadsSpacesAndNoSpace`, `theGateIsBuiltFromSpacesOnly`.

- **Suggest a space** (2026-12-18, `claude-summaries.md`): when the rules leave a recording made here in no space and nobody set one by hand, the model for tags and spaces may pick one after the first summary (not by hand, so a later rule may still move it).

## Space switcher (`TranscribeDesign/Components/SpaceSwitcher.swift`, tranche 1.10)

- A single horizontal row of names, scrolling sideways, at the top of Recordings, People and Search (iPhone) and above the list on the Mac's Recordings and People. Order: "All", then every space by `spaceOrder`, then on Recordings only a "+" button (accessibility label "New Space") that opens New Space.
- The selected name is ink and bold with `aria-current`; the rest secondary. One selection for the whole app on that device, shared by Recordings, People and Search, remembered across launches and never synced (lead: `AppSettings.selectedSpaceID`, nil = All). When the selected space is deleted, or deleted on another device, the selection falls back to All.
- Scoping: Recordings shows recordings whose `spaceID` is the space (no shared copies, decision 4); People shows people in the space and unnamed voices heard in its recordings; Search starts with the selected space as its Spaces filter (the user can remove it there). All shows everything, shared copies included.
- With no spaces at all, the row shows "All" and "+" only, on both (the Mac hid it until 2026-12-18; People's row, which has no "+", is still hidden on the Mac then). See "Space options" for "No space" and Edit.
- Touch and hold a space name (iPhone) or right-click it (Mac): Open Space, Rename…, Manage Spaces…, Delete Space….
- Ids: `spaces.switcher`, `spaces.switcher.all`, `spaces.switcher.item.<slug>` (`AccessibilityID.slug(name)`), `spaces.switcher.new`.
- As built (tranche 2.1, 2026-12-16, no compiler): `Home/SpaceSwitcherView.swift`, `SpaceSwitcherView(showsNewButton:onNew:)` with `onNew` now optional (nil: it presents `NewSpaceSheet` itself and selects the new space). Its menu has Open Space and Manage Spaces… only (the lead's brief for 2.1; Rename and Delete are on the space's page), both pushed on `Router.path`. The fallback to All is `HomeScreen.fallbackSelection` (kit, tested), run whenever the spaces change. Mac: `.compact`, hidden with no spaces.

## Manage spaces (Spaces-Manage; `Apps/Shared/Sources/Spaces/ManageSpacesView.swift`)

Opened from the switcher's Edit, a switcher name's menu, and on the Mac from View → Manage Spaces… (the ⋯ menu until 2026-12-18; on the Mac that route showed the bare view with no stack, so "No space" and the rows did nothing: fixed by presenting `ManageSpacesSheet`). iPhone: pushed, with "Recordings" as the back button. Mac: a sheet, 480 wide, with Done.

- Title "Spaces". One card of rows in space order: a drag handle (label "Drag to reorder Work"), the name, and "42 recordings · 6 people" (recordings with that `spaceID` in the library, people with the space in `tagIDs`; "1 recording", "1 person", "No recordings" and "No people" for the edge cases), then a chevron. A row opens that space's page.
- Below the card: "New Space…" (opens New Space).
- Footnote: "Drag to change the order. Recordings shows your spaces in this order; swipe the row of names to reach the rest." (Mac: "Drag to change the order. Recordings shows your spaces in this order.")
- Section "Not in a space" with one row "No space" and "5 recordings" (library recordings with `spaceID == nil`); it selects No space in Recordings' switcher and goes back to Recordings (the Mac sheet closes). Built 2026-12-18; until then it pushed a separate list (`NoSpaceView`, deleted). Under it, "Sort Into Spaces…" (`spaces-sort.md`) while a space exists and something is in no space.
- Footnote: "Open a space to rename it, choose its people and rules, or delete it. Deleting a space deletes no recordings: they stay in All, without a space."
- Ids: `spaces.manage`, `spaces.manage.row.<i>`, `spaces.manage.row.<i>.handle`, `spaces.manage.new`, `spaces.manage.noSpace`.

## New Space

A small sheet: title "New Space", a name field (placeholder "Name", focused, 40 characters), "People" (optional: the people picker below, empty), Cancel and Create (disabled while the name is empty or taken; the taken message shows under the field). Creating puts it last and selects it in the switcher. Id `spaces.new`, `spaces.new.name`, `spaces.new.create`.

## A space's page (Spaces-How; `Apps/Shared/Sources/Spaces/SpaceDetailView.swift`)

The board is titled "How a space works" because it explains the idea; in the app the page's title is the space's name and the explainer paragraph shows only until the user has opened any space page once (`AppSettings.spaceExplainerSeen`, per device): "A space is a main category. You name each one and can have as many as you like. A recording is in one space, and tags stay as finer labels inside it."

Sections, in order (each a white card, radius 20, rows 52 high, as the board):

1. **"What puts a recording in Work"**
   - "People" / "Karan, Priya and Mei" (sorted by name; four or more read "Karan, Priya, Mei and 2 others"; none reads "No one yet") → the people picker.
   - "New recordings on" / "MacBook Pro" (the device names from the rule; "This iPhone" for the device itself; none reads "No device") → the device picker.
2. **"Rules for Work"**
   - "Let Claude read Work" switch (on by default). On the iPhone the row adds the subtitle "Claude reads on your Mac, when Claude access is on there." only while no Mac in the library has reported Claude access on (lead: read from the device list; until that report exists, always show it on the iPhone).
   - "Share all of Work with" / "No one" (or "Sam", "Sam and Dana") → the share sheet for the space (`ShareSheetModel` with the space as its target; `contact-sharing.md` for release 2). Release 1 needs the share projection to match a space rule by `Recording.spaceID` (see "Open").
3. **Footnote:** "Voices are recognised in every space, as today. A space only decides where a recording is filed and who can see it."
4. **Bottom:** "Rename Space…" and "Delete Space…" (red). Delete asks: title "Delete “Work”?", message "Its 42 recordings stay in All, without a space. People stay too.", buttons "Delete Space" (destructive) and "Cancel". Deleting sets `spaceID = nil` and clears `spaceSetByHand` on its recordings (so a later naming may file them again), removes the id from every voice's `tagIDs`, deletes its share rules after the same confirmation the tag delete gives when shares exist, and deletes the `Folder`.

People picker: a list of saved voices (not "You"), each with its colour chip and a checkmark, sorted by name; changes apply at once (writes the voice's `tagIDs`); an empty state "Name a voice first. People you name show here." Device picker: the library's devices (`LibraryDevice`, this device first as "This iPhone" / "This Mac", others by their report name), each with a checkmark; a device that has not been seen for 30 days reads "MacBook Pro · last seen 3 Oct".

Ids: `space.detail`, `space.people`, `space.devices`, `space.claude` (switch), `space.share`, `space.rename`, `space.delete`, `space.deleteConfirm`, `space.peoplePicker`, `space.peoplePicker.row.<i>`, `space.devicePicker.row.<i>`.

## The screens as built (tranche 2.9, 2026-12-16, branch `rd/t2-spaces`; no compiler)

- **Files** (`Apps/Shared/Sources/Spaces/`): `ManageSpacesView`, `SpaceDetailView(spaceID:)`, `NewSpaceSheet(onDone: (UUID?) -> Void)` (onDone gets the new id, or nil on Cancel; the sheet dismisses itself either way) and `RenameSpaceSheet` with the shared `SpaceNameField` (`NewSpaceSheet.swift`), `SpacePeoplePicker`, `SpaceDevicePicker` and `SpacePersonRow` (`SpacePickers.swift`), `NoSpaceView`, and `SpacesCommon.swift` (`SpacesPage`, `SpacesValueRow`, `SpacesActionRow`, `SpacesNoteRow`, `SpaceRecordingRow`, `SpacesMetrics`, the environment values `spacesInSheetStack` and `closeSpacesSheet`, and on the Mac `SpacesMacSheet`, `ManageSpacesSheet`, `SpaceDetailSheet`). Logic and every word: `Features/ManageSpacesModel.swift` and `Features/SpaceDetailModel.swift` (`SpaceDetailModel`, `SpacesCopy`); tests `ManageSpacesModelTests`, `SpaceDetailModelTests`. Extra ids: `AX+Spaces2.swift`.
- **Manage Spaces.** Counts come from the screen's own `@Query` rows through `ManageSpacesModel.counts` (the store's rules: a dangling `spaceID` is no space), so they follow every change. Reorder: drag a row's handle (`equal` glyph, 30 pt, the space's id as text) onto another row: the dragged space takes that row's place (`ManageSpacesModel.dropping`); the row's context menu and the handle's VoiceOver actions have Move Up and Move Down (`moving`); each writes `reorderSpaces` once. `List`'s `onMove` was not used: it puts the handle at the trailing edge, against the board. "No space" opens `NoSpaceView` (the recordings in no space, newest first): the home has no no-space selection yet (`AppSettings.selectedSpaceID` is a space or All), so Recordings cannot be scoped to it.
- **Navigation.** iPhone: Manage Spaces pushes `Route.space(id)` on the router; the pickers and "No space" are `navigationDestination(isPresented:)`. Mac: `ManageSpacesSheet` / `SpaceDetailSheet` wrap the views in their own `NavigationStack` (480 wide, Done, Esc) and set `spacesInSheetStack`, so a space's page opens inside the sheet (`navigationDestination(item:)`). Opening a recording from the sheet closes it and sets `router.path = [.transcript(id)]`, which `MacRootView.absorb` turns into the selection; pushed (iPhone, or the Mac's detail column) it pushes the transcript. The views also work pushed in the Mac's detail stack as `MacRootView.destination` shows them now.
- **A space's page.** The iPhone title is the navigation title; the Mac sheet draws the name as a heading. The explainer is decided on the page's first appearance and `spaceExplainerSeen` is set then. People counts saved voices only (not "You", not a voice going away); the picker writes `setPeople(toggled)` from every voice carrying the space ("You" kept). Devices: this device first (`LibraryStore.deviceRecordID`, through `env.store as? LibraryStore`), listed even before its `LibraryDevice` row exists; others by join date, named by `ModelRanking.labels` ("MacBook Pro", "Your Mac"); unseen for 30 days adds "Last seen 3 Oct" under the name; ids the rules list that name no device here read "1 other device". The Claude switch writes `setRules`; the iPhone row always carries the "Claude reads on your Mac…" line (no device report of Claude access exists yet). "Share all of Work with" shows only while a share transport exists (as Manage Tags' Share…), its value from `SharingIndex.tagBadges()[spaceID]`, and opens `ShareWithSheet` with `ShareRequest(target: .tag(spaceID), title: name)`. Under the footnote: Rename Space… and Delete Space…, then "Recordings in Work" (the newest five; "Show all 42 in Recordings" selects the space and goes back to Recordings).
- **Delete** asks with `SpaceDetailModel.deleteMessage` ("Its 2 recordings stay in All, without a space. People stay too.", "It holds no recordings. People stay too.", plus " Sam stops seeing the recordings shared through this space." from a fresh index), then `deleteSpace`. The page closes when the folder goes (here or by sync) and clears the selection if it was this space.
- **New Space** creates, then `setPeople` with the people ticked, then selects the space (`selectedSpaceID`). Rename's Save is off while the name is unchanged, empty or taken.
- **UI tests** (`SpacesRedesignTests`, iPhone, canvas seed): the list and counts, Move Down, a taken name then Create, the page's values and the explainer once, the people picker, delete (Cancel, then Delete Space) and "Share all of" with `TRANSCRIBE_SHARING=canvas`. They open Manage Spaces with `TRANSCRIBE_ROUTE=spaces`, which the lead adds to `LaunchRoute` (not in the tree when written).
- **Not yet verified**: compiled at G2 and seen only in G2's iPhone screenshots (Manage Spaces, Work's page); `SpacesRedesignTests` has never run. Doubtful until seen: a drag from a handle inside a `ScrollView` on the iPhone (the scroll may win; the context menu is the fallback), the drop highlight, `navigationDestination(item:)` inside the Mac sheet's stack, the sheet's Done with Esc, the share sheet presented over the Mac sheet, the Form footers' message ids reaching XCUITest. Gaps left for others: (fixed 2026-12-16 by the data review: `SharingIndex` now reaches a space rule by `spaceID` everywhere, so its badges, counts, level prompts and `affectedBy(deletingTag:)` follow spaces); a no-space scope for Recordings (home, 2.1); `Router.dropGone` does not drop a `.space` route.

## Space options (2026-12-18, Liam chose the plan in https://claude.ai/artifact/2qg5b3unaSwXQf9zEDDLyi)

Space options live on the row of spaces, like a browser's tabs: "+" at the end, a tab's own options on the tab.

- **Selection** is `SpaceSelection` (`.all`, `.space(id)`, `.noSpace`; `Features/SpaceSelection.swift`), stored as `AppSettings.spaceSelection`: `selectedSpaceID` plus `selectsNoSpace` (key `home.selectsNoSpace`, per device). Setting `selectedSpaceID` (All or a space) leaves No space. People and Search read `selectedSpaceID`, so No space reads as All there. `Spaces.validSelection(_: SpaceSelection, in:)`: a gone space, or No space with no space left, reads as All; `HomeScreen.fallbackSelection(_: SpaceSelection, spaces:)` writes All then.
- **"No space"** is a name in Recordings' switcher after the spaces (`SpaceSwitcher.NoSpace`, id `spaces.switcher.noSpace`), shown while a space exists and some recording is in none (`Spaces.offersNoSpace`, `Spaces.anyInNoSpace`: nil or a space not here), or while it is chosen. Recordings then shows `TimelineScope.noSpace` (no shared copies, no Show): iPhone `HomeScreen.place(selection:spaces:)`; Mac `MacTimelineColumn` filters the matched recordings and passes `noSpace` to `MacHomeModel.sections`/`empty`. Empty: "No recordings outside a space".
- **Edit** (slider glyph, label "Edit Spaces", id `spaces.switcher.edit`) after "+", while a space exists: Manage Spaces (iPhone pushes `Route.manageSpaces`; Mac `home.manageSpacesRequested`, the sheet).
- **A space name's menu**: Open Space, Rename Space… (`RenameSpaceSheet`), Manage Spaces…, Delete Space… (asks as the space's page does; confirm id `spaces.switcher.deleteConfirm`).
- **The ⋯ menus** keep only Import Audio File…, Always-On and (iPhone, under All) Show (`HomeScreen.MoreItem`). Manage Tags… is in Search's Tag menu (iPhone filter line, Mac header Tag menu) and the Mac's View menu; Manage Spaces… stays in the Mac's View menu.
- Tests: `SpaceSortTests` (the selection, the setting, the Mac scope; with Sort Into Spaces), `HomeScreenModelTests.theMenuInOrder`. UI test helpers open Manage Tags through Search (`portBManageTags`) and the Mac header (`openManageTags`). Both apps build, and those and the iPhone UI tests of this passed (2026-12-18). Not yet verified: the Mac's row and sheets (no Mac UI test was run), and the space menu's Rename… and Delete Space….

## Moving a recording (the transcript's space control)

- The transcript header's subtitle ends with the space name ("Yesterday · 4:10 pm · 42 min · Work", the name semibold; "No space" in secondary when none). Tapping the name (iPhone) or clicking it (Mac) opens the space sheet: the reason line (table above), then the spaces as pills (44 high, radius 22; the current one ink-filled with a checkmark, as the board's "A new recording files itself" card), then "No space" as the last pill. Picking one sets `spaceID` and `spaceSetByHand = true` at once and closes the sheet. Ids: `transcript.space`, `space.sheet`, `space.sheet.item.<slug>`, `space.sheet.none`.
- Other ways: the row menu and the Mac's context menu "Move to Space ▸" (the spaces, then "No Space"), and dragging rows onto a switcher name on the Mac. Each sets `spaceSetByHand = true`.
- The recording screen's space chip (R-iPhone-Recording "Work") shows the space the device rule will give, and choosing one there sets it by hand (`transcript-redesign.md`).
- Shared copies have no space control.

## Store as built (`LibraryStore+Spaces.swift`, `Features/Spaces.swift`; tranche 1.3, 2026-12-16)

Each method is one transaction with at most one save and none when nothing changes, like the tag methods. Sync needs nothing more: the change detector finds the changed `Folder`, `Recording` and `VoiceProfile` rows from the save (`SpacesSyncTests`). Nothing deletes a recording, a voice or audio. Names are the skeleton's (`LibraryStoring` "Spaces"):

- `createSpace(name:) throws -> UUID`: `Spaces.checkName` (the tag rules, an emoji typed first kept; a name any tag or space has by `Folder.sameTag` refused, never reused: `StoreError.invalidName`); kind space, `spaceOrder` = highest + 1 (0 for the first), rules nil (the defaults), `createdAt` the store clock.
- `renameSpace(id:name:)`: the same check excluding itself (another case of its own name is a rename); never merges, unlike `renameTag`; share rules on it take the new name key (`refreshShareRuleKeys`).
- `reorderSpaces(_:)`: the listed spaces first (unknown ids, tags and repeats skipped), then any not listed in their current order; writes `spaceOrder` 0, 1, 2… where it changes.
- `deleteSpace(id:)`: in one save, deletes its share rules (as `deleteTag`: the UI confirms first), puts its recordings in no space with `spaceSetByHand` false (`Recording.setSpace(nil, byHand: false)`), takes the id off every voice (`removeTagEverywhere`), deletes the folder. Another device holding the space strips voices when the delete arrives; the cleared recordings arrive as edits, and until then a `spaceID` naming no space reads as no space.
- `setSpace(_:for:byHand:)`: the id must be a space here (`notFound`; a tag is refused). By filing (`byHand` false) it never changes a recording whose space was set by hand (decision 2, kept here as well as in `SpaceFiling`). `moveRecording(_:toSpace:)` is the by-hand form.
- `setPeople(_:inSpace:)`: exactly these voices carry the space; others lose it; each keeps its other tags; an unknown voice id is refused before anything is written. Goes through `changeVoiceTags`, so not-yet-arrived ids are noted as for tags.
- `setRules(_:forSpace:)`: stores `SpaceRules.encoded()`; rules equal to what the space reads now (device ids compared as stored) write nothing, so the defaults on a space never given rules leave nil.
- `spaces()` (`Spaces.ordered`), `spaceCounts()` (every space here, zeros included; recordings by `spaceID`, people by `tagIDs`, "You" included), `noSpaceCount()` (no `spaceID`, or one naming no space here, so the two add up to every recording).
- Internal helpers for other store files: `spaceFolder(_:)` (a folder of kind space, else `notFound`), `existingSpace(named:excluding:)` (for the tag methods' refusal, below).
- Pure (`Spaces`): `plainTags(_:)` (what any tag list must show), `spaceIDs(_:)`, `checkName(_:among:excluding:) -> SpaceNameCheck` (`.empty`, `.tooLong`, `.taken(kind:title:)` with `message` "A tag is already called “Work”." / "A space is already called “Work”.", `.valid(name:)`), `recordingsText`, `peopleText`, `SpaceCounts.line` ("42 recordings · 6 people").

**Share all of a space** (`ShareProjector`): a `.tag` share rule whose folder is a space reaches the ready recordings whose `spaceID` is it, never by `tagIDs`; a rule on an ordinary tag reaches by `tagIDs` only. `ShareProjectionInput.spaceIDs` holds the rule targets that are spaces (read in `shareProjectionInput()`; an active rule's folder is always here), `ShareRecordingSnapshot.spaceID` the recording's space (never sent: a copy carries no space, its content hash unchanged), and `ShareProjector.reaches(_:recordingID:tagIDs:spaceID:spaceIDs:)` is the one rule for every reader. `LibraryStore.effectiveShares(recordingID:)` follows it too, and the owner's local-intent check (`ShareOwnerCoordinator.localCheck`) also matches a recording's `spaceID` (both applied by the lead when tranche 1 merged).

**Same-name repair** (`InvariantRepair` step 2): folders merge by kind and name (`mergeKey`), so a space and an ordinary tag of the same name never merge. Two spaces of the same name (made on two devices at once) merge into the oldest like tags (`retag`: voices and share rules move), and also every recording in the loser moves to the survivor keeping whether it was set by hand (`retag` never touches `spaceID`, which is right for tag merges), and the survivor takes both spaces' rules (`mergedSpaceRules`: every listed device; Claude reads only if it could read both). The same on every device.

**Tag methods and spaces** (applied by the lead when tranche 1 merged): `existingTag(named:)` never finds a space; `createTag`, `addTag(named:)` (recording and voice) and `renameTag` refuse a space's name with `invalidName`; `setTags` and `addTag(_:toRecording(s):)` refuse a space id (`notFound`); `sameNameSurvivor` matches the kind. Tag lists leave spaces out: `SearchFilters.tags`, `VoiceProfile.tags(resolvingIn:)`, `Recording.tags` and `tags(resolvingIn:)` (a space id an older build put in `tagIDs` is skipped), the tag picker, and the old Library and Mac sidebar (deleted at the swap).

## Seed

`TRANSCRIBE_SEED=canvas` (`Seeds+Canvas.swift`) has the four spaces in order (Work 0, Personal 1, Footy club 2, Renovation 3; ids `Seeds.ID.spaceWork` and so on), Work's rules naming the MacBook Pro (`Seeds.ID.canvasMacBookPro`) with Claude on, Karan, Priya and Mei in Work and Sam in Renovation; Physio appointment and Footy club committee are in their spaces by hand, the others filed. See `home-timeline.md` "Seed".

## Tests (to write with the logic)

- `SpaceFilingTests` (pure, built): each step above, the tie in whole seconds and the tie between people in the same spaces, the multi-space person and equal scores, "You", suggested, unnamed, Remember-off and discarded voices ignored, unknown space ids, seconds added per person, input order, the device rule with one, several and no spaces and an empty device id, set by hand, made elsewhere, a naming on a recording never filed, never moved to no space, the reason lines and the article.
- `SpaceFilingStoreTests` (built): `.ready` files and marks, nobody marks only, no spaces writes nothing, the device rule with this device's id and its report name, "You" and discarded, set by hand, a naming on a pre-V11 recording, on a synced one (no WAV) and on another channel's, a naming moving the recording but never to no space, `applyFiling` not saving.
- `SpacesStoreTests` (built): create (order, defaults, refused names), rename (no merge, share rule key), reorder (skips, ties), delete (recordings, voices, rules, one save), set a recording's space (by hand, filing never over a hand choice, refusals), people, rules, lists and counts (a dangling `spaceID` counts as no space). `SpacesTests` (built): order, `checkName` and its messages, `plainTags`, the count lines. `SpacesSyncTests` (built, in `SyncSuites`): every write and the delete reach the other device; two devices making the same space end with one. `ShareProjectorSpaceTests` (built): a space rule by `spaceID`, never by `tagIDs`; `reaches`; the copy carries no space. `InvariantRepairSpaceTests` (built): a space and a tag never merge; two spaces merge with recordings, people, rules and share rules; idempotent.
- `SpaceRulesTests`: decoding nil, `{}`, unknown keys and the canvas literal.
- `LibraryReaderSpaceTests` (MCP host): written, see "Let Claude read".

## Open

- "Share all of Work with": a space rule reaches recordings by `Recording.spaceID` in the projection (1.3), in `effectiveShares` and in the owner's local-intent check (both applied by the lead when tranche 1 merged), and in `SharingIndex` (the data review); tested with fakes only.
- Whether a space can have a colour or emoji of its own (the boards show none).

## Not yet verified

- The store, helpers, projection, repair and filing (1.3, 1.4), Let Claude read (1.8) and the screens (2.9) compiled and their kit tests passed at gate G2 (`SpacesStoreTests`, `SpacesTests`, `SpacesSyncTests`, `ShareProjectorSpaceTests`, `InvariantRepairSpaceTests`, `SpaceFilingTests`, `SpaceFilingStoreTests`, `LibraryReaderSpaceTests`); the data review's fixes after G2 (filing tie, sharing index by space, sync conflicts) and the swap have not compiled yet (G3 running; `redesign-status.md`). Everything is tested with fakes only (`swift test`, the iPhone simulator); not on a real device, not against real CloudKit (the V11 fields are not in either CloudKit environment), and Claude access with a space turned off has never run against a real Claude client.
