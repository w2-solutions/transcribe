---
paths:
  - "Apps/iPhoneAssetDownloader/**"
  - "**/AssetPackModelsFetcher*"
  - "**/SpeechModelsFetcher*"
  - "scripts/models-pack.sh"
---

# iPhone speech models as an asset pack

The iPhone's speech models as an Apple-hosted Background Assets pack instead of files in the app, so an app update does not download them again. Built as a prototype on 2026-11-30 at Liam's request. **Adopted on 2026-12-02** (Liam: "i want to adopt the efficient build", "for every user always"): every shipped iPhone build is a pack build. `scripts/testflight.sh` and the TestFlight workflow default to `pack`, for a merge to `main` and for a run by hand; `bundle` (the models in the app) stays as the fallback and for Debug device builds. Run against TestFlight on 2026-11-30 (see "Measured"): an update no longer downloads the models (5.9 MB instead of 697.7 MB), and with the models loaded from a stable folder (build 122) a relaunch is warm again (0.3 s). The setup after an update is as long as ever (about 27 s). It was adopted with the points under "Not yet verified" still open, the first install above all. Read this before building, uploading or testing an iPhone build. The always-loaded rules, and the index of the other rule files, are in `CLAUDE.md`.

## Why

A TestFlight update downloads the whole app again, models included: 697.7 MB for an update with the same code and the same models (measured 2026-11-30, in `.claude/rules/iphone-build-testflight.md`). The models are 671 MB of that and change only with a FluidAudio bump. The Mac is not affected: its updates are Sparkle deltas.

## How it works

- **Two kinds of iPhone device build**, chosen by the build setting `TRANSCRIBE_MODELS` (`project.yml`):
  - `bundle` (the build setting's default in `project.yml`, so every Debug device build; for TestFlight only when asked for, `-f models=bundle` or `TRANSCRIBE_MODELS=bundle make testflight`): `BundledModels/` is copied into the app.
  - `pack`: `BundledModels` is left out (the app is about 27 MB) and Info.plist names the pack in `TranscribeModelsPack` (from `TRANSCRIBE_MODELS_PACK`). `scripts/testflight.sh` sets both, and `pack` is its default (2026-12-02); the TestFlight workflow's `models` input defaults to `pack` too, and a merge to `main` builds `pack`.
  - **The live-pack guard** (2026-12-02): `scripts/models-pack.live` holds the id of the pack that was uploaded and seen ready in App Store Connect. `models-pack.sh check-live` fails while the id of `scripts/models.lock` is another one, and `testflight.sh` runs it before archiving a pack build. So after a model change no build can name a pack that is not there yet. Nothing asks Apple: a person changes the file after the new pack shows as ready. It records internal TestFlight only; the pack is not uploaded for external testers or the App Store.
  - `scripts/check-models.sh` (the pre-build phase) fails a device build where the two settings disagree or the pack id is not the lock's; `check-models.sh --app PATH --pack` checks a built app (no models inside, the right id, the extension embedded), and `testflight.sh` runs it before uploading.
- **The pack id** is `SpeechModels-` plus the first 8 hex characters of a sha256 over every model file's path and sha256 in `scripts/models.lock` (`scripts/models-pack.sh id`; `SpeechModels-c523cdb2` for the lock of 2026-11-24). It changes exactly when a model file changes. A pack's versions are not tied to app builds (one version is live per context: internal TestFlight, external TestFlight, App Store), so the id, not the version, ties a build to its files: a build can only load the files it was built against. Never upload different model files under an existing id.
- **The pack** (`scripts/models-pack.sh build`, with Xcode's `ba-package`): one folder named like the id with the three model folders inside, as in `BundledModels/`; iOS only; download policy `essential` for `firstInstallation` only. So the system downloads it as part of installing the app and not for an update. 648 MB as an archive.
- **The app** (iPhone only):
  - `AssetPackModelsFetcher` (`Apps/iPhone/Sources/Models`) is the build's `SpeechModelsFetcher` when `TranscribeModelsPack` is set, never in the simulator, UI tests or fake-engine runs. It never hands the engine the pack's own folder (`AssetPackManager.url(for:)`): loaded from there, Parakeet was compiled again at every launch. It returns the stable folder `Library/Caches/SpeechModels/<pack id>` (`StableModelsFolder`, in `TranscribeFluid`). When that folder is complete, it is returned without touching Background Assets (0.02 s). Otherwise, when the pack is on the device, its folder is cloned there first (`FileManager.copyItem`, copy-on-write on APFS: 0.18 s for 671 MB and no second copy on disk; every other folder in `SpeechModels/` is removed). Otherwise it downloads the pack (`ensureLocalAvailability`), reports progress, then clones: this covers an update from a build that had the models inside, a pack with new models, and an install whose download failed. If the clone fails the models load from the pack's folder (slow at every launch). The caches folder is not backed up, and if the system clears it the next launch clones again.
  - `FluidSpeechEngine` takes an optional fetcher. Its first prepare asks it for the models root before the first stage (`PrepareEvent.downloading`) and loads from there; until that has worked once in the process the status reads installed, or failed with the fetcher's message ("The speech models couldn't be downloaded. Check your internet connection and try again."; Try again fetches again). FluidAudio itself still never downloads anything (`FluidRuntime.lockDown()`).
  - Setup progress: while the models download the setup views read "Downloading speech models" and the download takes the first 80% of the bar (`SetupProgress.downloadShare`); the stages share the rest, so the bar never goes backwards. A process that downloads nothing keeps the whole bar for the stages.
  - The prepare log gains `modelsSource` ("fetched"), `fetchSeconds`, `fetchDownloaded` and `modelsRoot` (the folder the models were loaded from).
- **What Background Assets needs**, in every iPhone build (it does nothing in a `bundle` build): the Info.plist keys `BAAppGroupID` (`group.ai.w2solutions.transcribe`), `BAHasManagedAssetPacks` and `BAUsesAppleHosting`; that app group in `Transcribe.entitlements`; and the extension target `TranscribeAssetDownloader` (`ai.w2solutions.transcribe.AssetDownloader`, an ExtensionKit extension at the point `com.apple.background-asset-downloader-extension`, one empty `StoreDownloaderExtension`), embedded in `Transcribe.app/Extensions`, with the same app group. A `TRANSCRIBE_SYNC=NO` build signs both without the group. Keep the extension's `MARKETING_VERSION` equal to the Transcribe target's. Nothing in the app uses the app group's container (the rule against a file lock there still holds).
- The Mac app is unchanged: `PlatformServices.modelsFetcher()` is nil there.

## Rules

- No agent uploads a pack (`models-pack.sh upload`) without Liam asking for that run: internal testers get it at once. Pack builds of the app are the normal TestFlight upload since 2026-12-02 and need no separate ask.
- After a model change (`scripts/models.lock`): build and upload the new pack, wait until App Store Connect shows it ready, then put its id in `scripts/models-pack.live`. Only then can a build be uploaded. Never edit that file to get past the guard.
- Upload the pack and wait until App Store Connect shows it ready for internal testing before uploading a build that names it.
- `models-pack.sh upload` signs in with the App Store Connect API key through Apple's `altool` only; no agent reads the key file.

## Testing

- `swift test` (all suites passed on 2026-11-30): `SetupProgress` (the download's line and share, the stages after it, a pause during it, no download), `FluidEngineNoModelsTests` (a fetcher that fails, a fetched folder without models), and `StableModelsFolderTests` (adopting, an incomplete source, an interrupted copy, another id's folder removed). Gated, with the real models: `FluidEngineTests` 11b prepares from a fetched root and transcribes (passed on the Mac, 14.8 s).
- Checked by hand on 2026-11-30: the simulator Debug build; the Mac Debug build (compiled without signing, not launched); a Release device build with `TRANSCRIBE_MODELS=pack` and no signing (27 MB, no `BundledModels`, the right `TranscribeModelsPack`, the extension in `Extensions/`); the three guard failures of `check-models.sh`; `models-pack.sh build` (648 MB, every path under `Contents/SpeechModels-c523cdb2/`).

## Measured on the iPhone 15 through TestFlight (2026-11-30, on mobile data)

Bytes counted per process from the phone's packet headers over USB (pymobiledevice3's `pcapd`), as for the 697.7 MB measurement.

- The pack: `models-pack.sh upload` took 4 minutes from start to `READY_FOR_TESTING` (version 1 of `SpeechModels-c523cdb2`), with no review for internal testing.
- 0.3.7 (118, models inside) to 0.3.7 (120, the first pack build): the App Store process (`appstored`) received 5.9 MB. Nothing downloaded the pack with the update, as `firstInstallation` says; once the app was opened, the system's `backgroundassets` process received 695 MB.
- 0.3.7 (120) to 0.3.7 (121), the same code and the same pack: `appstored` received 5.9 MB and `backgroundassets` 0.01 MB. The app found the pack on the phone in 0.16 s (`fetchDownloaded` false) and set up in 32.2 s, a usual cold setup after an update.
- Core ML loads all three models from the folder `AssetPackManager.url(for:)` returns.
- **Loaded from the pack's own folder, a relaunch is not warm** (builds 120 and 121). A second launch of build 120 set up in 28.5 s (Parakeet 26.0 s) where a build with the models inside takes 0.4 to 1.1 s; its plan expected every stage warm. So from that folder every launch compiles Parakeet for the Neural Engine again. Why was not established (the phone's log hides the folder's path). The pack is not stored in the app group's container (that holds only Background Assets' own small files).
- **Loaded from the stable folder, a relaunch is warm** (build 122, `StableModelsFolder`). 0.3.7 (121) to (122): the first launch found the pack, cloned it in 0.18 s and set up in 27.1 s (Parakeet 22.6 s), the usual cold setup after an update. The second launch set up in 0.34 s (Parakeet 0.16 s, fetch 0.02 s) and the third in 0.29 s, both from `…/Library/Caches/SpeechModels/SpeechModels-c523cdb2`. So the compiled model is kept between launches when the files stay at one path in the app's own container, and a pack build then behaves like a bundle build: cold once per install or update, warm in between. After a restart of the phone the first launch set up in 1.06 s (Parakeet 0.72 s), still warm: the compiled model survives a restart. A launch 20 minutes later took 0.93 s. Not tried: a relaunch days later.
- Signing: automatic signing with the API key registered the extension's App ID and turned App Groups on for it, but assigned no group, and the archive failed ("doesn't match the entitlements file's value for the com.apple.security.application-groups entitlement"). The group was ticked by hand in the developer portal (Identifiers, `ai.w2solutions.transcribe.AssetDownloader`, App Groups, Edit); the next run signed and uploaded. Build 119 was used by the failed run.

After this test the phone, and every W2 Team tester who updated, was on pack build 122. 0.3.9 followed as a pack build (124, run by hand on 2026-12-02 after the merge's own `bundle` upload, build 123, was cancelled during its upload step). Build 124 was built before the wording change below, so its Speech models screen still says "Nothing is downloaded".

## Next

1. The first launch after the download: the app was not running when the download ended on 2026-11-30, and no prepare was recorded until it was launched again. See whether setup carries on by itself when the app stays in front, and what happens when it does not.
2. A first install (not an update) from TestFlight on a phone that never had the app, to see the pack arrive with the install.
3. What the clone costs on disk once the system removes or replaces the pack: the clone shares the pack's blocks only while both exist, so an old id's clone must go (it does, in `adopt`) and a removed pack leaves the clone as the only copy.

Done on 2026-11-30: the cold relaunch (item 1 of the earlier list) is fixed by the stable folder. The "do not rebuild" of a stable copy in `.claude/rules/model-setup.md` was about the cold setup after an install, which no folder avoids; this was about the launches in between.

## Not yet verified (as of 2026-11-30)

- With a first install (not an update): that the pack downloads as part of installing the app. Behaviour offline at the first launch; cellular rules for the pack (it downloaded over mobile data on 2026-11-30 without asking); App Review (the first App Store submission must include the pack).
- That the first launch finishes setup by itself after its download. Why a load from the pack's own folder is cold at every launch (worked around, not explained). What happens when iOS clears the caches folder (expected: one more clone, then a cold setup).
- The setup card during a download: Liam saw it downloading on 2026-11-30, but its wording, bar and end were not checked, and no UI test covers it (the fake engine has no download).
- A `bundle` build with the three Background Assets keys and the extension on a real phone (a Debug install, a TestFlight build): not tried. Nor a `TRANSCRIBE_SYNC=NO` device build with the extension. **Check this before the next `bundle` build goes to TestFlight from `main`:** a pack is offered to the app, not to one build, and `SpeechModels-c523cdb2` is live for internal testing with the policy "essential at first installation". So a first install of a `bundle` build may download the 648 MB pack as well as its 700 MB app, for nothing. If it does, make the three keys (and the embedded extension) depend on `TRANSCRIBE_MODELS`, or take the pack down.
- Of the UI tests, only `SmokeTests` and `FirstRunFlowTests` were run with this branch (7 tests on an iOS 27 simulator, passed 2026-11-30): the app installs and launches with the extension inside, and the setup card behaves as before. The other iPhone UI tests and the Mac UI tests have not been rerun.

## Open decisions

- Decided 2026-12-02: adopted for every shipped iPhone build (see the top). It replaces "nothing is downloaded after install" for the iPhone. Still true and accepted with it: a first launch without a network cannot transcribe if the install-time download failed.
- `firstInstallation` only, or also `subsequentUpdate`: with both, the pack would come with the update that first needs it (no download inside the app), but only a measurement can say whether the system then downloads an unchanged pack again.
- Removing packs nobody needs: a pack with old models after a model change, and the pack left behind when a `bundle` build follows a pack build (the system never removes a pack while the app is installed). Nothing removes them yet.
- CI: building and uploading the pack in a workflow when `scripts/models.lock` changes. Refusing a pack build whose pack is not live is done by hand-kept record (`scripts/models-pack.live`); asking App Store Connect instead is open.
- Uploading the pack for external TestFlight testers and for the App Store before the app goes to either (the first App Store submission must include it).
- Done 2026-12-02: the Speech models screen of a pack build says the models download once from Apple (`DeviceCopy.modelsIntro` with `modelsDownloaded`, set from the build's fetcher; `DeviceCopyTests`). No other line in the app said the models ship in it. The download card's wording is still unchecked.
