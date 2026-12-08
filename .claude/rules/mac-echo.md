---
paths:
  - "**/EchoCanceller*"
  - "**/EchoCleaning*"
---

# Mac audio echo

Removing the Mac's own sound from the microphone of a recording that captured the microphone and Mac audio (issues #33, #35, #36). Started 2026-12-02. The capture itself, the stems and source attribution are in `.claude/rules/mac-audio.md`; the always-loaded rules, and the index of the other rule files, are in `CLAUDE.md`.

## Status

- Built (2026-12-02, at Liam's request "put the fix in the app"): `EchoCanceller` (pure, `TranscribeCore/Capture/EchoCanceller.swift`), `EchoCleaning` (the recording's files, `TranscribeCore/Capture/EchoCleaning.swift`), the pipeline step that calls it, and the `keepStems` setting (see `mac-audio.md`, the stems bullet).
- In the app, with the real engine only: before a recording of the microphone and Mac audio is transcribed, its microphone stem is cleaned and its audio rebuilt (steps 1 and 3 below). Steps 2 and 4 are not built: speakers are still separated on the one audio file and attributed by `SourceAttribution`, and the Record setting is unchanged.
- Never run on a real call or on stems the app wrote. It is in 0.3.9 all the same: on 2026-12-02 Liam asked to ship it ("ship this") after being told that. The first real call on speakers is still the open check (issue #46); with `keepStems` on, that recording's original streams are kept.

## Why

- Both mode adds the two streams (`clamp(mic + system)`) and runs everything on the sum. Mac audio is a clean digital copy of the far side; the microphone holds the near side plus what the speakers leak into it. So the sum holds the far side twice (the echo of #35), and the app then guesses per speaker which stream a voice came from (`SourceAttribution`; #33 and #36 are that guess failing).
- The leak is a signal the app already holds exactly, so it can be subtracted instead of guessed at.

## Direction (proposed 2026-12-02; Liam heard the result and asked for it to be built; the product rule below is not decided)

1. Subtract the echo from the microphone stem after the recording stops, with Mac audio as the reference (`EchoCanceller`).
2. Analyse each stream on its own: speakers found in Mac audio are far side, speakers in the cleaned microphone are near side, with no share or threshold. A check per speaker turn drops microphone speech that lines up with Mac audio (what the canceller left behind).
3. Build the listening file from Mac audio plus the cleaned microphone.
4. Always capture both streams and store a recording whose Mac audio stayed silent as a plain microphone recording, so there is no source to choose. Half done on 2026-12-02 (Liam: "shouldn't the default record be auto set and pick up all audio?", then "just merge to develop"): Microphone and Mac audio is the default on a Mac whose user never chose, and the shortcut and the menu bar follow the setting (see "Recording everything by default"). The three-way setting is still there, and a recording whose Mac audio stayed silent is still stored as a recording of both.

Step 2 is not built; step 4 is half built.

## Recording everything by default (2026-12-02, first in 0.4.0)

- `AppSettings.defaultRecordingSource` is `.both`. The key is written only when the user chooses, so every Mac whose user never chose changes with the update, and a stored choice of Microphone is kept. Where Mac audio cannot be recorded (the iPhone, a Mac without it) the effective source is still the microphone.
- So a Mac that never recorded Mac audio meets the explainer at its next recording, then macOS's own prompt. The explainer has a third button, Microphone Only: it records the microphone and makes Microphone that Mac's setting (the explainer stays unseen). Its text now starts by saying that both are recorded.
- The shortcut and the menu bar's New Recording record the setting (they recorded the microphone only before, whatever the setting). From the merge with the redesign (2026-12-02) every start goes through `MacRecordingStarter` over `RecordStartPlan`, which replaced `RecordingStartPlan`: with Transcribe in front the explainer shows first; from another app, where they never open a window, the recording is the microphone alone until the explainer has been answered, the HUD says "Recording the microphone" / "Open Transcribe once to add Mac audio.", and the sidebar then shows "Mac audio needs a one-time OK".
- A recording of both with a silent Mac goes through the same pipeline: attribution finds the stream silent and makes everyone `mic`, and the echo step finds nothing to remove.
- UI tests that name no source still record the microphone (`Composition`: `TRANSCRIBE_SOURCE` or, without it, the microphone), so the flows that are not about Mac audio are unchanged.
- The Settings footnote no longer tells people to use headphones ("Mac audio is the sound of calls and other apps on this Mac. Choose Microphone to leave it out. Let people know you're recording."); the recording window's headphones hint is unchanged. macOS's permission text (`NSAudioCaptureUsageDescription`) no longer says "when you choose Mac audio".
- Tests: `RecordingSourceUITests` (the default, a kept choice, the plan, the wording). Not run: any Mac UI test, and nobody has seen the explainer's third button or the new notice on screen.

## In the pipeline

- `ProcessingCoordinator.runPipeline` calls `cleanEcho` before step 1 when `cancelsEcho` is on, the recording's sources are both, and it has no transcript checkpoint yet. `EchoCleaning.run(audio:)`, off the actor: with both stems beside a `.wav` and no cleaned stem yet, it cleans the microphone stem against the Mac audio stem into `Stems/<id>.mic.clean.part.wav`; when nothing was subtracted (headphones, a silent Mac) it deletes that and changes nothing; otherwise it writes clamp(Mac audio + cleaned microphone) at the audio's own length to `Stems/<id>.mic.mix.part.wav`, replaces `<id>.wav` with it, then moves the cleaned stem to `Stems/<id>.mic.clean.wav`. The audio is replaced first and the cleaned stem is the done marker, so an interrupted run is repeated from the stems (which are never changed) to the same audio.
- So transcription, speaker separation, playback, clips, the synced copy and the voiced gate of `SourceAttribution` all read audio that holds the far side once. A speaker attributed `mic` is embedded from the cleaned stem when it exists (`SourcePlan.embeddingURL`); `system` and `mixed` as before.
- A failure is logged and the recording is processed as captured. One notice line per recording: "job <id>: echo cleaned|nothing to remove: blocks= active= own= borrowed= delayMs= echoDB= removedDB= seconds=" (numbers only), or "no stems", "already cleaned", "failed (<error type>)":
  `log show --last 1h --predicate 'subsystem == "ai.w2solutions.transcribe" AND category == "pipeline" AND eventMessage CONTAINS "echo"'`
- `cancelsEcho` is an init argument of `ProcessingCoordinator`, off by default. `AppEnvironment` turns it on for the real engine only (not `-useFakeEngine`, not `-uiTesting`), unless the user default `echoCancel` is off (`--args -echoCancel NO`, to compare on a real call). Why off for the fake engine: its scripted stems put the `mixed` voice on both streams at the same instant, which is exactly an echo, so the canceller would remove it from the microphone and the fake flows' "heard on both" speaker would become `system`.
- The waveform peaks are the capture's (made from the sum with the echo); they are not made again.
- The cleaned stem and the two scratch files are stems like the others (`CaptureStems.all`, `suffixes`): deleted when the recording is ready (kept with `keepStems`), with the recording, and by the sweep.
- A file is cleaned in stretches of 5 minutes with 20 s either side (the reach of a block's neighbours plus one block, in whole hops), so memory stays bounded (about 110 MB) and the result is the one a single pass gives.

## The canceller

- Offline, in blocks of 4 s every 2 s, at the stems' 16 kHz. Per block: the delay is the median of nearby blocks' correlation peaks (searched up to 0.75 s, so a late wireless speaker is found); a least squares filter of 128 ms (2,048 taps, starting 20 ms before the delay) is solved from the block's own correlations (Levinson recursion, through the frequency domain); overlapping blocks are cross-faded.
- A block's own filter is used only when the echo it predicts is at least 0.10 of the microphone's energy there (`minEchoShare`). Otherwise it borrows the nearest trusted block's filter within 15 s, if that lowers the block's energy. Otherwise nothing is subtracted.
- A block says where the echo is only when the microphone follows Mac audio with a correlation of 0.10 or more (`minPeakCorrelation`). With no such block within 15 s nothing is subtracted, so on headphones, and where Mac audio is silent, the microphone comes back bit for bit.
- It is plain subtraction, not Apple's voice processing: the near side's sound is not changed, which is why the "no voice processing" decision in `mac-audio.md` still holds.
- Every constant is in `EchoCancellerPolicy`: starting values from the one test below.
- The array form holds everything in memory; `clean(microphoneWAV:referenceWAV:to:)` works through two stem files in stretches, and `mix` writes the listening file.

## Measured (2026-12-02, one test)

A MacBook (Mac17,8), built-in speakers at volume 69 and built-in microphone, no call app. A synthetic far side (two `say` voices) played with `afplay`; the microphone recorded with AVAudioEngine; the played file was the reference, not the tap. Liam stayed quiet, then talked over it, then talked alone.

- The echo reached the microphone at −28.8 dBFS: 10 dB below the Mac's own copy, and about 8 dB louder than Liam's voice at the microphone.
- Subtraction removed 21.0 dB where the Mac was speaking (the Swift canceller; 20.8 dB in the Python prototype), leaving the echo 31 dB below the Mac's copy and 5.5 dB above the room's noise (−55.1 dBFS). Liam listened to the before and after mixes and heard no echo in the after.
- Filter length: 64 ms removed 14 dB, 128 ms 21 dB, 256 ms no more.
- The path: delay constant to 0.001 ms over 30 s (one clock for speakers and microphone in this test), gain moving about ±0.4 dB.
- Talk-over with the answer known (his voice from the solo part added onto the echo-only part): the error his voice caused in the estimate was 16 dB below his voice.
- Trust signals per block: with echo, correlation 0.16 or more and echo share 0.16 or more (the echo 15 dB quieter under his voice); with no echo, 0.05 and 0.04 or less.
- What is left is faint, intelligible speech. In 100 ms frames it cannot be told from his talk-over speech (a line at −15 dB keeps 11% of echo frames and drops 2% of his speech; at −12 dB, 5% and 14%); averaged over a turn the two are 13 dB apart. So the check in step 2 must work per turn, not per frame.
- `ffmpeg`'s avfoundation input dropped about 11% of the microphone's audio on this Mac (3.55 s captured of 4 s): never use it to record a test.

## First real call, and WebRTC AEC3 compared (2026-12-08)

- The first real call on speakers (0.6.2, Teams, built-in speakers, 34 min, recording 7A6863CC): Liam heard the far side echo on playback. The step ran: "echo cleaned: … own=659 borrowed=52 delayMs=57.9 echoDB=-21.2 removedDB=11.1". The echo reached the microphone at −21.2 dBFS, 7.6 dB louder than the 2026-12-02 test; at volume 38 the same speakers reach it at −48.5, so the gain was most likely Teams raising the microphone's input level (#35). The saved audio still holds a copy of the far side whose delay creeps from about 50 to 58 ms over the call (the tap and the microphone on two clocks; cepstral peaks per minute). The stems were gone (`keepStems` off).
- A rebuilt call on the same Mac (the far side of that meeting played with `afplay` at output volume 80, input volume 75, recorded with AVAudioEngine; the played file 55 ms ahead as the reference; 30 s of Liam's own voice from the meeting added on top to test talk-over): the echo at −20.5 dBFS, as in the call; `EchoCanceller` reported delay 55.1 ms, echoDB −20.3, removedDB 8.9.
  - `EchoCanceller`: the echo with the far side alone −41.8 dBFS (21 dB removed, 17 dB above the room's −58.6), the near side kept (−0.3 dB, no 100 ms frame cut by more than 6 dB). The leftover is what Liam heard.
  - WebRTC AEC3 (`webrtc-audio-processing` 2.1 from freedesktop, BSD, echo canceller only, 10 ms frames, built from source in a scratch folder): the far side alone −65.2 dBFS (under the room's noise), converged within the first 5 s; its output runs 127 samples (8 ms) late. During 30 s of talk-over it turns the near side down: median −13 dB per 100 ms frame (the voice as known, high-passed at 80 to 150 Hz like AEC3's own filter, so the bass it always removes is not counted), 65% of frames cut by 6 dB or more, 55% by 10 dB or more, 38% by 20 dB or more; `EchoCanceller` cut none by 3 dB. (A first count that day said −5.9 dB and 14%: that script halved every dB value.) The test is the hard case: the echo at the microphone as loud as the voice (−20.5 against −23.8 dBFS).
  - `EchoCanceller` then AEC3 is no better at talk-over than AEC3 alone.
  - Apple's voice processing (AVAudioEngine `setVoiceProcessingEnabled(true)`, its gain control off, other-audio ducking at its minimum), the far side alone, same volumes: the echo left −55.2 dBFS, its noise floor −80.5 (it also removes the room's noise). Its 9 input channels all carry the same processed audio. Starting it stopped a plain AVAudioEngine capture of the microphone in another process after 0.3 s, so the raw microphone cannot be kept beside it. Not measured: talk-over (it runs live, so a person must speak), whether it turned the speakers down, and how it behaves with Teams' own voice processing running.
- Not decided: which canceller the app uses, and what to do about AEC3 turning the near side down during talk-over.

## Testing

- `EchoCancellerTests` (Core, synthetic signals only): the solver; an echo alone, a late one (0.3 s), one past the search (left alone), a 6 dB step in microphone gain; the near side alone bit for bit, a silent Mac, headphones (nothing subtracted), talk-over with the answer known, a block that borrows; short recordings, the tail, a microphone longer than the reference; file to file.
- `EchoCleaningTests` (Core, synthetic signals): a file cleaned in stretches against one pass (the same samples and counts), a reference shorter than the microphone, the mix; a recording on speakers (the echo down, the length kept, the stems unchanged, a second run doing nothing), on headphones and without both stems (bytes unchanged), an interrupted run repeated to the same audio, the stem folder's names.
- `MixedRecordingStoreTests` (through the coordinator with the fake engine and the canceller turned on by hand): `aCallOnSpeakersHasItsEchoTakenOutBeforeItIsProcessed`, `withTheCancellerOffTheAudioIsLeftAsCaptured`, `aCallOnHeadphonesIsProcessedAsCaptured`, `theCleanedStemAndScratchFilesGoLikeTheOthers`. The echo there is two delayed copies of the fake voices, which are periodic tones.
- By a person, on real stems: `TRANSCRIBE_ECHO_MIC=<mic.wav> TRANSCRIBE_ECHO_REFERENCE=<system.wav> swift test --filter realStems` writes `<mic>.cleaned.wav` beside the microphone file and prints the report.
- `MixedRecordingStoreTests.keptStemsOutliveProcessingButNotTheirRecording` (the `keepStems` setting).

## Not yet verified

- A real call: every number is from a synthetic far side with no call app. Not Teams moving the microphone's gain (#35), not a real far side through the tap, not the tap as the reference.
- Stems from the app: the two streams run on two clocks and `StreamAligner` moves them in steps of up to 20 ms, so the delay moves within a recording. The canceller measures the delay again every block, but this has only run on a recording with one clock.
- Any other Mac, room, volume, external or wireless speakers. Liam's and Tom's Macs are the same model.
- Whether the tap's level follows the output volume (then the reference shrinks with the echo, which is fine, but untested), and a muted output (the tap is silent, so the far side is lost whatever the canceller does; `mac-audio.md`).
- Apple's voice processing was not compared.
- Speed and memory on an hour-long recording (97 s took 1.6 s in a Debug build). The step has no progress of its own: the job shows no movement until transcription starts.
- The pipeline step with the real engine: no real-engine recording has gone through it, in any build.
- Whether separation and attribution do better or worse on the cleaned audio. What the canceller leaves is faint speech 20 dB down; the separator may still hear it as a quiet extra voice.
- The `keepStems` setting in the running app, and whether `defaults write` reaches the sandboxed app's defaults (`--args -keepStems YES` is the fallback).

## Open decisions

- Decided 2026-12-02: Mac audio is recorded by default (see "Recording everything by default"). Still open: replacing the three-way Record setting with one "Microphone only" opt-out, and storing a recording whose Mac audio stayed silent as a plain microphone recording.
- Whether `keepStems` should be honoured in Release builds as it is now (it is how a real call on the released app can be studied), or in DEBUG only.
- What to do with what the canceller leaves on the listening file, if a real call shows it is audible: a light suppressor on that file only.
- One aggregate device for the microphone and the tap, so the canceller sees one clock.
- Which microphone to record when a call app uses another one (#36).
