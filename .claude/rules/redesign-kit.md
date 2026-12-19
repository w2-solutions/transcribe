---
paths:
  - "TranscribeKit/Sources/TranscribeDesign/Components/**"
  - "TranscribeKit/Sources/TranscribeDesign/Tokens+Redesign.swift"
  - "TranscribeKit/Tests/TranscribeDesignTests/RedesignComponentsTests.swift"
  - "Apps/Shared/Sources/Home/**"
  - "Apps/Shared/Sources/People/**"
  - "Apps/Shared/Sources/Spaces/**"
  - "Apps/Mac/Sources/Home/**"
---

# The redesign's design kit (tranche 1.10, 2026-12-16)

The shared SwiftUI pieces of the redesign of 2026-12-16, in `TranscribeDesign` (boards Main, A2-Now-states, A2-Mac,
Spaces-Manage, R-iPhone-Recording, S-iPhone-Settings, S-Mac-Overview, SH-iPhone-ShareSheet, P-iPhone-People; the
feature rules are `home-timeline.md`, `spaces.md`, `people.md`, `settings-redesign.md`, `transcript-redesign.md`,
`contact-sharing.md`). Components hold no app rules: what to show comes from the kit models (`TimelineRow`, `NowCard`,
`RowAsk`, `SettingsOverviewRow`, `ShareSheetModel`), and every control takes its accessibility id as a parameter (the
ids live in the app's `AX+<Feature>.swift`). Built 2026-12-16 without a compiler; compiled and tested at gate G2 (see the end).

## Rules for the kit

- Content sits on plain surfaces; Liquid Glass only where something floats (`SpaceSwitcher(isFloating: true)`; the
  tab bar and player are their screens'). The redesign's plain card is `surfaceCard(radius:)`: `DS.Colour.surface`
  with the soft shadow (0, 2, blur 10, 6 %) on the iPhone, a hairline and no shadow on the Mac.
- Sizes follow the boards on the iPhone and scale with Dynamic Type (`scaledFont(size:relativeTo:)`, `@ScaledMetric`);
  the Mac uses the A2-Mac / S-Mac sizes, fixed. Each component switches with `#if os(macOS)`, so a screen uses the same
  call on both apps.
- iPhone touch targets are 44 pt (Mac 32) even where the drawing is smaller (the switcher's "+", a
  `.compact` segment), through `contentShape` outsets that do not move the layout.
- Colour roles stay as in `ui-redesign.md`: accent only for selected, playing, links, the unseen dot and the ask's
  "Yes"; record red only on the red Now card, the recording dot and the live caret; amber (`warningText`) only for a
  problem state; unnamed voices dashed in their own slot colour.

## New tokens (`Tokens+Redesign.swift`, values in `RedesignHex`)

`DS.Colour.surface` (white / #1A1E25, opaque), `nowInk` (ink / #262B34: ink would vanish into the dark ground),
`nowGrey` (8 % ink / 10 % white), `onDarkSecondary` (74 % white), `sharedOutline` (16 % ink / 22 % white), `rail`
(10 % ink / 12 % white), `neutralDisc` (#E3E7ED / #2A2F38), `segmentThumb` (white / #3A3F48), `onAccent` (white /
ink: white on the dark accent is only 3.5:1). `DS.Radius.timelineRow` (20, Mac 12), `nowCard` (24, Mac 16), `list`
(20, Mac 12). `RedesignComponentsTests` checks every text colour on them at 4.5:1.

## Components (`TranscribeDesign/Components/`)

| Component | What | Notes |
|---|---|---|
| `SpaceSwitcher` | All, spaces, "+" (label "New Space") | `.title` 28 pt bold (Mac 19), selected ink with a 3 pt underline, others `chevron` grey; the trailing fifth fades only while names run past the edge; scrolls the selection into view; `itemMenu` gives a space's context menu (`SpaceSwitcher.MenuItem`); ids `allID`, `itemID`, `newID`; `.compact` + `isFloating` for a glass bar |
| `NowCardShell` | the Now card's surface by `NowCardTone` (`.recording`, `.ink`, `.grey`, `.white`; `NowCardShell<…>.Tone` is a typealias) | radius 24 (Mac 16), padding 14/16; dark tones draw their content in the dark appearance; the tone is in the environment for `NowCardHeading`, `NowCardPillButton` (44 high, Mac 28; `prominent` for "Stop and save"; `fillsWidth` for the Save pills), `NowCardRoundButton` (44, Mac 28), `NowCardDivider` |
| `TimelineRail` | the row's gutter: time, space name, joining line | 58 wide (Mac 70, no line); put it with its `TimelineCard` in an `HStack(alignment: .top)` with `.fixedSize(horizontal: false, vertical: true)` so the line runs the row's height; `spaceID` for `home.row.<i>.space` |
| `TimelineCard` | a row's card: `.filled` (own) or `.outlined` (a shared copy) | 8 pt between lines (Mac 5); Mac rows have no fill and `accentFill` when `isSelected` |
| `UnseenDot` | 8 pt accent dot (Mac 6), label "New" | |
| `PeopleStack` | up to 3 overlapping `PersonDisc`s | 24 pt overlapping 8 with a 2 pt ring in the card's colour (Mac 18, 6, 1.5 on the ground) |
| `PersonDisc` | a person's initial in their colour; `initial` nil → dashed "?"; `slot` nil → neutral grey | sizes 22, 24, 32, 40 on the boards |
| `InlineAskBar` | the row's "Is this Priya?" with No / Yes | 44 high pills (Mac 24); ids `id`, `noID`, `yesID` |
| `SectionHeading` | a heading with a count or a control at its right | `.timeline` 20 pt bold (Mac 15), `.list` 13 pt semibold secondary; header trait, value the title |
| `CompactSegmentedControl` | the grey-track segmented control | `.compact` (28 high; Group by, its use, went 2026-12-17) and `.regular` (They get, the Mac's Sections); `fillsWidth`; ids per segment, `valueText` for the control's value |
| `LevelSegmentedControl` | "They get": Summary / Transcript / Audio and its line | `explanations` (one per option), `optionIDs`, `accessibilityValues`, `explanationID` |
| `SettingsStateRow` | a Settings row with its state; `.row` or `.step(isLast:)` | state in amber when `isProblem`; one VoiceOver element, value the state; `id` |
| `ListCard`, `ListFootnote` | the redesign's grouped list (radius 20, rows inset 16 / 14, full dividers) and its footnote | `SettingsCard` stays for the old screens |
| `MoreText` | `(text, more:)`: a footnote ending "More" that opens a second paragraph; `(text, collapsedLineLimit:)`: long text cut with "More" under it only when cut | the whole paragraph toggles; "Show less" closes; value collapsed / expanded |
| `RecordingDarkPalette`, `RecordingLiveText` | the dark recording screen's colours (ink ground, 72 % white secondary and older lines, 12 / 14 / 10 % white fills, 16 % hairlines) and its live text (26/35 medium, Mac 18/26, red caret) | the transcript rule's `RecordingDark.swift` is this file |

Every component has a `#Preview` with the boards' sample values.

## The glass build's kit (2026-12-19, workstream W1)

Boards Main, M-Search, S-Mac-Overview, P-Home (`/mnt/project-files/glass-build/`, kit `glass.css`). New code draws
Liquid Glass only through these wrappers, never with a raw `glassEffect`; each uses a glass form the repo already
had. Files: `Components/Glass.swift`, `GlassToolbar.swift`, `GlassControls.swift`, `CapabilityRow.swift`.

| Name | What | Notes |
|---|---|---|
| `GlassMetrics` | `panelRadius` 20, `groupHeight` 36 (iPhone 44), `barInset` 12, `topBarHeight` 52, `sidebarRadius` 16, `sidebarInset` 8 | |
| `glassPanel(radius:)`, `glassCapsule(interactive:)`, `glassDisc(interactive:)` | `.regular` glass in a continuous rounded rectangle, a capsule, a circle | padding or frame first; `interactive` adds `.interactive()` |
| `glassWash()` | the ground under three soft tints (cyan top left, purple bottom left, accent top right) | replaces `screenBackground()` on roots that float glass; plain colours |
| `paneSurface(radius:)` | the plain white pane words sit on: `surface`, clipped, hairline | not glass |
| `GlassSidebar`, `GlassInspector` | a glass panel (radius 16) over a 55 % `surface` underlay; the content fills it from the top leading corner | the sidebar insets itself 8 pt (the caller's width includes the insets); the inspector has NO outer inset; neither sets an id or an accessibility container |
| `GlassToolbarGroup`, `GlassToolbarButton`, `GlassToolbarLabel` | one glass capsule of plain buttons (28 pt, iPhone 36); the label is the same face for a `Menu` | `isOn` = accent tint fill and accent text; with no title, `help` is the VoiceOver label |
| `RecordCapsule` | the one red capsule: left part runs the action, the chevron opens the menu; the init without `menu` has no chevron | `recordStrong` (white on `record` is only 3.9:1); an extra `menuLabel:` names the chevron for VoiceOver (default "<title> options") |
| `GlassSearchField` | the capsule, magnifier and accent focus ring; the caller's `TextField` goes in `leading` | an init without `trailing` |
| `ScopeToken` | a filter's face: `surface` with a hairline, or an accent fill with `onAccent` text while on | a label for a `Menu` or `Button`; not glass |
| `KeyCap` | one cap per space-separated part ("fn Z" is two) | `onDark` for the recording screen; one VoiceOver element labelled with the keys |
| `StatusTone`, `StatusDotLabel` | a 7 pt dot (`statusOn` green, `tertiary`, `warning`) and its words (amber words for a problem) | green is a dot only, never text |
| `CapabilityRow` | a plain `ListCard` row: tinted tile, title, detail, state, key cap, action | the words are ONE element (label title, value state, hint detail) with the `id`; the action is beside it; an init without `action`; the iPhone leaves the key cap out |
| `PillButtonStyle` | `.neutral` (ink on `neutralFill`), `.primary` (accent), `.destructive` (`destructive` on its faint fill) | 28 pt (iPhone 44); on plain surfaces |
| `GlassToast` | a glass capsule: symbol, up to two lines, an optional accent action | the caller places it and gives it its id; `Toast` stays for existing callers |
| `InspectorSectionHeading` | 11 pt capitals with an optional control at the right | header trait; an init without `accessory` |
| `TalkTimeBar` | a 4 pt bar of a person's share in their colour | hidden from VoiceOver |

New tokens: `DS.Colour.washCyan`, `washPurple`, `washBlue`, `glassUnderlay`, `statusOn`, `destructiveFill`
(`RedesignHex` holds their values). `PlayerBar` on the Mac is now a floating 44 pt glass capsule (at most 420 wide,
centred) instead of a docked strip with a hairline. `RedesignComponentsTests` gained the key cap's parts, the
talk-time bar's width, and contrast rows for text on the wash, on a glass panel's underlay, on the record capsule and
on the pills.

Written without a Swift toolchain on 2026-12-19: never compiled, previewed or run. The one glass form not copied
verbatim is `glassDisc(interactive: false)`, `.glassEffect(.regular, in: .circle)` (the repo had `.regular` only
with a capsule or rectangle, and a circle only with `.interactive()`).

## Not yet verified

- Written without a Swift toolchain on 2026-12-16; compiled and `RedesignComponentsTests` passed with the rest at
  gate G2. Seen on screen only in G2's iPhone simulator screenshots (`design/redesign-shots/G2/`); the Mac sizes
  not at all (`redesign-status.md`).
- Not yet compared with the boards on screen: the switcher's fade and scrolling, the rail's line through
  `fixedSize`, the segmented thumb's slide, the dark Now card on the dark ground, `MoreText`'s measuring, the live
  text's caret glyph (U+258F from a fallback font) at 26 pt.
- The contentShape outsets that give the small controls a 44 pt touch area rely on SwiftUI hit-testing outside a
  view's frame, as `StatusCapsule` already does; check them in the simulator.
