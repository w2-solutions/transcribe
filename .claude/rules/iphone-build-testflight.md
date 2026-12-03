---
paths:
  - "Apps/iPhone/**"
  - "scripts/testflight.sh"
  - "scripts/testflight-gate.sh"
  - ".github/workflows/testflight.yml"
---

# Building for the iPhone and releasing to TestFlight

How to build, install and launch on Liam's iPhone 15, and how TestFlight uploads work. Read this before installing on the phone or uploading a build, even when no file here has been touched. Split out of `CLAUDE.md` on 2026-11-30; it loads when a matching file is read or edited. The always-loaded rules, and the index of the other rule files, are in `CLAUDE.md`.

## Building and installing on the iPhone

The phone is "Liam's iPhone" (iPhone 15), device ID `00008120-000A40D12E000032`. It must be paired with this Mac. Check with `xcrun devicectl list devices`: it should say `available (paired)`.

Run from the repo root. `$DD` is any folder outside the repo for build output (a temp folder is fine).

1. **Fetch the models and generate the project.** The models ship inside the app but are not in git, and `Transcribe.xcodeproj` is not committed:
   `make models && xcodegen generate`
   `xcodegen generate` also copies `TranscribeKit/Package.resolved` into the generated project (`postGenCommand` in `project.yml`), so Xcode writes its Sparkle pin there and `TranscribeKit/Package.resolved` stays as committed.
   A Debug device build without the models only warns, and the app then cannot load them.
2. **Build for the device.** `project.yml` leaves the signing team empty on purpose, so pass it on the command line. Xcode then creates the signing profile itself. The Mac has two signing identities. Use team `53FBF5CS9U`; the app on the phone is signed with it. If the phone is new to the team, add `-allowProvisioningDeviceRegistration`. Choose one:
   - **With iCloud (the default, `TRANSCRIBE_SYNC=YES`):**
     `xcodebuild -project Transcribe.xcodeproj -scheme Transcribe -configuration Debug -destination 'id=00008120-000A40D12E000032' -derivedDataPath $DD DEVELOPMENT_TEAM=53FBF5CS9U -allowProvisioningUpdates build`
     This signs with `Apps/iPhone/Transcribe.entitlements` (container `iCloud.ai.w2solutions.transcribe`, CloudKit, push, Background Inference). It needs an Apple account for the team signed in to Xcode (Settings → Accounts), so Xcode can register the App ID `ai.w2solutions.transcribe` with iCloud, Push, Background Inference and the container. Check the result with `codesign -d --entitlements - $DD/Build/Products/Debug-iphoneos/Transcribe.app`: it must list the container and `com.apple.developer.background-tasks.continued-processing.inference`.
   - **Without iCloud:** the same command with `TRANSCRIBE_SYNC=NO` added. This signs with `Apps/iPhone/Transcribe.local.entitlements` (empty: no iCloud, no push, no Background Inference), which the wildcard team profile covers, and sets `TranscribeICloud` and `TranscribeBackgroundInference` = NO in Info.plist, so the app never opens CloudKit, sync reads "Not signed in to iCloud", and setup pauses soon after the user leaves the app. Use this while Xcode has no Apple account signed in.
3. **Install.** This replaces the app and keeps its recordings and voices:
   `xcrun devicectl device install app --device 00008120-000A40D12E000032 $DD/Build/Products/Debug-iphoneos/Transcribe.app`
4. **Launch** (the phone must be unlocked):
   `xcrun devicectl device process launch --device 00008120-000A40D12E000032 ai.w2solutions.transcribe`

To check the result without touching the phone:

- Still running (no crash on launch): `xcrun devicectl device info processes --device 00008120-000A40D12E000032 | grep Transcribe.app`
- Store files: `xcrun devicectl device info files --device 00008120-000A40D12E000032 --domain-type appDataContainer --domain-identifier ai.w2solutions.transcribe --subdirectory "Library/Application Support"`
  The library is `Transcribe/Library.store`. After the first launch of a V4 build there is also `Library.schema-v4` (a marker) and `Library.pre-v4-backup.store` (the copy taken before the upgrade). The V2 and V3 markers and backups from earlier upgrades are left as they are.

Rules:

- A plain launch uses the real engine and the real library in `Transcribe/`. The fake engine (`-useFakeEngine`) keeps its data apart in `Transcribe-Fake/`.
- A build with a newer store schema upgrades the library on first launch, and older builds cannot open it afterwards. Run the migration fixture test before installing such a build (for V5: `cd TranscribeKit && swift test --filter MigrationV5Tests`).
- Never delete the app from the phone to fix an install problem: that deletes the recordings and voices.

## Releasing the iPhone app to TestFlight

- The App Store Connect app is "W2 Transcribe" (Apple ID 6838568557, bundle id `ai.w2solutions.transcribe`, SKU `w2-transcribe-ios`). The internal tester group "W2 Team" gets every build automatically.
- `make testflight` (`scripts/testflight.sh`) archives Release and uploads. Since 2026-12-02 it builds a pack build by default (the speech models as Apple's asset pack, not in the app; `.claude/rules/iphone-models-pack.md`), in CI too; `TRANSCRIBE_MODELS=bundle` puts the models in the app. It signs in with the App Store Connect API key "Transcribe CI" (key id `93Y2L9PKNY`, file `~/.appstoreconnect/private_keys/AuthKey_93Y2L9PKNY.p8`), never the Apple account in Xcode, whose sign-in expires mid-upload. Never read, print or commit the key file.
- `BUILD_NUMBER` must be higher than the last upload of the same version (default: UTC date and time). An interrupted upload keeps its build number reserved; use the next one. Builds 1 (stuck) and 2 were used on 2026-11-24.
- CI: `.github/workflows/testflight.yml` uploads when a merge to `main` changes the iPhone version (the Transcribe target's `MARKETING_VERSION` in `project.yml`; `scripts/testflight-gate.sh` compares it with the commit before the push), and whenever it is run by hand (`gh workflow run testflight.yml --ref main`). Other merges, Mac-only version bumps included, upload nothing (decided 2026-11-25 at Liam's request). The Mac release scripts do not start it. It needs the repo secret `ASC_KEY_P8` and the variables `ASC_KEY_ID` and `ASC_ISSUER_ID` (all set on 2026-11-24).
- CI runs on a self-hosted runner on Liam's Mac (`liam-mac` in `~/actions-runner-transcribe` or, since 2026-12-03, `liam-mac-2` in `~/actions-runner-transcribe-2`, so TestFlight and a Mac release run side by side; label `transcribe-mac`, launch agents; the repo variable `TESTFLIGHT_RUNNER` names the label). GitHub's hosted Mac images had no Xcode 27 on 2026-11-24. The runner only works while that Mac is on, awake and logged in; a merge made while it is off waits in the queue. If a ship cannot wait, run `make testflight` from `main` instead.
- TestFlight builds use the Production CloudKit environment, like the Developer ID Mac build.
- A TestFlight update downloads the whole app again, models included (measured 2026-11-30 on the iPhone 15): updating 0.3.7 (116) to 0.3.7 (118), the same code and the same models, `appstored` received 697.7 MB. Counted per process from the phone's packet headers over USB (pymobiledevice3's `pcapd`; in its `io` field 16 is received and 1 is sent). One measurement, on mobile data; an App Store update is not measured (the app is not on the App Store). The CI upload of that build sent about 714 MB from the Mac.
- CI build numbers are the workflow run number plus 100, so the build on the phone names its upload run. `devicectl`'s `builtByDeveloper` is true for TestFlight builds too: it does not mean an install from Xcode.
- TestFlight builds carry no "What to Test" text: `scripts/testflight.sh` and `testflight.yml` set none. For a release that changes behaviour (0.3.4, audio sync), paste the first paragraph of `release-notes/mac/<version>.txt` by hand into App Store Connect → TestFlight → that build → What to Test.
