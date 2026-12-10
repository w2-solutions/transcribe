---
paths:
  - "**/*LanguageProvider*"
  - "**/*LocalServer*"
  - "**/*RemoteAPI*"
  - "**/*ModelProvider*"
  - "TranscribeKit/Sources/TranscribeKit/Summaries/**"
  - "Apps/Shared/Sources/Settings/Sections/SummariesSettingsSection.swift"
---

# Model providers: a model server on this Mac and hosted models

Decided on 2026-12-05 at Liam's request. **Partly built** (2026-12-10, branch `local-models`, not released): milestone 1 of five, a real provider for a model server on this Mac, reachable only in test runs with `-showModelProviders` (see "As built: milestone 1"). The model list, fallback, detection, "Open Ollama", tools for local chat, the Settings UI and hosted models are not built; `RemoteAPIProvider` is still the stub described in `summaries-engine.md` "Stub providers". This decision replaces the line "no API key field, no OpenAI, Anthropic or other cloud provider" in Tom's design draft (`docs/local-ai-design.html` on the branch `chore/local-ai-design`, 2026-12-03). The draft's loopback client design still stands for local servers.

## Decisions

- **Both kinds are supported.** The first is a model server the user runs on this Mac: Ollama, LM Studio, `mlx_lm.server` or llama.cpp. The second is a hosted model reached with the user's own API key: Anthropic (Claude), OpenAI, xAI (Grok) and others. Local servers are built first; hosted models come later.
- **The model list.** Settings → Summaries shows the models in the order Transcribe tries them. The user adds, removes and reorders them, so they always know which model is used first and which are fallbacks.
  - **One list across the user's devices** (Liam, 2026-12-10; this replaces "per device, never synced" of 2026-12-05). A row is a model on a device ("qwen3:14b on MacBook Pro", "Apple's model on iPhone"), and the list and its order sync through the user's private iCloud, so every device shows the same ranking. Not built; see "Open decisions" for what it still needs.
  - Each row shows a live status: Ready, Server not running, Model not downloaded, Not available on this {device}, or Key missing. A row on another device shows what that device last reported.
  - Apple's on-device model is an ordinary entry. It can be moved down or removed.
- **Fallback.** Each summary job and each chat uses the first ready model in the list.
  - A model that is not in the list is never used. Adding a hosted model is the user's choice to send transcript text to that company.
  - A job that fails part way through starts again on the next model, rather than mixing models in one summary. The summary records the model that made it (`by.provider`, `by.model`).
  - A chat stays on the model it started with.
  - With no model ready, summaries wait and the status reads "No model ready".
  - **Across devices: whatever is available at the time** (Liam, 2026-12-10). By default nothing waits for a model that is not available now: a job goes to the highest row that is ready at that moment, on whichever device that is, and a row on a device that is asleep, closed or not ready is passed over at once. The user can set a number of minutes to wait for a higher row first (Settings, per device or synced: not decided). Claude's reading of "available at the time" for a row on another device: that device reported the model Ready and was seen recently; how recently, and how long to give such a device before the next row takes over when it does not deliver, are open.
- **Reordering during a job.** A summary already being made finishes on its model (Liam, 2026-12-05).
- **Each device reports its own models.** A local server exists only on its own Mac and is only ever reached from that Mac, so each device finds its own models and reports their names and status in its synced `Device` record. With "Sync with iCloud" off a device knows only itself, and its list holds only its own models. A server's address and an API key never sync. Summaries made with any model sync as they do today.
- **Local servers are Mac only.** They are reached only at this Mac's loopback address (`127.0.0.1`, `[::1]`, `localhost`), with no redirects and no proxy. They speak the OpenAI-compatible API (`/v1/models`, `/v1/chat/completions`). Settings says plainly that Transcribe sends text only to this Mac and can't tell whether that server passes it on.
- **Detection.** Transcribe looks for a running server at the usual addresses (Ollama 11434, LM Studio 1234, `mlx_lm.server` and llama.cpp 8080). Every model it finds is added to the bottom of the list by itself (Liam, 2026-12-10; this replaces "suggestions with an Add button" of 2026-12-05). It never moves a model up, never reorders, and never adds back one the user removed. This covers models on the device only: Apple's model and a local server's models. A hosted model is never added by itself (adding one is the user's choice to send transcript text to that company), and Ollama's cloud models are never added.
  - A server that isn't running is offered by name when its app is installed ("Open Ollama").
  - A command-line server appears once it is running.
- **Starting a server.** Transcribe may open the server's app (Ollama.app, LM Studio) when a job needs it. It asks once and remembers the answer (Liam, 2026-12-05). It never runs command-line programs (the sandbox forbids it, and it would be unsafe) and never quits another app.
- **Memory.** Transcribe does not unload a local model straight after a batch. The model stays loaded for a few minutes, as Ollama does by default (5 minutes), and the server then frees it (Liam, 2026-12-05).
- **Hosted models on the iPhone too.** This works on any iPhone, including the iPhone 15, which can't run Apple's model.
- **The summary prompt can be changed in Settings** (Liam, 2026-12-10). The user can edit the prompt Transcribe uses to summarise, with a way back to the default. What exactly is editable, whether it syncs and what happens to summaries already made are not decided; see "Open decisions".
- **What a model receives.** Audio and voice data (embeddings, samples, negatives, group labels) never go to any model. A model receives only what the summariser and chat already send to Apple's model: transcript text, speaker names and titles. Prompts and answers are never logged.

## As built: milestone 1 (2026-12-10)

- **Module `TranscribeLocalModel`** (depends on TranscribeCore only; the only module that talks to a model server; linked by the Mac app only). `Summaries/` in TranscribeKit still has no network code: the Mac's `Composition` hands `LanguageProviders` a `LocalServerFactory`, and every other platform and test gets `NoLocalServerProvider`.
- **Loopback only** (`LoopbackEndpoint`, `LoopbackHTTPClient`). The typed address must be `http`, a loopback host, with no user, query, fragment or path beyond `/v1`. Requests always go to an address literal (`localhost` is connected as `127.0.0.1`, never looked up). The session is ephemeral with every proxy key off, no cookies, cache or credentials; redirects are refused; a connection whose remote address is not loopback marks the client `strayed` and it sends nothing more.
- **App Transport Security does not block it** (measured: the sandboxed preview copy reached `http://127.0.0.1:11434` with no `NSAppTransportSecurity` key). No Info.plist key was added. `release-mac.sh` has no Info.plist allowlist, only the entitlements one, which already has `network.client`.
- **The provider** (`LocalServerProvider`) answers `availability()`, `generator()` and `chatSession` from its last look at the server, never from the network, because they are called on the main actor. It looks at `/v1/models` every 10 s while the server or model is missing and every 60 s while ready, and at once after a failed call. Statuses: not set up, server not running, model not downloaded, not on this Mac, ready.
- **Ollama's cloud models are refused** (`notOnThisMac`): a name ending `:cloud` or `-cloud`, or an entry with `remote_host` in `/api/tags`. When `/api/tags` cannot be read the model is not ready.
- **Thinking never reaches an answer** (`ThinkFilter`, `LocalCompletion`). Requests ask for no thinking (`reasoning_effort: "none"` and `chat_template_kwargs.enable_thinking: false`). Three things are learnt per provider, in memory: a server that answers 400 to that is asked without it; a model that thinks anyway gets 1,024 more answer tokens; a model whose answer starts inside its thinking shows nothing until `</think>`.
- **Context.** The summariser and chat budget from `info.contextSize`: the server's context less a twentieth (token counts are estimates: 1 per 3 ASCII characters, 1.5 per other character, 8 per message). 4,096 is assumed when the server does not say; more than 32,768 is never used. llama.cpp (`/props`) and LM Studio (`/api/v1/models`, `/api/v0/models`) are asked for it.
  - **Ollama's is learnt from Transcribe's own answers.** Measured on 0.14.2: a model another client loaded at 8,192 was reloaded at 4,096 by one `/v1/chat/completions` request, and a prompt longer than the context loses its start without an error. So a look assumes 4,096; after each answer `/api/ps` is read, later jobs use that value, and an answer that got less than it was budgeted for fails as `contextExceeded`.
- **A word limit on every summary call.** A local model does not know its token limit and writes until the server cuts it off. Measured on qwen3:14b with `max_tokens` 486: notes ended at the limit 3 times of 3 without a stated limit, and by themselves 3 times of 3 with "Keep the whole answer under 260 words." `LocalTextGenerator` adds that sentence (0.55 words per answer token) to the instructions; Apple's model and the shared prompts are unchanged.
- **No guided generation and no tools** (`supportsGuidedGeneration` and `supportsTools` false). Summaries use the labelled plain text. Chat on a transcript too long for the context answers from the passages the app's own search sends with each question, and its instructions name no tools.
- **Summaries** run through the unchanged `ChunkedSummariser` and record `by.provider` `localServer` and `by.model` the server's name. While the server or model is missing the device reads `unsupported` to other devices and a recording says "The model server on this Mac isn't running. Summaries start when it is."; jobs start within about 10 s of it coming back.
- **Prompt version 2.** The labelled form showed one example line per list, and Qwen copied each literally (3 of 3 runs): exactly one key point and one decision for a 45-minute meeting, and the owner "Name". The lists now say what they hold ("the main points, at most 7, most important first…", "what was decided…"), which gave 7 to 9 points and 7 decisions from the same notes (the whole run on the 45-minute fixture gave 15 points, 7 decisions and 7 owned actions: the model does not always keep to 7, and nothing in the code cuts the list). The action line was `- Name: a task`; it is now "the name of the person who will do it: the task (start with the task when nobody owns it)", and `SummaryTextParser` drops a placeholder owner (`Name`, `None`, `Nobody`, `No one`, `Someone`, `Anyone`, `Unassigned`, `Unknown`, `TBD`, `N/A`). Apple's model uses this form only as its fallback.
- **Settings** (still behind `-showModelProviders`): the server address and model name are saved when the field is left, with a Status row and the note "Transcribe sends transcript text only to this Mac. It can't tell whether that server passes it on."
- **Tests.** `TranscribeLocalModelTests` runs against a scripted server on a loopback port. `LocalModelTests` runs a real server: `cd TranscribeKit && TRANSCRIBE_LOCAL_MODEL=qwen3:14b swift test --filter LocalModelTests` (`TRANSCRIBE_LOCAL_SERVER` for another address).

### Not yet verified

- Only Ollama 0.14.2 with `qwen3:14b` on an M4 Max has been run for real. LM Studio, `mlx_lm.server` and llama.cpp are covered by scripted tests only, including their context pages.
- A model that starts inside its thinking (DeepSeek-R1 on `mlx_lm.server` or llama.cpp) shows its thinking in the first answer after launch, while it streams.
- `mlx_lm.server` may serve one request at a time; the status could then read "Server not running" during a long answer.
- A server bound only to `::1` is not found when the address says `localhost`.
- The token estimate on non-Latin text.
- The reworded labelled form on Apple's model (its fallback when guided generation fails): changed for Qwen, not run on Apple's.
- Summary quality on qwen3:14b is the model's own: a 20-second recording gets 4 to 7 key points that restate each other (a variant asking for "one or two for a short conversation" gave 15 to 18 points on a long one, so it was not kept), a long one can repeat an action or list things that are not tasks, and a task with two owners ("Elena and Priya: …") keeps no owner.

### Left for the later milestones

- One provider is one server and one model. The model list needs one monitor per server and one provider per model.
- "Not on this Mac" shows for a cloud model and for an address that is not accepted; each needs its own wording.
- After a failure mid-job the usual backoff applies (1 min, then 10 min) even when the server is back sooner.

## Open decisions

- The cross-device list (2026-12-10) needs: a new field on the `Device` record for the models a device has (a CloudKit schema change); where the synced order is kept; how recently a device must have been seen for its row to count as available; and how long an available row on another device is given before the next one takes over (today's hand-off wait is 30 minutes, a guess: `summaries-engine-status.md`). Not built.
- **The schema deploy.** On 2026-12-10 Liam asked for this change's deploy to be done with Claude in Chrome, as on 2026-12-06 (`sync.md`). There was nothing to deploy that day: the field does not exist until the list is built and seeded in Development. When it does, his instruction covers that one deploy; show him the console's Production diff before the final step, and the rule that no agent seeds or deploys stands for anything else.

- Where an API key is kept. The recommendation is the Keychain, so the key survives a relaunch; the stub keeps it in memory until Transcribe quits.
- Whether automatic summaries may use a hosted model, or only Summarise by hand.
- Whether copies other people share with the user may use a local server or a hosted model. Today they use only the on-device model (`sharing.md`).

## To change when it is built

- The Summaries footnote "nothing is sent anywhere to make them" (`summaries-ui.md`), whenever a hosted model is in the list.
- `StubProvidersTests` (`theStubsFileOpensNoConnection`, `everyStubCallMakesNoRequest`). Keep the network code in its own module, as `TranscribeAppleModel` holds Apple's model, so that `Summaries/` can stay free of network code.
- The `-showModelProviders` gate in `LaunchConfig` (test runs only) and `LanguageProviders.showsChoice`.
- The settings keys `languageProvider`, `localModelURL`, `localModelName`, `remoteModelURL` and `remoteModelName`, which become one ordered list per device.
- Check whether App Transport Security allows plain `http` to `127.0.0.1` without `NSAllowsLocalNetworking`. A new Info.plist key must also go into `release-mac.sh`'s allowlist.
