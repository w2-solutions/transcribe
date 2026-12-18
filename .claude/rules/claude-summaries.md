---
paths:
  - "**/*Claude*"
  - "**/*Hosted*"
  - "**/SpaceSuggester*"
  - "**/*AutoTag*"
  - "TranscribeKit/Sources/TranscribeClaudeAPI/**"
  - "TranscribeKit/Sources/TranscribeKit/Summaries/**"
  - "Apps/Shared/Sources/Settings/Sections/SummariesSettingsSection.swift"
  - "Apps/Shared/Sources/Settings/Sections/ClaudeSettings.swift"
  - "Apps/Shared/Sources/Settings/Sections/ModelListCard.swift"
  - "Apps/iPhone/Sources/Settings/SummariesPhonePage.swift"
  - "Apps/Shared/Sources/App/Composition.swift"
---

# Claude models with the user's own API key

Built 2026-12-18 on the branch `claude/project-thread-qeqrtq` at Liam's request, not released. Not compiled or run when first written (the cloud container has no Swift); see "Not yet verified".

## Decisions (Liam, 2026-12-17 and 2026-12-18)

- The user's own Anthropic API key, not a claude.ai sign-in: Anthropic forbids apps from offering claude.ai login or routing requests through Pro, Max or Ultra plans. Ultra includes $200 a month of API credits (Max $100), claimed at claude.ai Settings → Billing → API credits → Link organization (one Console organisation; 7 days on the plan first; credits expire each billing cycle). A key of that organisation spends them; with no card and no auto-reload, requests stop and nothing is charged.
- The key syncs through the iCloud Keychain (replaces "an API key never syncs"): a synchronizable generic password, service `ai.w2solutions.transcribe.claude-api-key`, account `anthropic`, in the access group `53FBF5CS9U.ai.w2solutions.transcribe.shared` shared by both apps (`keychain-access-groups` in both signed entitlement files). Where a build lacks the entitlement (local Debug, UI tests) it falls back to an item on this device only. Never through Transcribe's own CloudKit records, never logged.
- Claude Opus 5.5 is the default summary model (the first model offered); the user may add Opus 5.5, Sonnet 5.5, Fable 5.2 and Haiku 5.5 (Anthropic's list read with the key; generation 5 or later, no dated ids, no Mythos).
- Haiku 5.5 does the tags and the space ("Model for tags and spaces", per device, never synced: Automatic = Haiku 5.5 while a key works here, else the summary's model; Same as summaries; or a Claude model). This is the one exception to "a model not in the list is never used": a short job on the summary's own text, with a model the user picked for it.
- "Suggest a space" (Settings → Summaries, per device, on by default): after a recording's first ready summary, only when it is in no space, was not put in one by hand, and was made on this device, the model for tags and spaces picks one of the user's spaces or none. Rules (`spaces.md`) still come first; a picked space is not "by hand", so a later rule may move it. The transcript's reason line reads like any automatic filing (no "Filed by Claude" field).
- Claude may make the recipient's own summary of a copy shared with them (Q3, yes): the first ready Apple or Claude row of this device. Model servers still never get another person's transcript. Chat on a shared copy stays Apple-only (follow-up).
- Automatic titles and summaries work as with any row.
- One row for all devices (Liam, 2026-12-18: "they should be grouped all devices as it is the model we are trying to prioritise when it runs remotely not on a local device"): a Claude model is one place in the list, shown once as "Claude Opus 5.5 · on all your devices" (with sync off, "on this Mac"), with this device's status. Underneath it is still one row per device, so whichever device is awake can run it.

## How it is built

- `TranscribeCore/Language/HostedModelSource.swift`: `ClaudeModels` (company `anthropic`, defaults, known ids, display names), `HostedKeyState`, `HostedModelOption`, `HostedKeyError`, `@MainActor protocol HostedModelSource`.
- `TranscribeClaudeAPI` (both apps; the only target that reaches api.anthropic.com): `ClaudeWire` (request body, SSE events, `BlockBuilder`, model list, `offerable`), `ClaudeTransport` + `URLSessionClaudeTransport` (ephemeral, no cookies or cache), `ClaudeErrors` (401/403 key rejected; 400 "credit balance"/402 out of credit; 404 model gone; 413 context; 429/529 rate limited; 408/504 timeout; else 29,000 + status), `ClaudeTextGenerator`, `ClaudeChatSession`, `ClaudeAccount` + `ClaudeProvider`, `ClaudeKeyStore` (`KeychainClaudeKeyStore`, `MemoryClaudeKeyStore`), `ClaudeHub`.
- Requests: streamed Messages API, `anthropic-version: 2023-06-01`. No `thinking`, `temperature` or `top_p` fields (Opus 5.5 refuses them); `output_config.effort` low for titles and tags, medium for notes, combine and chat; `max_tokens` = the response allowance + 4,000 for thinking, with the word limit (60% of the allowance) said in the system prompt. Labelled plain text, no guided generation. Context planned at 200,000 tokens; tokens estimated at 3 ASCII characters (2 others) a token.
- Chat: the conversation is held in the session and sent whole; it only grows, each turn kept exactly as Claude sent it (thinking blocks and signatures included), because current models check earlier turns come back unchanged. Up to 3 tool rounds, at most 4 calls a round; the last round lists the tools with `tool_choice` none (forced `any`/`tool` returns 400). A failed or stopped answer leaves nothing.
- Out of credit: rows show "Out of API credit" and are tried again an hour later (`ClaudeAccount.creditRecheck`). A refused key: "Key refused", until a new key is saved.
- The list: Add Model → Claude adds an explicit row `hosted|anthropic|<model>` for every device the list counts (`ModelRanking.addClaude`); `chooseHosted` sets `hosted.chosen` from this device's explicit Claude rows. No schema change, no CloudKit deploy. Older builds show the rows as not choosable.
- The group (2026-12-18, branch `claude/project-thread-fw5f8y`): `ModelList.groupKey` (Claude keys) and `ModelList.places` make a model's rows one place where its first row is. Every move (`moveToTop`, `moveUp`, `moveDown`, the drag's `move(to:)`, whose place counts places) takes the group whole and brings its rows together, so a list an older build left apart is joined at its next edit; Remove marks every device's row gone; Add puts a device's new row after the group's last. `ModelListPresentation` shows one row per place (`Row.members`; `ref` is this device's row when it has one), drops removed Claude rows from the removed items (Add Model's Claude section brings them back on every device) and offers a model only when no device lists it. `ModelRanking.joinGroups` (on every `refresh`, once the list can be edited, where the build has Claude) adds this device's row of a model another device lists explicitly, unless this device's own row of it carries a gone mark. `ModelChooser`: another device's row of a Claude model is passed over (never waited for, never ends a plan) while this device's row of the same model is runnable and automatic summaries are on here (`ownTwin`).
- Settings (both apps): "Suggest a space" is on Summaries; since 2026-12-18 the key is the "Anthropic (Claude)" row of Settings → Models → Providers (`ProvidersCard`: Add/Change/Remove) and "Model for tags and spaces" is `SmallJobsCard` on Models (`model-providers-ui.md` "Models and Summaries"); `ClaudeKeySheet` (SecureField, checked against `GET /v1/models` before saving) is unchanged.
- Fakes: `FakeHostedModelSource` (no network; `TRANSCRIBE_CLAUDE_KEY` gives a key in DEBUG fake/UI-test runs; a key ending "bad" is refused, "offline" cannot be checked). `ScriptedTextGenerator` answers a space request like a tag request.

## Tests

- `TranscribeClaudeAPITests` (scripted transport, no network): `ClaudeWireTests`, `ClaudeGeneratorTests`, `ClaudeChatSessionTests`, `ClaudeHubTests`, `ClaudeAccountTests`.
- The group: `ModelListTests.aClaudeModelsRowsAreOnePlaceForEveryEdit`, `ModelListPresentationTests.aClaudeModelIsOneRowForAllDevices`, `ModelChooserTests` cases 31 to 31d, `ClaudeSummaryJobsTests.aDeviceThatJoinsLaterGetsTheClaudeRowInItsPlace`.
- `TranscribeKitTests/ClaudeSummaryJobsTests.swift`: rows and Add Model, the top Claude row makes the summary with its provenance, a refused key passes to the next row, Haiku does the tags, Same as summaries, no key, the space suggestion and its switch, settings defaults; `SpaceSuggesterTests`.

## Not yet verified

- Compiled on the Mac on 2026-12-18: `swift build --build-tests`, `make build-mac` and the iPhone simulator build (build-for-testing) succeed; `TranscribeClaudeAPITests` (35) and the affected TranscribeKit filters (185 tests in 20 suites) pass. UI tests not run.
- Never run against the real API, a real key, a real iCloud Keychain, or the provisioning profiles with `keychain-access-groups` (the Mac's Developer ID profile once lacked Associated Domains; check the group is allowed before a release).
- UI tests for the Claude settings: none yet.
