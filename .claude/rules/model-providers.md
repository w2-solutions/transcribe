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

Decided on 2026-12-05 at Liam's request. **Not built.** Today Apple's on-device model is the only real provider; `LocalServerProvider` and `RemoteAPIProvider` are still the stubs described in `summaries-engine.md` "Stub providers", and the picker is shown only in test runs with `-showModelProviders`. This decision replaces the line "no API key field, no OpenAI, Anthropic or other cloud provider" in Tom's design draft (`docs/local-ai-design.html` on the branch `chore/local-ai-design`, 2026-12-03). The draft's loopback client design still stands for local servers.

## Decisions

- **Both kinds are supported.** The first is a model server the user runs on this Mac: Ollama, LM Studio, `mlx_lm.server` or llama.cpp. The second is a hosted model reached with the user's own API key: Anthropic (Claude), OpenAI, xAI (Grok) and others. Local servers are built first; hosted models come later.
- **The model list.** Settings → Summaries shows the models in the order Transcribe tries them. The user adds, removes and reorders them, so they always know which model is used first and which are fallbacks.
  - Each row shows a live status: Ready, Server not running, Model not downloaded, Not available on this {device}, or Key missing.
  - Apple's on-device model is an ordinary entry. It can be moved down or removed.
- **Fallback.** Each summary job and each chat uses the first ready model in the list.
  - A model that is not in the list is never used. Adding a hosted model is the user's choice to send transcript text to that company.
  - A job that fails part way through starts again on the next model, rather than mixing models in one summary. The summary records the model that made it (`by.provider`, `by.model`).
  - A chat stays on the model it started with.
  - With no model ready, summaries wait and the status reads "No model ready".
- **Reordering during a job.** A summary already being made finishes on its model (Liam, 2026-12-05).
- **Per device, never synced.** A local server exists only on its own Mac. Summaries made with any model sync as they do today.
- **Local servers are Mac only.** They are reached only at this Mac's loopback address (`127.0.0.1`, `[::1]`, `localhost`), with no redirects and no proxy. They speak the OpenAI-compatible API (`/v1/models`, `/v1/chat/completions`). Settings says plainly that Transcribe sends text only to this Mac and can't tell whether that server passes it on.
- **Detection.** Transcribe looks for a running server at the usual addresses (Ollama 11434, LM Studio 1234, `mlx_lm.server` and llama.cpp 8080). It lists the models each one serves as suggestions with an Add button. It never adds or reorders a model by itself.
  - A server that isn't running is offered by name when its app is installed ("Open Ollama").
  - A command-line server appears once it is running.
- **Starting a server.** Transcribe may open the server's app (Ollama.app, LM Studio) when a job needs it. It asks once and remembers the answer (Liam, 2026-12-05). It never runs command-line programs (the sandbox forbids it, and it would be unsafe) and never quits another app.
- **Memory.** Transcribe does not unload a local model straight after a batch. The model stays loaded for a few minutes, as Ollama does by default (5 minutes), and the server then frees it (Liam, 2026-12-05).
- **Hosted models on the iPhone too.** This works on any iPhone, including the iPhone 15, which can't run Apple's model.
- **What a model receives.** Audio and voice data (embeddings, samples, negatives, group labels) never go to any model. A model receives only what the summariser and chat already send to Apple's model: transcript text, speaker names and titles. Prompts and answers are never logged.

## Open decisions

- Where an API key is kept. The recommendation is the Keychain, so the key survives a relaunch; the stub keeps it in memory until Transcribe quits.
- Whether automatic summaries may use a hosted model, or only Summarise by hand.
- Whether copies other people share with the user may use a local server or a hosted model. Today they use only the on-device model (`sharing.md`).

## To change when it is built

- The Summaries footnote "nothing is sent anywhere to make them" (`summaries-ui.md`), whenever a hosted model is in the list.
- `StubProvidersTests` (`theStubsFileOpensNoConnection`, `everyStubCallMakesNoRequest`). Keep the network code in its own module, as `TranscribeAppleModel` holds Apple's model, so that `Summaries/` can stay free of network code.
- The `-showModelProviders` gate in `LaunchConfig` (test runs only) and `LanguageProviders.showsChoice`.
- The settings keys `languageProvider`, `localModelURL`, `localModelName`, `remoteModelURL` and `remoteModelName`, which become one ordered list per device.
- Check whether App Transport Security allows plain `http` to `127.0.0.1` without `NSAllowsLocalNetworking`. A new Info.plist key must also go into `release-mac.sh`'s allowlist.
