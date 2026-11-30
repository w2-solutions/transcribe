---
paths:
  - "Apps/iPhoneAssetDownloader/**"
  - "**/AssetPackModelsFetcher*"
  - "**/SpeechModelsFetcher*"
  - "scripts/models-pack.sh"
---

# iPhone speech models as an asset pack (prototype)

A prototype on the branch `iphone-models-asset-pack` (2026-11-30, at Liam's request): the iPhone's speech models as an Apple-hosted Background Assets pack instead of files in the app, so an app update does not download them again. Not released and not decided: by default every build still ships its models in the app, as `CLAUDE.md` says ("Models ship in the app"). Run against TestFlight on 2026-11-30 (see "Measured"): an update no longer downloads the models, but every launch then sets the models up again (about 25 to 30 s), so it is not ready to adopt. Read this before building, uploading or testing a pack build. The always-loaded rules, and the index of the other rule files, are in `CLAUDE.md`.

## Why

A TestFlight update downloads the whole app again, models included: 697.7 MB for an update with the same code and the same models (measured 2026-11-30, in `.claude/rules/iphone-build-testflight.md`). The models are 671 MB of that and change only with a FluidAudio bump. The Mac is not affected: its updates are Sparkle deltas.

## How it works

- **Two kinds of iPhone device build**, chosen by the build setting `TRANSCRIBE_MODELS` (`project.yml`):
  - `bundle` (the default, every build until someone asks otherwise): `BundledModels/` is copied into the app.
  - `pack`: `BundledModels` is left out (the app is about 27 MB) and Info.plist names the pack in `TranscribeModelsPack` (from `TRANSCRIBE_MODELS_PACK`). `scripts/testflight.sh` sets both when run with `TRANSCRIBE_MODELS=pack`; the TestFlight workflow has a `models` input for a run by hand (`-f models=pack`). A merge to `main` always builds `bundle`.
  - `scripts/check-models.sh` (the pre-build phase) fails a device build where the two settings disagree or the pack id is not the lock's; `check-models.sh --app PATH --pack` checks a built app (no models inside, the right id, the extension embedded), and `testflight.sh` runs it before uploading.
- **The pack id** is `SpeechModels-` plus the first 8 hex characters of a sha256 over every model file's path and sha256 in `scripts/models.lock` (`scripts/models-pack.sh id`; `SpeechModels-c523cdb2` for the lock of 2026-11-24). It changes exactly when a model file changes. A pack's versions are not tied to app builds (one version is live per context: internal TestFlight, external TestFlight, App Store), so the id, not the version, ties a build to its files: a build can only load the files it was built against. Never upload different model files under an existing id.
- **The pack** (`scripts/models-pack.sh build`, with Xcode's `ba-package`): one folder named like the id with the three model folders inside, as in `BundledModels/`; iOS only; download policy `essential` for `firstInstallation` only. So the system downloads it as part of installing the app and not for an update. 648 MB as an archive.
- **The app** (iPhone only):
  - `AssetPackModelsFetcher` (`Apps/iPhone/Sources/Models`) is the build's `SpeechModelsFetcher` when `TranscribeModelsPack` is set, never in the simulator, UI tests or fake-engine runs. When the pack is on the device it returns its folder (`AssetPackManager.url(for:)`) with no network. Otherwise it downloads the pack (`ensureLocalAvailability`) and reports progress: this covers an update from a build that had the models inside, a pack with new models, and an install whose download failed.
  - `FluidSpeechEngine` takes an optional fetcher. Its first prepare asks it for the models root before the first stage (`PrepareEvent.downloading`) and loads from there; until that has worked once in the process the status reads installed, or failed with the fetcher's message ("The speech models couldn't be downloaded. Check your internet connection and try again."; Try again fetches again). FluidAudio itself still never downloads anything (`FluidRuntime.lockDown()`).
  - Setup progress: while the models download the setup views read "Downloading speech models" and the download takes the first 80% of the bar (`SetupProgress.downloadShare`); the stages share the rest, so the bar never goes backwards. A process that downloads nothing keeps the whole bar for the stages.
  - The prepare log gains `modelsSource` ("fetched"), `fetchSeconds` and `fetchDownloaded`.
- **What Background Assets needs**, in every iPhone build (it does nothing in a `bundle` build): the Info.plist keys `BAAppGroupID` (`group.ai.w2solutions.transcribe`), `BAHasManagedAssetPacks` and `BAUsesAppleHosting`; that app group in `Transcribe.entitlements`; and the extension target `TranscribeAssetDownloader` (`ai.w2solutions.transcribe.AssetDownloader`, an ExtensionKit extension at the point `com.apple.background-asset-downloader-extension`, one empty `StoreDownloaderExtension`), embedded in `Transcribe.app/Extensions`, with the same app group. A `TRANSCRIBE_SYNC=NO` build signs both without the group. Keep the extension's `MARKETING_VERSION` equal to the Transcribe target's. Nothing in the app uses the app group's container (the rule against a file lock there still holds).
- The Mac app is unchanged: `PlatformServices.modelsFetcher()` is nil there.

## Rules

- No agent uploads a pack (`models-pack.sh upload`) or a pack build to TestFlight without Liam asking for that run: internal testers get both at once, and a pack build without its processed pack cannot transcribe.
- Upload the pack and wait until App Store Connect shows it ready for internal testing before uploading a build that names it.
- `models-pack.sh upload` signs in with the App Store Connect API key through Apple's `altool` only; no agent reads the key file.

## Testing

- `swift test` (all suites passed on 2026-11-30): `SetupProgress` (the download's line and share, the stages after it, a pause during it, no download), and `FluidEngineNoModelsTests` (a fetcher that fails, a fetched folder without models). Gated, with the real models: `FluidEngineTests` 11b prepares from a fetched root and transcribes (passed on the Mac, 14.8 s).
- Checked by hand on 2026-11-30: the simulator Debug build; the Mac Debug build (compiled without signing, not launched); a Release device build with `TRANSCRIBE_MODELS=pack` and no signing (27 MB, no `BundledModels`, the right `TranscribeModelsPack`, the extension in `Extensions/`); the three guard failures of `check-models.sh`; `models-pack.sh build` (648 MB, every path under `Contents/SpeechModels-c523cdb2/`).

## Measured on the iPhone 15 through TestFlight (2026-11-30, on mobile data)

Bytes counted per process from the phone's packet headers over USB (pymobiledevice3's `pcapd`), as for the 697.7 MB measurement.

- The pack: `models-pack.sh upload` took 4 minutes from start to `READY_FOR_TESTING` (version 1 of `SpeechModels-c523cdb2`), with no review for internal testing.
- 0.3.7 (118, models inside) to 0.3.7 (120, the first pack build): the App Store process (`appstored`) received 5.9 MB. Nothing downloaded the pack with the update, as `firstInstallation` says; once the app was opened, the system's `backgroundassets` process received 695 MB.
- 0.3.7 (120) to 0.3.7 (121), the same code and the same pack: `appstored` received 5.9 MB and `backgroundassets` 0.01 MB. The app found the pack on the phone in 0.16 s (`fetchDownloaded` false) and set up in 32.2 s, a usual cold setup after an update.
- Core ML loads all three models from the folder `AssetPackManager.url(for:)` returns.
- **The problem: a relaunch is not warm.** A second launch of build 120 set up in 28.5 s (Parakeet 26.0 s) where a build with the models inside takes 0.4 to 1.1 s; its plan expected every stage warm. So with the pack, every launch compiles Parakeet for the Neural Engine again. Not yet known why: the phone's log hides the folder's path, so whether it differs between launches is unconfirmed. The pack is not stored in the app group's container (that holds only Background Assets' own small files).
- Signing: automatic signing with the API key registered the extension's App ID and turned App Groups on for it, but assigned no group, and the archive failed ("doesn't match the entitlements file's value for the com.apple.security.application-groups entitlement"). The group was ticked by hand in the developer portal (Identifiers, `ai.w2solutions.transcribe.AssetDownloader`, App Groups, Edit); the next run signed and uploaded. Build 119 was used by the failed run.

After this test the phone, and every W2 Team tester who updated, is on pack build 121. To go back: upload a normal build (`models=bundle`) with a higher build number. The pack then stays on the phone (see "Open decisions").

## Next

1. Find out why a relaunch is cold: log the folder `url(for:)` returns in the prepare record, and try loading from a folder that stays the same between launches (a copy-on-write clone of the pack's folder in the app's own storage, made once per pack id). `CLAUDE.md`'s "do not rebuild" of the stable-copy route was about the cold setup after an install, which no folder avoids; this is about the launches in between.
2. The first launch after the download: the app was not running when the download ended on 2026-11-30, and no prepare was recorded until it was launched again. See whether setup carries on by itself when the app stays in front, and what happens when it does not.

## Not yet verified (as of 2026-11-30)

- With a first install (not an update): that the pack downloads as part of installing the app. Behaviour offline at the first launch; cellular rules for the pack (it downloaded over mobile data on 2026-11-30 without asking); App Review (the first App Store submission must include the pack).
- Why a relaunch is cold with the pack (see "Measured"), and that the first launch finishes setup by itself after its download.
- The setup card during a download: Liam saw it downloading on 2026-11-30, but its wording, bar and end were not checked, and no UI test covers it (the fake engine has no download).
- A `bundle` build with the three Background Assets keys and the extension on a real phone (a Debug install, a TestFlight build): expected to do nothing, not tried. Nor a `TRANSCRIBE_SYNC=NO` device build with the extension.
- Of the UI tests, only `SmokeTests` and `FirstRunFlowTests` were run with this branch (7 tests on an iOS 27 simulator, passed 2026-11-30): the app installs and launches with the extension inside, and the setup card behaves as before. The other iPhone UI tests and the Mac UI tests have not been rerun.

## Open decisions

- Whether to adopt it at all: it replaces "nothing is downloaded after install" for the iPhone, and a first launch without a network could no longer transcribe if the install-time download failed.
- `firstInstallation` only, or also `subsequentUpdate`: with both, the pack would come with the update that first needs it (no download inside the app), but only a measurement can say whether the system then downloads an unchanged pack again.
- Removing packs nobody needs: a pack with old models after a model change, and the pack left behind when a `bundle` build follows a pack build (the system never removes a pack while the app is installed). Nothing removes them yet.
- CI: building and uploading the pack in a workflow when `scripts/models.lock` changes, and refusing a pack build whose pack is not live.
- The wording of the download card and of the privacy lines, which say the models ship in the app.
