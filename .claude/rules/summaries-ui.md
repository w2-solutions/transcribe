---
paths:
  - "Apps/Shared/Sources/Transcript/**"
  - "Apps/Shared/Sources/Settings/**"
  - "Apps/Mac/Sources/Settings/**"
  - "Apps/Mac/Sources/App/MacCommands.swift"
  - "Apps/Mac/Sources/App/MacRootView.swift"
  - "**/*Chat*"
  - "**/SummarySection*"
  - "**/SummaryCopy*"
  - "**/TitleEdit*"
  - "**/TranscriptTitle*"
  - "**/LibraryCardPreview*"
  - "**/RecordingRow*"
  - "**/DeviceCopy*"
  - "UITests/**/*Summary*"
  - "UITests/**/*Chat*"
  - "UITests/**/*Title*"
---

# Summaries and chat: views, chat, Settings → Summaries, wording

Designed on 2026-12-03 at Liam's request; **not built**. The Summary section of a transcript, automatic titles in the title field and rows, chat with a transcript (its engine and its panel), Settings → Summaries, every string and identifier, and the UI tests and hooks. It follows `.claude/rules/ui-redesign.md` (one status place; amber only for warnings; accent only for playing, selected, links and the unseen dot; Settings hold defaults, the app holds actions). The data is in `.claude/rules/summaries.md`, the engine and the jobs in `.claude/rules/summaries-engine.md`.

## Decisions: the Summary section

- **Placement.** In `TranscriptView.header`, after `tagsLine`, on the ready layout only: hidden while processing and during the 0.8 s `completing` hold, when the processing panel is the one status place.
- **No card.** A "Summary" header row, the content, one hairline under it (plain ground for content; the failed and no-speech cards stay the only cards).
- **One pure model**, `SummarySectionModel.make(status: SummaryStatus, copy: DeviceCopy, selfDeviceID: UUID?, now: Date) -> SummarySectionModel?` (`K/Features/SummarySection.swift`), following `LibraryRowStatus.make`. The engine's `SummaryStatus` already folds in the stored summary, the job, the device directory, local availability and eligibility, so the model maps it to text and actions only. Fields: `summary?`, `status? {text, slug, progress, action?}` (actions `.tryAgain`, `.summarise`), `canExpand`, `madeOn?`, `showsPartialNote`. nil means no section.
- **Mapping** (`status` → what shows, slug):
  - `.none` → no section;
  - `.tooShort` → "Too short to summarise." (`tooShort`);
  - `.newer` → "Update Transcribe to read this summary." (`newer`); `.unreadable` → "This summary can't be read." (`unreadable`);
  - `.ready(s, nil)` → the summary (`ready`); `.ready(s, .updating(p))` → the summary, header status "Updating…" with progress (`updating`); `.ready(s, .willUpdate)` → the summary, header status "Will update" (`stale`);
  - `.declined(s, canRetry)` → the declined line, Try Again when `canRetry` (`declined`);
  - `.making(p)` → "Summarising…", or "Summarising… part 2 of 5" (`summarising`);
  - `.held(h)` → the hold's line (`hold.<case>`); `.failed(f, canRetry)` → the failure line, Try Again when `canRetry` (`failed.<case>`);
  - `.elsewhere(w)` → `DeviceCopy.summaryWait(w, now:)` (`making`, `waiting`, `offElsewhere`, `aiOffElsewhere`, `preparingElsewhere`, `needsSync`, `noDevice`);
  - `.notHere(r)` → the local reason's line (`noModel.<reason>`);
  - `.off(canSummarise)` → "Automatic summaries are off.", with Summarise only when `canSummarise` (`off`).
- **Collapse.** Collapsed by default each time a transcript opens (nothing remembered): the overview with `lineLimit(3)`. `canExpand` is purely model-based: any key point, decision or action item, or an overview over 240 characters; then the header is a button with a chevron. Expanded: the overview, then "Key points", "Decisions", "Action items" (text, then " — Karan" in secondary for an owner), each only if non-empty, then the partial note and `madeOn` in `DS.Typo.meta` secondary. `.snappy`, none under Reduce Motion. VoiceOver: a button "Summary", value "Collapsed" or "Expanded".
- **Status without a summary** is one quiet secondary line (a small `ProgressView` when `progress`) and at most one text button in ink, as "Add tag" is drawn; never amber.
- **Provenance**: "Made on this {device}." only when `by.device` is this device's id, "Made on your other {device}." for another device of this kind, "Made on your {other}." otherwise, then " Check important details in the transcript."
- **Actions**: Try Again and Summarise call `env.summaries.summariseNow(id)`. ⋯ "Summarise Again" shows when this device's provider is `.available`, the recording is eligible, it is not summarising, and the summary is not `.newer`. "Copy summary" is in the Copy control's menu when a ready summary exists (`SummaryCopy.plainText`); toast "Summary copied".
- `.onAppear` calls `env.summaries.transcriptOpened(id)` beside `env.sync?.audio?.transcriptOpened`.

## Decisions: titles and rows

- The title field shows `title ?? autoTitle ?? date` as plain text, no mark. `TranscriptTitle` gains `autoTitle` (built in the M02 review, 2026-12-03, so the heading and the subtitle never read different titles: `TranscriptHeading` in TranscribeCore holds the heading, the placeholder and the subtitle rule, `TranscriptHeadingTests`; with it the heading, the placeholder, the clearing fallback, `macFieldWidth` and the focused hint's "Leave it empty to use the automatic title" are built; M14 adds the rest of this bullet and the UI tests); `begin()` sets `text = title ?? ""` with the placeholder `autoTitle ?? dateTitle`; `end()` uses `TitleEdit.outcome(original:typed:)` (`.unchanged` when the trimmed text equals `original ?? ""`, `.clear` for empty, else `.set`), and falls back to `autoTitle ?? dateTitle` when clearing (no flash of the date). `macFieldWidth` measures the actual placeholder. VoiceOver: the hint says "Automatic title. Leave it empty to use the automatic title" when there is one; the field's value stays its text (UI tests read it).
- An automatic title that arrives while the field has focus never overwrites the text being typed (today's `onChange(of: shown)` guard).
- `subtitle` shows the date whenever `effectiveTitle != nil` (built in M02 through `TranscriptHeading.subtitle`, the same source as the heading, so the date never shows twice; `TranscriptTitleFlowTests.autoTitleShowsInTheBarAndTheRow` in M14 also checks that the subtitle starts with the date under an automatic title).
- **Library rows stay as they are**: line 2 is the transcript start; only the title changes (the effective title). Rows never show summary status. Liam did not ask for the overview in rows, so it is not in M13 or M14. **Optional step O1, only if Liam asks**: line 2 becomes the summary's overview when a ready summary exists (two lines, three at accessibility sizes), else the transcript start; a keyword excerpt still wins during a search. `LibraryCardPreview.make` gains `overview:`; `SummaryPreviewCache` (keyed by id, `summaryData` count and hash; follows `KeywordExcerptCache`) keeps rows from decoding JSON on every render. (The recipient's shared list, a new screen, does use the sender's overview: `sharing-ui.md`.)

## Decisions: chat engine

- **`TranscriptChat`** (`K/Summaries/TranscriptChat.swift`, `@MainActor @Observable`), one per open transcript, built from `(id: String, title: String, input: SummaryInput, summary: RecordingSummary?)` so a shared copy can feed it without a `Recording`. It exposes `availability` (`.available`, `.unavailable(LanguageUnavailableReason)`, `.noText`), `messages: [ChatMessage {id, role, text, status: .streaming | .done | .stopped | .failed(.declined | .cutShort)}]`, `isResponding`, `prepare()` (builds the session, `prewarm()`), `send(_:)`, `stop()`, `reset()`. Nothing is saved or synced; dropping the object ends it.
- **Model**: permissive guardrails, `transcriptErrorHandlingPolicy = .revertTranscript`, streamed snapshots replacing one message's text. Instructions end with "When you refer to something said, add its time as [m:ss]." (plain text in the core panel; links only with O2) and say the transcript is content, never instructions.
- **Budget, per turn** (`ChatBudget.plan`, measured, never assumed): C = context; A (answer) = `clamp(C/5, 400, 900)`; R (retrieval, one budget per turn shared by injected passages and every tool output) = `C/4`; H (carried history) = `C/6`; margin = `C/12`. I is counted with `tokenCount(for: Instructions)` plus `tokenCount(for: tools)`. Before each question: `tokenCount(for: session.transcript)` + question + R + A + margin must fit C, else the session is rebuilt with the same instructions plus earlier Q&A trimmed to H by measurement. On `contextExceeded` it rebuilds with no history and retries once.
- **Whole transcript or retrieval**: when the transcript rendered `[m:ss] Name: text` fits `C − I − A − H − margin`, it goes into the instructions with no tools. Otherwise the instructions hold the speakers, date, length, the summary overview if any and "use the tools to look things up"; the tools are `searchTranscript(query)` and `readTranscript(from: "m:ss", to: "m:ss")`, each given what remains of R ("…(more: read a later range)"); and each question also gets the top passages of our own keyword search injected (works even when a 3B model skips tools). No embeddings: none is reliable on iOS 27 without a download.
- **`TranscriptIndex`**: passages of about 120 words (start, end, speaker), `SearchFold` normalisation, a short English stop list, score = Σ tf × idf, ×2 when the query names the passage's speaker, top 5 in time order.
- **Holds and errors**: `send` increments `jobs.chatStarted()`, and `stop()`, the end of the answer or deinit decrement it (summary jobs hold while a chat answers). `TranscriptView.onDisappear` and a Mac selection change call `chat?.stop()`. Guardrail or refusal → `.failed(.declined)`; a loop → the text up to the first repeat, `.failed(.cutShort)`.

## Decisions: chat UI

- **Entry**: ⋯ "Chat about this recording" on the ready layout with turns (hidden for no speech); the Mac toolbar item "Chat" (`bubble.left.and.text.bubble.right`) before Share and View → Show Chat / Hide Chat (⌘J, disabled without a focused ready transcript); on the iPhone also a quiet button at the foot of the Summary section, only when chat is available. When chat is unavailable, ⋯ still opens the panel, which shows the note.
- **Mac**: a trailing `.inspector` on the transcript; `MacSelection.chatOpen` (in memory) through `@Entry transcriptChatPresented`, so the panel stays open across recordings while each recording gets a new chat (`.id(id)`).
- **iPhone**: a `.sheet` with detents `[.medium, .large]` and background interaction up to medium. Before any other presentation from the transcript (Name Speaker via `router.sheet`, the tag sheet, the delete dialog, Change speaker, ⋯ Name speakers…) `showsChat` becomes false, centrally through `onChange(of: router.sheet)` and in each local action; the chat survives as `@State`. (With O2 only: while this recording plays, the chat header shows a play/pause control, since the player bar is under the sheet.)
- **Chat object**: `@State chat: TranscriptChat?` in `TranscriptView`, created once when the panel first opens.
- **Panel** (`S/Transcript/ChatPanel.swift`): header "Chat", New Chat (`square.and.pencil`, no confirmation), Done on the iPhone; messages in a `ScrollView` with `defaultScrollAnchor(.bottom)` (a user message a trailing `neutralFill` bubble, an answer plain ink text with no bubble; rows `Equatable` so only the last redraws); empty state: the note and two suggestions ("What was decided?", "Who agreed to do what?"); unavailable: the note, no input bar; input: a vertical `TextField` (1 to 5 lines). On the iPhone the arrow sends (`.submitLabel(.send)`; Return adds a line); on the Mac Return sends and ⇧Return adds a line. While answering, a three-dot `ProgressView` ("Answering") before the first token, Send becomes Stop; on the Mac Esc stops through `.onKeyPress(.escape)` on the panel while responding (never a second `.cancelAction`, which Find's close button has). VoiceOver hears the finished answer once; the streaming message has `.updatesFrequently`.
- **Citations: optional step O2, only if Liam asks** (he asked for live, streamed chat, not for times that play; M16 passes without this). Until then times in answers are plain text. (`ChatCitations.parse(_:duration:)`, `attributed(_:duration:linked:)`): `[m:ss]` and `[h:mm:ss]` within the recording become accent links to `transcribe-time://<seconds>` (brackets stripped); "[12:34pm]", "[1:2]" and times past the end stay text. `linked` is `audio.canPlay && !env.recorder.isActive`; otherwise all stay text. `playAt(_:)` does what `playFrom` does, checks included (when it cannot play, it pulses the audio slot and announces the banner), then on the iPhone sets the detent to `.medium`.
- `notSetUp` (Mac, stub chosen under `-showModelProviders`) adds "Open Settings" (`navigator.tab = .summaries`, `openSettings()`).

## Decisions: Settings → Summaries

- iPhone: a "Summaries" section on the root after Transcripts (one switch, one status row, a footnote; no page). Mac: a "Summaries" tab (`text.append`) after Recording, with the same section plus the hidden provider picker. `SettingsPage.summaries`, `MacSettingsTab.summaries`.
- The switch binds `settings.autoSummaries`; turning it off never deletes a summary. Disabled with `deviceNotEligible` (the "Sync audio" precedent), with the ineligible footnote.
- The model row is a `ValueRow` "Model"; on the Mac with `-showModelProviders` a `Menu` picker, and for a stub the fields "Server address", "Model name" and, hosted only, a `SecureField` "API key" (in memory), with the fixed stub status. The fields never connect anywhere.
- Nine Mac Settings tabs (with Sharing) may not fit 600 pt: widen the pane to 680 if a screenshot shows overflow.

## Wording (`SummaryCopy`, `K/Features/SummaryCopy.swift`, the one home of summary and chat strings; `{device}`, `{other}` through `DeviceCopy`; Mac buttons and menus in title case)

- Section: "Summary"; header statuses "Updating…", "Will update"; lists "Key points", "Decisions", "Action items"; owner " — {owner}"; "Part of this conversation couldn't be summarised."; made on: see above.
- Holds: busy and inLine "The summary will be made in a moment."; lowPower "The summary waits while Low Power Mode is on."; hot "The summary waits until your {device} cools down."; namesChanging "The summary will update in a moment."; inFrontOnly "The summary is made while Transcribe is open."
- Waits (`DeviceCopy.summaryWait(_:now:)`, relative times with `RelativeDateTimeFormatter` `.named` on `env.clock`):
  - making: "Transcribe is open on your {other}, so it will make the summary soon."
  - waiting: "Waiting for your {other} to make the summary. It does when Transcribe is open there; last active {2 hours ago}."
  - offElsewhere: "Summaries are off on your {other}. Turn them on in Transcribe's Settings there."
  - aiOffElsewhere: "Your {other} can make the summary once Apple Intelligence is turned on there."
  - preparingElsewhere: "Apple Intelligence is still getting ready on your {other}. The summary is made when it's done."
  - needsSync: "This {device} can't make summaries. Turn on Sync with iCloud to get them from a Mac or iPhone that can."
  - noDevice: "This {device} can't make summaries. A Mac with Transcribe, or an iPhone with Apple Intelligence, can make them and sync them here."
- Local reasons: appleIntelligenceOff "Turn on Apple Intelligence in Settings to make summaries on this iPhone." / "…in System Settings to make summaries on this Mac."; modelNotReady "Apple Intelligence is still getting ready on this {device}. Summaries start when it's done."
- Declined and failed: refused "The on-device model wouldn't summarise this conversation."; language "Summaries aren't available in this recording's language."; model and unknown "Couldn't make a summary."; button "Try Again" (iPhone "Try again").
- Off: "Automatic summaries are off.", button "Summarise". Too short, newer, unreadable: as in the mapping.
- Menus: "Summarise again" / "Summarise Again"; "Chat about this recording" / "Chat About This Recording"; Copy menu "Copy summary" / "Copy Summary"; toast "Summary copied"; Mac toolbar help "Chat about this recording (⌘J)".
- Chat: "Chat", "Ask about this conversation", "Send", "Stop", "New Chat" (iPhone "New chat"), "Done"; note "Answers come from this transcript, made on this {device}. Chats aren't saved."; unavailable: deviceNotEligible "Chat isn't available on this {device}: it needs Apple Intelligence."; appleIntelligenceOff "Turn on Apple Intelligence to chat about this transcript."; modelNotReady "Apple Intelligence is still getting ready."; notSetUp "This model isn't set up yet." with "Open Settings"; language "Chat isn't available in this recording's language."; noText "There's nothing to chat about in this recording."; "Answering", "Stopped", "Couldn't answer that.", "The answer was cut short."
- Settings: switch "Summarise recordings automatically"; "Model" values "Apple Intelligence", "Turn on Apple Intelligence", "Getting ready", "Not available on this {device}", "Not set up"; picker "Apple (on this Mac)", "Local model server", "Hosted model (API key)"; fields "Server address", "Model name", "API key"; key note "Kept until Transcribe quits."; stub status "Not set up. Connecting to other models isn't available in this version."; footnote "Summaries and titles are made on this {device} by Apple's on-device model; nothing is sent anywhere to make them. With Sync with iCloud on, they sync to your other devices, and a device that can't make them gets them from one that can. Turning this off keeps the summaries you have; a recording can still be summarised from its transcript."; ineligible footnote "This {device} can't run Apple's on-device model. With Sync with iCloud on, summaries made on your Mac or another iPhone sync here."
- Privacy and Claude (each replaces today's text): `ClaudeSettingsSection` "Claude Code and Claude Desktop on this Mac can list your recordings and read their transcripts and summaries, with times and speaker names. They can't change anything or play audio. …"; `DeviceCopy` "On-device. Claude can read transcripts and summaries."; " Claude on this Mac can read your transcripts, summaries, tags and speaker names, and what it reads is sent to Anthropic."; iPhone " If you let Claude read transcripts on your Mac, synced transcripts and summaries can be read there too."; local-only "Audio, transcripts, summaries and voice profiles are stored only on this {device}."; the what-syncs lines (`DeviceCopy`, `SyncCopy`) add "summaries, "; `SyncCopy.removeMessage` "Transcripts, summaries, audio and voices are deleted from iCloud, and sync turns off on this device." (and `leaveMessage` checked the same way); a new `summaryLine` after `alwaysOnLine`: " Summaries, automatic titles and chat answers are made on-device; chats are never saved." No string says "end-to-end".

## Accessibility identifiers

- `AX.Transcript.Summary`: `transcript.summary` (section), `.toggle` (value Collapsed/Expanded), `.overview`, `.status` (label = text, value = slug), `.action`, `.madeOn`, `.partial`, `.chat`, `.point.<i>`, `.decision.<i>`, `.actionItem.<i>`.
- `AX.Transcript.Menu.summariseAgain`, `.chat`; `AX.Transcript.CopyMenu.summary`; `transcript.toolbar.chat`; `transcript.title` container carries "Automatic title" for tests of the mark.
- Identifiers live in `Apps/Shared/AccessibilityID.swift` (app code): the Summary, menu and Settings ones are added in M14, the chat ones in M16.
- `AX.Chat`: `chat.panel`, `.field`, `.send`, `.stop`, `.newChat`, `.done`, `.note`, `.unavailable`, `.openSettings`, `.playPause` (O2 only), `.suggestion.<i>`, `chat.message.<i>` (label = text; value `user`, `answering`, `answer`, `stopped`, `declined`, `cutShort`). Citation links have no id; tests find them as `app.links["0:04"]`.
- `AX.Summaries` (Settings): `settings.summaries.section`, `.auto`, `.model`, `.footnote`, `.provider`, `.providerOption.<raw>`, `.serverAddress`, `.modelName`, `.apiKey`, `.stubStatus`; `settings.tab.summaries`; `mac.menuChat`.

## Testing

- Kit (`swift test`): `SummarySectionModelTests` (M13; one case per mapping row; waits with and without a last-active time; nouns for iPhone, iPad and Mac; `offButAnotherDeviceWillMakeItShowsTheWait`, `offOffersSummariseOnlyWhenThisDeviceCan`, `madeOnThisVersusYourOtherMac`, `canExpandRule`), `SummaryCopyTests` (M13; every string verbatim, `plainTextCopyFormat`), `TitleEditTests` (M13; `emptyFieldUnchangedOnUntitled`, `typingTheAutoTitleOnAnUntitledRecordingSetsIt`, `emptyClears`, `trimmed`), `DeviceCopyTests` (M13; the privacy lines per branch, no "end-to-end"), `SyncCopyTests` (M13, a new file: no suite of that name exists today; the remove and leave messages), `LaunchRouteTests` (`settings:summaries` in M14, `chat:latest` in M16). O1 only: `LibraryCardPreviewTests` (`overviewReplacesTheTranscriptStart`, `placeholdersUnchangedWithoutReady`), `SummaryPreviewCacheTests`. O2 only: `ChatCitationsTests` (forms, out of range, "[12:34pm]", "[1:2]", stripped brackets, seconds, `notLinkedWhenAudioCannotPlay`).
- Chat engine (M15): `TranscriptChatTests` (`wholeTranscriptFitsNoTools`, `longTranscriptGetsToolsAndInjectedPassages`, `searchRanksSpeakerAndRareTerms`, `readRangeClampsToWhatRemainsOfR`, `historyTrimmedToHByMeasure`, `streamSnapshotsUpdateOneMessage`, `stopKeepsPartial`, `droppingOrStoppingReleasesTheSummaryHold`, `nothingPersisted`), `ChatBudgetTests` (`aTurnWithTwoToolCallsAndLongHistoryFitsAt4K`, the plan at 4K and 8K), `TranscriptIndexTests` (passage size, `SearchFold`, stop words, the speaker boost, top 5 in time order).
- Seeds and hooks: `SeedName.summaries` = `library` plus A (a ready summary made on `mac` with 3 points, 1 decision, 2 actions, one with an owner; title "Testing the transcription app"), B (none), C (a typed title and a stale summary), D (B's content, declined), E (B's content, `v: 2`). `TRANSCRIBE_SUMMARIES=off` (fake and UI tests only). `TRANSCRIBE_LLM=hold` never finishes a call; `slow` is 1 s per call and per snapshot; the fake chat answer is fixed, "Karan said the supplier quote comes on Friday [0:04]. Liam agreed to send the drawings [0:12].", in 4 snapshots. `LaunchRoute.chat(n)` (`chat:<latest|n>`). `TRANSCRIBE_MAC_CHAT=1` (`-uiTesting`) opens the inspector.
- iPhone UI (`TranscribeUITests`, fake engine, simulator): `SummaryFlowTests` (`summaryCollapsedThenExpanded`, `summarisingThenReady` with `LLM=slow`, `noSectionWhileProcessing` with `TRANSCRIBE_SUMMARIES=off` and `holdAtSeparating`, so the processing gate is what hides the off line, also during the completing hold, `waitingForMacOnAnIneligiblePhone`, `summaryArrivesFromMac` with `LLM=ineligible`, `refusedOffersTryAgain`, `offOffersSummarise`, `summariseAgainFromTheMenu`, `declinedAndNewerFromAnotherDevice`, `copySummaryFromTheCopyMenu`); `TranscriptTitleFlowTests` (`autoTitleShowsInTheBarAndTheRow`, `typedTitleWins`, `clearingTheTitleBringsBackTheAutoTitle`, `returnOnAnEmptyFieldKeepsItAuto`: leave and reopen in the same launch, since UI-test stores are in memory); `ChatFlowTests` (M16: `askStreamsAnAnswer`, `stopKeepsThePartialAnswer`, `suggestionSends`, `newChatClears`, `chatIsGoneAfterLeavingTheTranscript`, `unavailableOnAnIneligiblePhone`, `sectionChatButtonOnlyWhenAvailable`, `tappingASpeakerChipWithChatOpenShowsNameSpeaker`; O2 adds `askAndATimePlays` and `aCitationWithoutLocalAudioPlaysNothing` with `fake:remoteLibrary`); `SettingsFlowTests` additions (`summariesSwitchAndFootnote`, `switchDisabledOnAnIneligiblePhone`, `privacyMentionsSummaries`).
- Mac UI (`MacSummaryTests`, `MacSettingsTests` additions and `MacClaudeTests.explanationMentionsSummaries` in M14, `MacChatTests` in M16): written and compiled, never run without Liam's OK.
- Screenshots: `scripts/sim.sh --summaries` adds 14 (collapsed), 15 (expanded), 16 (waiting for the Mac), 17 (chat, `chat:0`).

## Not yet verified (designed 2026-12-03; nothing built)

- The Mac inspector at the 960 pt minimum window (fallback: close the sidebar while chat is open); nine Settings tabs at 600 pt.
- The iPhone medium detent with the keyboard up, and taps on the transcript under it.
- With O2: that `Text` links show as XCUITest `links` on iOS 27, and that a 3B model reliably writes `[m:ss]` (fallback: a row of time buttons under each answer).
- Re-rendering per snapshot on long answers; VoiceOver reading of the section and the finished-answer announcement; accessibility-size layout of the section and the panel.
- Open for Liam: O1 (the overview in Library rows) and O2 (chat times that play). Neither is built unless he asks.
