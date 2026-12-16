---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Store/LibraryStore+Spaces.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/Spaces*.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SpaceFiling*.swift"
  - "TranscribeKit/Sources/TranscribeMCPHost/LibraryReader.swift"
  - "TranscribeKit/Sources/TranscribeMCPHost/ClaudeSpaceGate.swift"
  - "TranscribeKit/Tests/TranscribeMCPHostTests/*Space*.swift"
  - "TranscribeKit/Sources/TranscribeDesign/Components/SpaceSwitcher*.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/*Space*.swift"
  - "Apps/Shared/Sources/Spaces/**"
  - "Apps/Shared/AccessibilityIDs/AX+Spaces.swift"
  - "TranscribeKit/Sources/TranscribeFakes/Seeds+Canvas.swift"
---

# Spaces

A space is a main category the user names (Work, Personal, Footy club, Renovation). A recording is in at most one space; tags stay as finer labels inside it. Decided 2026-12-16 with the rest of the redesign (Liam: "go with your recommendations"; the lead's `contracts.md` in the project files is the source, decisions 2, 3 and 4). Boards: Spaces-How (a space's page) and Spaces-Manage (the list of spaces), with the space switcher drawn on Main, A2-Mac, P-iPhone-People and P-Mac-People. Status: specified 2026-12-16, not built (tranche 1.3, 1.4 and 1.8 for the logic, 2.9 for the screens). The home screen that shows the switcher is `home-timeline.md`; People in a space is `people.md`; the tag set it shares is `schema-v6.md` and `voice-tags.md`.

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

`SpaceFiling.decide(speakers:spaces:thisDevice:) -> SpaceFiling.Decision` where the decision is a space id or none, plus its reason (for the line on the transcript's space control).

1. A recording whose `spaceSetByHand == true` is never changed. Filing writes `spaceID` only; it never sets `spaceSetByHand`.
2. **Candidates** are the recording's speakers that are recognised (label `autoLabelled` or `named`, with a profile; never `suggested`, `unnamed` or a discarded voice), whose profile is not `isMe` and is in at least one space. Seconds are `RecordingSpeaker.totalSeconds`.
3. No candidate → the device rule (step 6).
4. Order candidates by seconds, most first. If the second candidate has the same whole number of seconds as the first and is not in exactly the same spaces → a tie → the device rule.
5. The first candidate is in one space → that space ("Filed in Work, because Karan is a Work person."). In several → score each of those spaces by the seconds of every candidate in it; the highest wins (same reason line, naming the first candidate); equal scores → the device rule.
6. **Device rule:** the spaces whose `filingDeviceIDs` hold this device's id. One → that space ("Filed in Work, because it was recorded on MacBook Pro.", the device's name from its `DeviceReport`, else `DeviceCopy`'s "this iPhone" / "this Mac"). Several → the first in space order. None → no space.

When filing runs:

- Only on the device that made the recording (its own capture, import or always-on save), because the device rule needs that device and two devices must never fight over one recording. Recordings that arrive by sync are never filed here.
- Once when the recording becomes ready (after matching), and again each time the user names, confirms or corrects a speaker in it (the row's Yes, the Name sheet, a correction), as long as `spaceSetByHand` is not true. A recording already in a space is not moved to "no space" by a later run that finds nobody; it is moved only to another space.
- Never for recordings made before V11: they start with no space ("No space 5 recordings" on Manage spaces). Nothing files old recordings in bulk.

Reason lines (`SpaceCopy`, shown on the transcript's space control, and as the first line of the space sheet):

| Case | Line |
|---|---|
| By person | Filed in Work, because Karan is a Work person. |
| By device | Filed in Work, because it was recorded on MacBook Pro. |
| By hand | You put this in Work. |
| No space, nothing matched | Not in a space. Choose one to file it. |
| Synced from another device, filed there | In Work. |

The reason is computed when shown from what the recording holds now (no stored reason). If the space was set by hand it is "You put this in Work."; else if a candidate decides it, the person line; else if a device rule names it and this device made the recording, the device line; else "In Work.".

## Let Claude read (decision 3; `TranscribeMCPHost/LibraryReader.swift`, `ClaudeSpaceGate.swift`)

Built 2026-12-16 (workstream 1.8, branch `rd/t1-claude`), without a compiler: not yet compiled or run.

- Each space's "Let Claude read Work" switch is `SpaceRules.claudeCanRead`, on by default (and for every space made before the switch existed). Off: Claude access does not list, search, read or count that space's recordings.
- **Recordings in no space** follow a per-Mac setting, "Let Claude read recordings in no space" (`AppSettings.claudeReadsNoSpace`, key `settings.claudeReadsNoSpace` behind `fakeKeyPrefix`, default on, never synced; shown in Settings → Claude, tranche 2.11). Only the Mac reads, so no synced place is needed. A recording whose `spaceID` names no space here (deleted on another device, not arrived yet, or a folder that is a tag) counts as in no space.
- **How** (`ClaudeSpaceGate`, a pure `Sendable` value built per tool call from every `Folder` and the setting): `LibraryReader` drops hidden recordings straight after its fetch (`readyRecordings(_:gate:)`), before any filter, search, snippet, summary or count, so nothing of them reaches a reply. `get_transcript` of a hidden recording answers exactly as for an id nothing has (as for an unfinished one); a shared copy with that id never stands in for it. The setting is a closure (`LibraryReader(…, readsNoSpace:)`) asked at every call, and the rules are read from the store at every call, so a change takes effect at the next call.
- **Names Claude sees.** A space is never a tag: the tag index holds `kind == .tag` only, so a space never shows in a recording's `tags:` or in the list of tags an unknown `tag` gets. A tag that hidden recordings carry and no readable recording (any stage) does is not named or matched (it would say what is in the space); tags on no recording and tags only voices carry stay named. `tag` given the name of a readable space finds the recordings in that space (Claude sees `space:` on a recording and has no other way to ask); a hidden space's name reads as a name nothing has. Claude may see the space of a recording it can read (`ClaudeSpaceGate.visibleName(of:)`), never the name of one it cannot; the `space:` field itself needs `MCPRecordingSummary.space` in `TranscribeMCP` (not yet added: lead follow-up).
- Shared copies are never in a space, so neither switch hides them; Claude's reading of shared copies is unchanged (`claude-access.md`).
- The space switch syncs (it is in the space's rules), so turning it off on the iPhone hides the space from Claude on every Mac. Settings → Claude on the Mac lists the spaces Claude cannot read ("Claude doesn't read: Personal") under its main switch: `ClaudeSpaceGate(folders:).unreadableSpaceNames` (space order).
- Tests (`TranscribeMCPHostTests/LibraryReaderSpaceTests`): `aHiddenSpaceDisappearsFromEveryTool` (canvas seed, Personal off: list, count, search by transcript and title, speaker filter, tag, read by id equal to an unknown id's reply, no word of it in any reply, and back on), `aReadableSpaceIsFoundByNameAndSharedTagsStayNamed`, `noSpaceSettingOffHidesRecordingsInNoSpace`, `aSpaceThatIsNotHereReadsAsNoSpace`, `searchSpeakersAndSummariesNeverReachAHiddenRecording`, `aSpaceIsNeverListedAsATag`, `sharedCopiesAreUntouched`, `theGateReadsSpacesAndNoSpace`, `theGateIsBuiltFromSpacesOnly`.

## Space switcher (`TranscribeDesign/Components/SpaceSwitcher.swift`, tranche 1.10)

- A single horizontal row of names, scrolling sideways, at the top of Recordings, People and Search (iPhone) and above the list on the Mac's Recordings and People. Order: "All", then every space by `spaceOrder`, then on Recordings only a "+" button (accessibility label "New Space") that opens New Space.
- The selected name is ink and bold with `aria-current`; the rest secondary. One selection for the whole app on that device, shared by Recordings, People and Search, remembered across launches and never synced (lead: `AppSettings.selectedSpaceID`, nil = All). When the selected space is deleted, or deleted on another device, the selection falls back to All.
- Scoping: Recordings shows recordings whose `spaceID` is the space (no shared copies, decision 4); People shows people in the space and unnamed voices heard in its recordings; Search starts with the selected space as its Spaces filter (the user can remove it there). All shows everything, shared copies included.
- With no spaces at all, the row shows "All" and "+" only (iPhone) or is hidden (Mac, where New Space… is in the ⋯ menu and File menu).
- Touch and hold a space name (iPhone) or right-click it (Mac): Open Space, Rename…, Manage Spaces…, Delete Space….
- Ids: `spaces.switcher`, `spaces.switcher.all`, `spaces.switcher.item.<slug>` (`AccessibilityID.slug(name)`), `spaces.switcher.new`.

## Manage spaces (Spaces-Manage; `Apps/Shared/Sources/Spaces/ManageSpacesView.swift`)

Opened from the home ⋯ menu ("Manage Spaces…"), a switcher name's menu, and on the Mac from View → Manage Spaces…. iPhone: pushed, with "Recordings" as the back button. Mac: a sheet, 480 wide, with Done.

- Title "Spaces". One card of rows in space order: a drag handle (label "Drag to reorder Work"), the name, and "42 recordings · 6 people" (recordings with that `spaceID` in the library, people with the space in `tagIDs`; "1 recording", "1 person", "No recordings" and "No people" for the edge cases), then a chevron. A row opens that space's page.
- Below the card: "New Space…" (opens New Space).
- Footnote: "Drag to change the order. Recordings shows your spaces in this order; swipe the row of names to reach the rest." (Mac: "Drag to change the order. Recordings shows your spaces in this order.")
- Section "Not in a space" with one row "No space" and "5 recordings" (library recordings with `spaceID == nil`); it opens Recordings filtered to recordings in no space (`TimelineScope.noSpace`, `home-timeline.md`).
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

## Moving a recording (the transcript's space control)

- The transcript header's subtitle ends with the space name ("Yesterday · 4:10 pm · 42 min · Work", the name semibold; "No space" in secondary when none). Tapping the name (iPhone) or clicking it (Mac) opens the space sheet: the reason line (table above), then the spaces as pills (44 high, radius 22; the current one ink-filled with a checkmark, as the board's "A new recording files itself" card), then "No space" as the last pill. Picking one sets `spaceID` and `spaceSetByHand = true` at once and closes the sheet. Ids: `transcript.space`, `space.sheet`, `space.sheet.item.<slug>`, `space.sheet.none`.
- Other ways: the row menu and the Mac's context menu "Move to Space ▸" (the spaces, then "No Space"), and dragging rows onto a switcher name on the Mac. Each sets `spaceSetByHand = true`.
- The recording screen's space chip (R-iPhone-Recording "Work") shows the space the device rule will give, and choosing one there sets it by hand (`transcript-redesign.md`).
- Shared copies have no space control.

## Store API (`LibraryStore+Spaces.swift`, tranche 1.3)

`createSpace(name:) throws -> Tag`, `renameSpace(_:to:) throws`, `reorderSpaces(_ ids: [UUID])`, `deleteSpace(_:)`, `setSpace(_ spaceID: UUID?, for recordingID: UUID, byHand: Bool)`, `setPeople(_ profileIDs: Set<UUID>, inSpace:)`, `setRules(_ rules: SpaceRules, for:)`, `spaces() -> [Tag]` (space order), `spaceCounts() -> [UUID: (recordings: Int, people: Int)]`, `noSpaceCount() -> Int`. Every write queues the changed `Folder`, `Recording` and `VoiceProfile` records for sync as tag and recording writes do today; nothing deletes a recording, a voice or audio.

## Seed

`TRANSCRIBE_SEED=canvas` (`Seeds+Canvas.swift`) has the four spaces in order (Work 0, Personal 1, Footy club 2, Renovation 3; ids `Seeds.ID.spaceWork` and so on), Work's rules naming the MacBook Pro (`Seeds.ID.canvasMacBookPro`) with Claude on, Karan, Priya and Mei in Work and Sam in Renovation; Physio appointment and Footy club committee are in their spaces by hand, the others filed. See `home-timeline.md` "Seed".

## Tests (to write with the logic)

- `SpaceFilingTests`: each step above, including the tie, the multi-space person, "You" ignored, suggested and discarded voices ignored, the device rule with one, several and no spaces, and a set-by-hand recording left alone.
- `SpacesStoreTests`: create, rename onto a tag's name refused, reorder, delete keeps recordings and people, removes the id from voices, counts, and the sync queue.
- `SpaceRulesTests`: decoding nil, `{}`, unknown keys and the canvas literal.
- `LibraryReaderSpaceTests` (MCP host): written, see "Let Claude read".

## Open

- The share projection (`ShareProjector`) matches tag rules by `Recording.tagIDs`; a rule on a space must match `Recording.spaceID`. No tranche owns that change yet (the nearest are 1.3 and 1.7); until it lands, "Share all of Work with" must not be shown.
- Whether a space can have a colour or emoji of its own (the boards show none).

## Not yet verified

- Nothing here is built. Everything above is from the boards and the decisions of 2026-12-16 and will be built and tested with fakes only (`swift test`, the iPhone simulator); not on a real device, not against real CloudKit (the V11 fields are not in either CloudKit environment), and Claude access with a space turned off has never run against a real Claude client.
