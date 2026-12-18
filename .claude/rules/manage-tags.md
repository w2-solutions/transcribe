---
paths:
  - "Apps/Shared/Sources/Tags/ManageTagsView.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/ManageTagsModel.swift"
  - "TranscribeKit/Tests/TranscribeKitTests/ManageTagsModelTests.swift"
  - "TranscribeKit/Sources/TranscribeCore/Text/TagSymbol.swift"
---

# Manage Tags and the one tag look (2026-12-18)

Liam's request of 2026-12-18 (items 1 and 2 of a five-item message; plan doc
https://claude.ai/artifact/6cUDGmji51qqoSe5iDTC3D): "the managing tags is bad, needs fixin, should have all the tag
settings in their, should have the UI not have a massive box with unused realestae. when searching a tag should only
show the tag look they want, not emoji and the monochrome look." Built on the branch `claude/project-thread-espcwl`.
Sections and AI tag descriptions, the other half of the request, are planned in the same doc (steps 2 to 4).

## The tag look

- What Liam saw: on the Mac, typing a tag's name in the home's search listed it with its glyph (a symbol with Tag icons
  on Symbols) and then the title "💼 Clients", emoji included. The iPhone's suggestions already took the emoji off the
  title; the Mac's did not (`MacTagText`, `MacHomeSearchText.suggestionTitle` now do).
- Also fixed: the Mac's Tag ▾ items and the iPhone filter line's Tag menu used the "💼  Work" line whatever the
  setting (now `TagMenuLabel`, the symbol as the item's image with Symbols); the Mac's Tag ▾ button, once a tag is
  chosen, read "💼 Clients" as text (now the symbol then "Clients" with Symbols).
- Rule: with Symbols, a tag never draws a colour emoji. An emoji outside `TagSymbol.table` (one the user typed) draws
  `TagSymbol.fallback` (`tag`); before, it drew as itself beside grey symbols. No emoji at all draws nothing. Emoji
  style is unchanged.

## Manage Tags (`ManageTagsView`, replaces `TagPicker(mode: .manage)` at every call site)

- Mac: one sheet, 640 wide, the list (230 wide: search or create, then the tags with icon, name and count) beside the
  chosen tag's detail, and Options under both. Its height follows the list (`ManageTagsMacSize.height(rows:)`, 400 to
  640), so a few tags make a short sheet.
- iPhone: a large sheet with a list (search or create, the tags, then Options); a tag pushes its detail.
- The detail: the icon (opens the emoji picker in a sheet of its own on both platforms), the name edited in place (a
  taken name asks to merge, as a rename always did), what it is on ("3 recordings · 1 voice"), Share…, Merge Into ▾ and
  Delete Tag…. After a delete or merge the next tag shows (`ManageTagsModel`).
- Options: "Suggest tags" (`AppSettings.suggestTags`) and "Tag icons" (`AppSettings.tagIconStyle`). Both also stay in
  Settings (Summaries and General) for now: the thread splitting Settings → Summaries rewrites that page, and a link row
  to Manage Tags replaces the switch there once both are merged.
- Rows keep the old manage mode's ids, value ("2 recordings, shared") and menus (Change Emoji… / Change emoji…, Rename…
  with its alert, Delete…, Share…; iPhone swipes Delete…, Rename…, Emoji…), so the existing UI tests still find them.
  New ids: `tags.options`, `tags.options.suggestTags`, `tags.options.tagIcons`, `tags.detail`, `tags.detail.icon`,
  `.name`, `.usage`, `.share`, `.merge`, `.delete`.
- `TagPicker`'s `.manage` mode is no longer used by any screen (left in place for now).

## Tests

- Kit: `ManageTagsModelTests` (which tag shows, after a delete, merge targets, the Mac height, usage words);
  `TagSymbolTests.anEmojiOutsideTheTableDrawsThePlainTagInSymbols`, `noEmojiDrawsNothing`.
- UI (to run): iPhone `TagsFlowTests` (Manage tags cases), `TagIconsFlowTests`, `LibraryFlowTests` (the ⋯ Manage
  Tags… case); Mac `MacLibraryTests` (Manage Tags cases), `MacSharingTests.testManageTagsShareAndItsMarker`.

## Ran (2026-12-18)

- iPhone simulator: `TagsFlowTests`, `TagIconsFlowTests`, `LibraryFlowTests`, `SearchTabRedesignTests` and
  `SharingFlowTests.testShareATagFromManageTags`. Fixed there: a merge asked from the iPhone's list (Rename… into a
  taken name) stays on the list instead of pushing the surviving tag's page; the row's Share… swipe action is back.

## Not yet verified

- The Mac screen builds, but its UI tests are compiled only and nobody has looked at it.
