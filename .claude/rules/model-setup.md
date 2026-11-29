---
paths:
  - "**/FluidSpeechEngine*"
  - "**/Prepare*"
  - "**/ModelManager*"
  - "**/SetupStatus*"
  - "**/SetupProgress*"
  - "**/BackgroundTask*"
  - "**/BackgroundInference*"
  - "**/NemotronSeparation*"
  - "**/FluidRuntime*"
  - "Apps/iPhone/Sources/Background/**"
  - "Apps/iPhone/*.entitlements"
---

# Model setup after install or update

How the bundled speech models are prepared after each install or update, in front and in the background, and the setup progress UI. That the models ship in the app is in `CLAUDE.md`. Split out of `CLAUDE.md` on 2026-11-30; it loads when a matching file is read or edited. The always-loaded rules, and the index of the other rule files, are in `CLAUDE.md`.

## Decisions

- **Setup after install or update** (decided 2026-11-25, measured on the iPhone 15 with Debug builds installed over the top with devicectl).
  - iOS drops the compiled Neural Engine models on every install or update, wherever the model files live: a byte-identical copy in an App Group folder (same absolute path and inode) was still fully cold after an install over the top (76.0 s, 76.6 s), and a copy in Application Support moved with the data container. Apple DTS conceded this (developer forum thread 853157); another developer measured the same with TestFlight updates (LocalFlow PR 30). The stable-copy and App Group routes were built, measured and removed: do not rebuild them. An unused App Group `group.ai.w2solutions.transcribe` is left in the developer portal from that experiment.
  - Never hold a file lock (`flock`) in a shared (App Group) container: iOS kills an app that is suspended holding one (0xdead10cc).
  - Stage order (Liam, 2026-11-25): diarizer (community-1), nemotron (CPU), asr (Parakeet), warmup. `PrepareStage.allCases` is the order everywhere (engine, `PreparePlan`, fake engine, setup steps). Short steps first because iOS gives about 27 s after the user leaves and Parakeet's compile used all of it, so the steps after it waited for the return. The warm-up needs the loaded Parakeet, so it follows asr. The engine becomes ready once, when every stage is done: no staged readiness.
  - Background (rules in `FluidSpeechEngine`'s type doc): a prepare starts only in front and holds a short background task (`BackgroundTaskBridge.beginShortTask`) while it runs, begun again on each return. A Neural Engine stage starts in the background only with Background Inference and while that task is held; without Background Inference a Neural Engine stage that touched the background is dropped and setup pauses. The CPU stage (Nemotron) needs no Background Inference: in the background it starts while the short task is held, and is kept whenever it returns. A pause is never a failure; setup finishes on the next return, warm for every stage whose compile finished. Measured with Background Inference, leaving 5 s into a cold setup (old order, phone locked): Parakeet's compile carried on in the background (33.2 s against 18.8 s in front), ended about 1 s after the allowance ran out (27 s after leaving) and was kept; the next stage was not started (`startRefused`); on return the rest took 3.9 s.
  - Background Inference entitlement (`com.apple.developer.background-tasks.continued-processing.inference`) is in `Apps/iPhone/Transcribe.entitlements`, and the App ID `ai.w2solutions.transcribe` has the Background Inference capability (ticked by Liam on 2026-11-25). iOS has no runtime check for it, so the build setting `TRANSCRIBE_BACKGROUND_INFERENCE` (set to `$(TRANSCRIBE_SYNC)`, so it follows the entitlements file the build picks) is mirrored into Info.plist as `TranscribeBackgroundInference`; `TRANSCRIBE_SYNC=NO` builds have neither. `BackgroundInferenceConfigTests` pins the pairing. Never in the simulator or on the Mac. DEBUG launch arguments for device measurements: `-assumeNoBackgroundInference`, `-startStagesInBackground`.
  - Prepare log: every real-engine prepare appends one JSON line (per-stage seconds and verdicts, background facts, outcome, install stamp, OS build, hardware model, `nemotronUnits`) to `prepare-log.jsonl` next to `Library.store` (`AppPaths.prepareLogURL`; last 200 lines, left out of backups), and logs a summary at notice level (subsystem `ai.w2solutions.transcribe`, category `ModelPrep`). From the phone: `xcrun devicectl device copy from --device 00008120-000A40D12E000032 --domain-type appDataContainer --domain-identifier ai.w2solutions.transcribe --source "Library/Application Support/Transcribe/prepare-log.jsonl" --destination prepare-log.jsonl`. Lines with `"nemotronUnits":"cpuAndNeuralEngine"` come from the earlier Neural Engine builds (2026-11-25) and are never used for Nemotron's estimate.
  - Setup progress UI: the engine sends a `PreparePlan` and per-stage `PrepareEvent`s; `ModelManager.setup` (`SetupProgress`) turns them into a bar that never goes backwards and the running step's title (voice recognition, speaker separation, transcription; no "Step n of 3": the two short steps end before the card shows), shown by `SetupStatusView` on the Library card (only a cold setup, after 1.5 s), the Speech models screen and a waiting recording's panel ("Setup in progress"). A stage counts as done once a later one starts, so a Nemotron that fails to load (the community-1 fallback) does not hold the step or the bar. Expected seconds come from `PrepareEstimates`: this device's measured cold stages from the prepare log, else built-in numbers (iPhone 15 measured; Mac from the M4 Max gated tests, rounded up). A time left shows only from this device's numbers; otherwise "This can take a little while.", and only while at least a quarter of the expected work is still to come.

## Not yet verified (as of 2026-11-25 unless a bullet gives its own date)

- Speaker separation with Nemotron 3 on the CPU on the iPhone: its time on a real recording, its battery cost, and whether its speaker labels match the Neural Engine's on real speech. (On an M4 Max it separates 22.7 s of audio in about 0.45 s.)
- The app's own setup on a Mac. A cold prepare on an M4 Max in the gated tests (fresh model path) took diarizer 0.66 s, Nemotron 0.51 s, Parakeet 13.4 s; slower Macs are unmeasured.
- Setup in TestFlight and Production builds: every setup measurement so far is from Debug builds installed over the top with devicectl.
