---
paths:
  - "Apps/iPhone/Sources/App/TabShell.swift"
  - "Apps/Shared/Sources/Home/**"
  - "Apps/Mac/Sources/Home/**"
  - "UITests/**/*Redesign*"
  - "design/redesign-shots/**"
---

# The redesign of 2026-12-16: where it stands

The redesign drawn on the design canvas of 2026-12-16 (Liam: "go with your recommendations"; the boards and the
lead's `contracts.md`, `tranches.md` and briefs are in the project's `redesign/` files). Branch
`claude/project-thread-s7gsb5`, not released. The feature rules are `home-timeline.md` and `home-timeline-built.md`,
`spaces.md`, `people.md`, `settings-redesign.md`, `transcript-redesign.md`, `contact-sharing.md`, the kit
`redesign-kit.md`, the data `schema-v11.md`, the names `redesign-skeleton.md`. This file says what is built, what ran
and what has not.

## What is built (release 1)

- **iPhone:** `TabShell` with Recordings, People, the record key, Search and Settings. Recordings is the home timeline
  with the space switcher, the ⋯ menu and the Now card; Search is its own tab; People and the person page replace
  Voices and the voice profile; Settings opens on "Where your recordings are".
- **Mac:** one window, `MacHomeView`: Recordings (the timeline column and the transcript pane) and People in the
  header, the record area at the foot; Settings is `MacSettingsSidebarWindow`, a window with a sidebar of panes.
- **Both:** spaces (Manage Spaces, a space's page, filing, Let Claude read), the transcript (space control, people
  chips, summary card, turns with a time column), chat, the Name sheet with Discard Voice, the dark recording screen
  and the processing card, and the new share sheet (one "They get" level, people to tick).
- **Data:** schema V11 extended, no new version (`schema-v11.md`).
- **Release 2** (built 2026-12-16 in tranche 4, never compiled before gate G4): Contacts on a person (`contact-sharing-contacts.md`), inviting by Messages or Mail (`contact-sharing-invite.md`), invite links opening the app at Accept (`contact-sharing.md` "Release 2: the link as built"; the token in the fragment). Off in Release builds (`Composition.contactsAccess`, `ContactInvitesRelease`) until release 2 ships. Before a team-signed build: Liam ticks Associated Domains on both App IDs in the Apple Developer portal; the website's invite page (w2-website #55) must be live before release 2 ships.
  The website's invite page is a draft pull request, `w2-solutions/w2-website` #55, not merged.
- **Not changed:** no version bump, no app icon or logo change, no release notes.

## The swap (2026-12-16, tranche 3)

- 3.1 made the new root the only root in every build. `-newHome`, `LaunchConfig.newHome`,
  `AppEnvironment.usesNewHome`, `AppSettings.useNewHome` and the Debug "Use new home" switches are gone.
- Deleted: the iPhone Library (with its chip bar, title menu, status capsule and record dock), Voices, the voice
  profile page, Shared with me, the old Settings root; on the Mac the sidebar, the recording list, the voice list, the
  tabbed Settings window, the always-on sidebar chip and the old record dock; #86's voice tag screens (their data
  stays and syncs). The full list is `ui-redesign.md` "Removed at the swap (2026-12-16)"; where each job went is
  `home-timeline.md` "Removed at the swap", `people.md` "At the swap", `settings-redesign.md` "Removed at the swap".
- 3.2 and 3.3 ported the iPhone and Mac UI tests to the new root (tests of deleted screens deleted); 3a dropped the
  `-newHome` argument from the tests and both schemes.
- 3b (Liam's picks): kept as removed: group by tag and collapsible tag sections, a row's tag chip as a filter, a shared
  copy's level on its row, the transcript chip's Colour menu, the voice tag screens. Restored: the transcript title's
  select-all and focus return (both apps), "shared with Sam" in a row's accessibility summary (both apps), the setup
  card in an empty home and the setup sheet from the Now card, Mac keyword excerpts. After accepting a share,
  Recordings opens at All with Show → Shared with me.

## What ran

- **G0:** the skeleton compiled. **G1:** `swift test` green on the kit (tranche 1).
- **G2** (tranches 0 to 2, before the swap): 4,431 logic tests passed; both apps built; the Mac UI tests compiled
  (`build-for-testing`); 11 iPhone screenshots in the simulator (`design/redesign-shots/G2/`: canvas seed, iPhone 17,
  light, with `-newHome`).
- **G3** (the swap, the ported UI tests and 3b): running on Liam's Mac on 2026-12-16 when this was written. Tranche 3
  was written without a compiler and deleted about 8,000 lines unseen; until G3 is green, nothing after G2 has
  compiled.

## Not yet verified (as of 2026-12-16)

- **UI tests:** none of the redesign's UI tests has run, on either platform. iPhone: `HomeRedesignTests`,
  `NowCardRedesignTests`, `SearchTabRedesignTests`, `PeopleRedesignTests`, `NameSpeakerRedesignTests`,
  `SpacesRedesignTests`, `SettingsRedesignTests`, `TranscriptRedesignTests`, `ChatRedesignTests`,
  `RecordingRedesignTests`, `ShareSheetRedesignTests`, and every older flow test as ported. Mac:
  `MacHomeRedesignTests`, `MacPeopleRedesignTests`, `MacSettingsRedesignTests`, `MacTranscriptRedesignTests`,
  `MacCallPromptRedesignTests`, and the ported classes. The iPhone ones run in the simulator; the Mac ones only when
  Liam picks the time (`ui-redesign.md` "Tests" says how, under a separate bundle id).
- **On screen:** the iPhone only as G2's screenshots (before the swap); the Mac app has not been looked at. VoiceOver,
  Switch Control, accessibility text sizes and dark mode are unchecked on both.
- **Real devices:** nothing has run on a real iPhone or Mac, or with the real engine.
- **Real iCloud:** nothing of V11 has run against CloudKit; spaces, filing, Discard Voice and people joined to voices
  have synced through the fake iCloud only.
- **The CloudKit fields:** none is in Development or Production: `Folder.kind`, `Folder.spaceOrder`,
  `Folder.spaceRules`, `Recording.spaceID`, `Recording.spaceSetByHand`, `Speaker.discardedAt`,
  `SharePerson.voiceProfileID` and `VoiceProfile.tagIDs` (Tom's, `voice-tags.md`). They go in before any V11 release,
  only through `sync.md` "Who deploys the schema" (`diff-production` must show exactly these). Until then no
  team-signed V11 build runs against real iCloud.
- **Claude access** with a space turned off has never run against a real Claude client (`spaces.md`).
- The design reference artifacts named in `CLAUDE.md` predate the redesign.

## Left behind by the swap (kept on purpose, nothing shows them)

The swap deleted screens, not kit logic (tranche 3 brief). Still in the tree with no screen using them:
`AppSettings.libraryGroupByTag`, `CollapsedTagSections`, the Voices list models, `VoiceTagGrouping` and
`AppSettings.voicesGroupByTag`, `TagPicker(mode: .applyVoice(profileID:))` (nothing opens it),
`SummaryCardLayout.startsExpanded(…newHome:)` and `ProcessingCard`'s `newLayout:` (always true now). `scripts/sim.sh`
was retargeted to the new screens in tranche 3c (`--voice-tags` dropped; `ui-redesign.md` "Test hooks and screenshots"); not run since.

## Known gaps (not fixed)

- The Mac Settings panes never set `settingsRedesign` (nothing under `Apps/Mac` does), so the shared sections they
  host (iCloud, Sharing, Recording's speakers, General) draw their pre-redesign cards on the Mac, though
  `settings-redesign.md` "As built (tranche 2.10)" planned the flag for them.
- The open product questions of each feature stay in its rule file ("Open").
