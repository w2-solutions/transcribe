---
paths:
  - "Apps/Shared/Sources/Home/HomeView.swift"
  - "Apps/Shared/Sources/Home/NowCardContent.swift"
  - "Apps/Shared/Sources/Home/TimelineRowView.swift"
  - "Apps/Shared/Sources/People/**"
  - "Apps/Mac/Sources/People/**"
  - "Apps/Shared/AccessibilityIDs/AX+Home2.swift"
  - "Apps/Shared/AccessibilityIDs/AX+People2.swift"
  - "Apps/Shared/AccessibilityIDs/AX+MacPeople2.swift"
---

# Glass build: iPhone home and lists, People, a person, Mac People (workstream W10, 2026-12-19)

What the glass build of 2026-12-19 changed on the iPhone's Home, on People and the person page (both apps) and on the Mac's People (boards P-Home, P-Home-First, P-People, P-Person, P-Person-Advanced, P-Search, M-People, M-Person; the build's `decisions.md` and `contracts.md`, section C "W10"). The rules before it are `home-timeline.md`, `people.md` and `search-tab.md`; where this file disagrees, this file wins. The kit's glass wrappers are in `redesign-kit.md`, the Mac window in `mac-shell-glass.md`. Written without a Swift toolchain: never compiled, previewed or run. Nothing here changes the store, schema, sync or matching.

## Home (iPhone; `Home/HomeView.swift`)

- **Header:** until a space exists the header is a plain "Home" title (`home.title`), not the switcher; once a space exists the switcher shows as before. The ⋯ menu gained "New Space…" (`home.more.newSpace`, `SpacesCopy.newSpaceButton`, opens `NewSpaceSheet` and selects the new space); its button is a glass disc (`glassDisc()`). The Mac's header is unchanged here (W3's shell).
- **First run (P-Home-First):** with an empty library under All with Show → Everything, the iPhone shows the promise "Record a conversation. / See who said what." with "Transcribe works on this iPhone, even offline." (still `home.empty`), a card of three steps (`home.firstSteps`), the existing setup card (`ModelsCard`, `library.setup.*`) while setup runs or failed, "Tap to start your first recording", a button "or import an audio file" (`home.firstImport`, the ⋯ menu's importer) and a red arrow towards the record key. Inside a space, or with Show set, the old empty lines stay.
- **Rows (`TimelineRowView`):** on the iPhone the rail is gone: a meta line "2:24 pm · 27 min · Personal" sits at the top of the card (the space keeps `home.row.<i>.space`), and the duration left the title line. The Mac keeps the rail and the title-line duration.
- **The row's Yes** on "Is this Priya?" sets `namingCoachDone` and shows the naming payoff toast (`showNamingPayoff`, W6's) instead of "Saved as Priya"; with no host it falls back to the old toast. No is unchanged.

## The Now card (`Home/NowCardContent.swift`)

- **iPhone:** every state but a recording sits on a glass shell (`glassPanel(radius: DS.Radius.nowCard)`), drawn here because the kit's `NowCardShell` has no glass tone; words are ink, the listening and Keep going mark is a ring (`NowCardMark.Style.ring`). A recording keeps the red card.
- **Mac:** the plain toned shell as before. Under 220 pt (`NowCardContent.narrowWidth`; the sidebar's Now area is about 188) the card stacks: the recording's mark, time and chevron over its two lines; "Stop and save" and "Try Again" under their headings; "Save the last" over two pills, then the rest; the notice loses its chevron. The width is measured (`onGeometryChange`). Ids and actions are unchanged.

## People (both; `People/PeopleView.swift`, `PeopleFilter.swift`, `UnnamedVoiceClip.swift`)

- Title: a plain "People" (`people.title`) until a space exists, then the switcher.
- **"Needs a name · N"** replaces "Unnamed voices · N" (same id `people.unnamed`, still collapsible on the iPhone). A row: a play button for a clip of the voice (`people.unnamed.row.<i>.play`; the Name sheet's first Listen clip, else the start of the first turn; disabled without local audio; nothing stored), the dashed chip ("Priya?" or "Speaker 3"), the subtitle and "Name". Swipe Discard and the hint stay; the hint has a ✕ (`people.discardHint.dismiss`, sets `discardHintSeen`).
- **"People"** with "4 people" replaces "Voices" / "4 voices" (id `people.voices` kept). The bars at a row's right are gone; the shared glyph is `square.and.arrow.up`.
- **Everyone | Sharing With | Shared With You** (`PeopleFilter`, `people.filter`, `people.filter.<case>`; session only): shown only while one of the two sharing lists has someone (never under a space). Everyone shows every list as before; the other two show only their list, with a line when it is empty (`people.filter.empty`).

## A person (both; `People/PersonView.swift`)

Order: header, spaces, **tiles** (`person.tiles`: recordings, talk time, last heard), **"Recent recordings"** (was "Appears in"; same ids), **"Said recently"** (`person.saidRecently`: the two newest samples that have a quote, each with a play button; left out when none), the contact card, edit actions, sharing, then **"Advanced: how Transcribe knows this voice"** (`person.advanced`, with the samples and recordings summary), closed by default and open by itself when the voice needs a new sample. Inside it, unchanged: Auto-label, the samples and groups, Add a sample, Merge and Forget. The "Voice" heading (`person.voiceHeading`) is no longer drawn.

- Talk time is the sum of `RecordingSpeaker.totalSeconds` over the voice's speakers whose recording is here (`PersonPageData.talkSeconds`); the quotes are the stored `VoiceSample.quote`s. Both are read with existing data, per save.

## Mac People (`Apps/Mac/Sources/People/`)

- The list sits on the window's wash under the top bar's strip (`MacHomeHeader`), the detail is the kit's `paneSurface` under `MacHomeMetrics.topBarHeight` with `paneInset` at the right and bottom. The same filter control, "Needs a name · N" and "People".
- **Unnamed rows (`MacUnnamedRow`):** play, the dashed chip, and on the selected row an inline field "Name this person" (`people.unnamed.row.<i>.field`) with the note "Return names this voice and labels every turn." (`people.unnamed.fieldNote`). Return in the field saves through `NameSpeakerModel.save` (the Name sheet's rules: a saved person's name confirms them), sets `namingCoachDone`, shows the naming payoff toast and selects the next unnamed voice. The field is never focused by itself, so the list keeps ↑/↓, Return (the Name sheet) and ⌫ until the user clicks into it; Esc leaves it. The "Name" pill reads "More…" on the selected row and still opens the Name sheet (same id). A suggested voice that is not selected shows "No" and "Yes" (`…row.<i>.no`, `.yes`): `RowAsk.answer`; Yes shows the payoff toast.
- Voice rows lost their bars.

## Search

No code change: "From" is the kit's wording (`SearchTabCopy.whose`, W2); ids keep `whose`.

## Left out (on a board, not built)

- The wash behind the iPhone's tab roots: the pinned headings, Home's header and the tab bar's fade are opaque ground and would show as bands. They keep `screenBackground()`.
- P-Home's "All ⌄" title menu (the switcher stays once a space exists); P-Home-First's one-line setup spinner (the setup card is kept, with its ids, failure and retry) and its sentence "Everything happens on this iPhone" (the kit's offline sentence is used).
- P-Person: a quote under each recent recording, a "Share with Karan…" row when nothing is shared, "This is me" inside Advanced (it stays in Edit). M-Person's three columns. M-People's last-heard time on a person's row and its "All spaces" menu.
- Undo on the naming toast (the store has no un-name).

## UI tests expected to need changes

- Home or People with no spaces: tests reading the switcher or tapping its "+" there (the title is plain; New Space is `home.more.newSpace`).
- An empty library: tests reading "No recordings yet" in `home.empty` on the iPhone.
- `home.askToast` "Saved as …" after a row's Yes (now the naming payoff toast).
- Heading texts "Unnamed voices · N", "Voices", "N voices", "Appears in".
- Person tests touching `person.autoLabel`, `person.samples`, `person.group.*`, `person.sample.*`, `person.addSample`, `person.merge` or `person.forget` must tap `person.advanced` first; `ContactsRedesignTests` waits for `person.voiceHeading`.
- iPhone home tests reading the rail's time; Mac People tests reading the selected row's "Name" title or the bars.

## Not yet verified

- Nothing compiled. Least sure: `NowCardContent`'s `shell` builder and narrow layouts; `HomeView`'s first-run block inside the list's always-present row; `PersonView`'s reorder; `MacUnnamedRow`'s field (whether Return in a focused field reaches `onSubmit` before the list's `onKeyPress(.return)`, and ⌫ before `onDeleteCommand`); `MacPeopleView`'s use of `model.payoffName` (W6's extension).
- Never seen on screen: the glass Now card over rows, the 188 pt card, the first-run page at large text sizes, the filter control's width in the Mac column, the play button without audio.
