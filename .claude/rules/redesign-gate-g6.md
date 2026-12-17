---
paths:
  - "TranscribeKit/Sources/TranscribeKit/Contacts/ContactsRelease.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/HomeTimeline.swift"
  - "TranscribeKit/Sources/TranscribeKit/Features/SearchTabSender.swift"
  - "design/redesign-shots/G6/**"
---

# Gate G6 (2026-12-17): release 2 built and run

Four changes were merged into `claude/project-thread-s7gsb5` without a compiler (1e777b6): the iPhone tab "Home"
and the memoised home timeline (`home-scroll.md`), Search's sender filter with `Router.showRecordings(sharedBy:/person:)`
(`search-tab.md`, `people.md`), automatic tags from the first summary (`auto-tags.md`), and Contacts on a person on in
Release iPhone builds (`contact-sharing-contacts.md`). Liam then chose to ship release 2 whole, invites included
(2026-12-17, his answer on the decision card): 2346d21 turns invites on in iPhone Release builds, puts
`applinks:w2solutions.ai` back into both signed entitlements, rewords the Contacts usage string and turns
`ContactsReleaseTests` and `InviteLinkTests` round. Gate G6 ran on branch `claude/project-thread-yw2qud` (1e777b6,
then 2346d21 merged in), fresh DerivedData, fake engine, iPhone 15 simulator only. No Mac UI test ran and no Mac app
was launched (Liam was using the Mac).

- **Associated Domains** (Liam asked, signed in to the Apple Developer portal in Chrome): ticked and saved on the App
  ID `ai.w2solutions.transcribe` ("Transcribe iPhone"); `ai.w2solutions.transcribe.mac` already had it. Apple warns
  this invalidates the App ID's provisioning profiles; both release pipelines sign automatically
  (`-allowProvisioningUpdates`), so they make new ones on their next run.
- **Builds:** the iPhone app (simulator, `build-for-testing`) and the Mac app (`TranscribeMac`, Debug, no team) built
  first time at 1e777b6 and again after 2346d21, with no change to app code.
- **Logic tests** (`swift test --filter` over the affected suites): three test files never compiled, fixed (tests
  only): `ChunkedSummariserTests`' responder had no case for the new `.tags` purpose; `HomeTimelineTests.Library` read
  `mainContext` without `@MainActor`; `SearchTabSenderTests` used `allSatisfy(\.isShared)` inside `#expect` (a
  rethrows call the macro rejects; a closure now). One real failure, a test fault:
  `eachRowCarriesItsChipTagNamesAndWhoItIsSharedWith` expected recording A to have no tag, but the `library` seed tags
  A "💼 Work"; the test now clears A's tags before filing it in the space Work, so it still checks that a space never
  reads as a tag. Then **415 tests in 42 suites and 33 in 2 suites passed**; after 2346d21,
  `ContactsRelease|InviteLink|ContactRules|ContactBook` **47 in 6 suites passed**.
- **iPhone UI tests, 16 classes, 143 tests: all passed.** Run in three goes (4 and 3 simulator clones):
  `ContactsRedesignTests` 9, `InviteContactTests` 3, `ShareSheetRedesignTests` 6, `SharingFlowTests` 12 and
  `SharedWithMeFlowTests` 19 ran on the build with invites on (2346d21); `HomeRedesignTests` 6,
  `NowCardRedesignTests` 4, `FirstRunFlowTests` 6, `LibraryFlowTests` 8, `TagsFlowTests` 10, `SpacesRedesignTests` 7,
  `PeopleRedesignTests` 8, `SearchTabRedesignTests` 6, `SearchFlowTests` 10, `SettingsFlowTests` 17 and
  `SummaryFlowTests` 12 on the build just before it (1e777b6 plus the test fixes; invites are off in UI-test runs
  without `TRANSCRIBE_CONTACT_INVITES=1` either way). First-run failures that passed on the rerun with no change:
  `ShareSheetRedesignTests.testUntickingSomeoneAWorkRuleStillCoversStopsWithoutAsking` and
  `SharedWithMeFlowTests.testPaste` (4 workers); 14 tests that a worker never reached were rerun and passed. No app
  or test fix was needed. `TranscriptColourFlowTests` lives in `SearchFlowTests.swift` and was not in scope.
- **Screenshots** (`design/redesign-shots/G6/`, iPhone 15, fake engine, launched with `simctl` and the tests' seeds):
  `home-tab-bar` (library seed: the tab bar reads Home, People, record key, Search, Settings), `search-shared-by-chip`
  (recipient scenario, People → Sam: Search with the "Sam" person chip and only Sam's copies),
  `settings-summaries-suggest-tags` (Settings → Summaries with Suggest tags on and its footnote),
  `person-contact-card` (canvas seed, `TRANSCRIBE_CONTACTS=canvas-linked`: Karan Mehta's page with the Contact card).
- **Not covered:** every Mac UI test (MacTimelineColumn's caching, the Mac sender filter and Suggest tags on the Mac
  have compiled, not run); a team-signed or Release build (the associated-domains entitlement, the invite gate's
  Release side) is left to CI's release checks; nothing on a real device, real Contacts or real iCloud; the
  w2solutions.ai invite page and `apple-app-site-association` (w2-website #55, a draft on 2026-12-17 05:40 UTC: the
  association file returned the site's home page and `/transcribe/invite` a 404), which the coordinator is putting
  live.
