---
paths:
  - "**/AlwaysOn/**"
  - "**/*AlwaysOn*"
  - "**/SegmentCodec*"
  - "**/SegmentCompressor*"
  - "**/ALACSegmentCodec*"
  - "**/BufferRetention*"
  - "**/BufferIndex*"
---

# Always-on listening: how long sound is kept, turning off, and lossless storage (issues #109 and #108)

Tom raised issue #109 (the hour is too short to save something said earlier in the day; turning always-on off deletes
what was not saved with no warning) and #108 (the Keep going note was unclear). Liam approved the plan on 2026-12-19.
Built on the branch `claude/project-thread-tp27ed` on 2026-12-19 by two agents (storage and core rules; behaviour, UI,
wording and docs), not released. Compiled on the Mac on 2026-12-19 (the
package, the Debug Mac app, the iPhone simulator app and UI test bundle), and the affected `swift test` suites pass;
**the app itself has never been run with it**, and no UI test has. The
rest of always-on's design is in `always-on.md`; the iPhone's session in `always-on-iphone.md`; tests and by-hand checks
in `always-on-status.md`. Where `always-on.md` still says "the last hour" or "turning always-on off deletes", read this
file for the Mac's window and for Off.

## Decisions (Liam, 2026-12-19)

- **"Keep sound for"** (Mac only; Settings → Always-on): 1 hour (the default), 1 day or 7 days. Per Mac, never synced
  (`AppSettings.alwaysOnWindow`, key `alwaysOn.window`, with "fake." in front in a plain fake-engine run). The iPhone
  keeps an hour whatever is stored (`AlwaysOnController.window` is `.hour` off the Mac; `setWindow` does nothing there).
  The window replaces the hour in retention (`BufferRetention.deletions(…window:)`) and in the save choices
  (`SaveChoices.resolve(…window:)`).
- **Raising it asks first**: a sheet (`AlwaysOnWindowConsentSheet`) says up to a day or 7 days of sound, other people's
  speech included, stays on this Mac, that nothing is processed until it is saved, and the law. Not Now is the default
  (Return) and Esc closes it; the confirm ("Keep for 1 Day", "Keep for 7 Days") needs a click. Asked every time the window
  is raised (no bookkeeping key). Lowering it applies at once with no question, and deletes what is now older.
- **Turning always-on off asks** when the buffer holds sound and Keep going is off (`turnOffQuestionSeconds()`: this
  copy owns the buffer, Keep going off, at least 3 s held): "Always-on holds 3 h 20 min of sound that isn't saved." with
  "Keep it, and it's deleted once it's older than a day. Until then you can save it, or delete it, in Settings →
  Always-on." and Keep Until It Expires (the default), Delete Now (destructive) and Cancel. Every place that turns it
  off asks: Settings' switch and the panel (`.alwaysOnTurnOffQuestion`, a `confirmationDialog`) and the Mac menu bar item
  (an `NSAlert`, with Transcribe brought forward). The ⋯ menu on Recordings only opens the panel while always-on is on.
  With Keep going on nothing is asked: its existing save-on-off comes first and saves everything, as before.
  - "Unsaved" means everything in the buffer: a save is a copy and the buffer does not track what was saved, so sound
    that was saved still counts in the question and in "Holding …".
- **Keep Until It Expires** (`disable(keepBuffer: true)`): the microphone closes at once, as every Off; the buffer stays
  (`AppSettings.alwaysOnKeptWhileOff`, key `alwaysOn.keptWhileOff`, bookkeeping like `alwaysOn.keepFrom`) and is pruned
  by the window, at launch, in front, and on a 60 s heartbeat that runs while off and sound is kept (it never opens the
  microphone). When the last of it expires, or Delete All empties it, the folder is deleted and the flag cleared.
  Turning always-on on again clears the flag and carries on with the same folder. A relaunch with the flag set repairs,
  compresses and prunes it like a live buffer (`prepareOnLaunch`). Delete Now is the old Off (the folder deleted, or only
  Keep going's held audio kept when its save failed).
- **Settings → Always-on** shows, while on (where the buffer is this copy's) or off with sound kept, a card with
  "Holding 14 h · 520 MB · oldest yesterday 9:05 am" (`AlwaysOnCopy.held`, from `BufferIndex.summary`), Save… (opens the
  always-on panel as a sheet, with a Done on the Mac) and Delete All (confirms: "Delete all unsaved sound?" / "The 14 h of
  sound always-on kept on this Mac is deleted now. Recordings you saved stay."; left out while Keep going is on, whose
  Off saves it). Off with sound kept, a footnote: "Always-on is off. The sound it kept is deleted once it's older than a
  day. Until then you can save it, or delete it now." Opened from Save… while off, the panel shows only the saves (no
  Keep going, no Turn Off).
- **Saving while off** works from what was kept (`allowsSaving`: `status.allowsSaving`, or off with sound kept).
- **Lossless storage** (Mac): the open segment stays WAV (`ao1_…wav`); once closed it is compressed to Apple Lossless,
  `ao2_<startMs>_<run8hex>_<seq4>_<frames>.m4a` (frames from the name), and the WAV deleted only after the compressed
  file is complete (`SegmentCompressor`, `ALACSegmentCodec`). Compression runs on every segment close, at launch after
  repair and on the heartbeat, serialised on the controller's save chain so it never races a save. Reads decode per
  segment through the codec (`SpanWriter.write(…codec:)`). The round trip is bit-identical. The iPhone has no codec
  (`AppEnvironment.alwaysOnCodec` is nil there): its hour stays WAV, about 115 MB.
- **Size cap** (windows over an hour only, so the Mac): after the window's deletions, the oldest sound is deleted early
  while the buffer is over 10 GB or free space under 5 GB (`BufferRetention.capDeletions`; Keep going's held segments,
  the open one and pinned ones are exempt). Free space comes from `AlwaysOnConditions.freeBytes`. The hour never applies
  it: under 5 GB free is common on an iPhone, and the hour's buffer is under the 1 GB storage pause by itself.
- **Long saves** (a window over an hour): the panel's pills stay Last 5 min, Last 15 min and All N, where All is
  everything kept ("All 14 h", `AlwaysOnCopy.longSpan`: whole hours from 10 h); the Now card's All pill and the menu bar
  item say the same ("All 14 h", "Save All 14 h", HUD "Saved all 14 h"). The typed save takes up to 5 digits (a week is
  10,080 minutes). A save over 3 h of audio is saved as several recordings (`AlwaysOnSaver.saveParts`, by
  `SpanPlanner.parts`), with the toast "Saved 7 h 12 min as 3 recordings" (`toastSavedSpan`).
- **Choose Span…** (Mac panel, under the save buttons; `AlwaysOnSpanSheet`): From and To pickers inside
  `spanBounds` (the oldest kept sound to the anchor), starting at the last hour; a note "2 h 10 min of sound." (and "It's
  saved as recordings of up to 3 hours each." over 3 h, or "Choose a span with at least 3 seconds of sound."); Cancel (Esc)
  and Save (Return, enabled from 3 s of sound). Saves `.span(from:to:)` through the same path as the buttons.
- **Wording**:
  - Consent (Mac): "Only the last hour of sound is kept, on this Mac, unless you choose up to 7 days in Settings." (with a
    longer window: "The last day of sound is kept, on this Mac (Keep sound for, in Settings).").
  - Settings' footnote while on: "… Only the last hour (day, 7 days) is kept on this Mac. Turning this off asks whether to
    delete what wasn’t saved or keep it until it expires."; off: "Keeps the last day of sound from this Mac's …".
  - "Keep sound for" footnote: "Sound that isn't saved is deleted once it's older than this. A longer time keeps more of
    other people's speech on this Mac, using about 36 MB for each hour of listening. Above 10 GB, or with under 5 GB free,
    the oldest sound is deleted sooner."
  - The privacy sentence (`DeviceCopy.alwaysOnLine`, `alwaysOnWindow` from `settings.alwaysOnWindow`, forced to the hour
    off the Mac): "the last day of sound is kept on this Mac only"; the hour's text is unchanged.
  - The Mac's `NSMicrophoneUsageDescription`: "… If you turn on always-on, it keeps listening and holds recent sound from
    the built-in microphone on this Mac, the last hour unless you choose up to 7 days. Speech is processed on this Mac."
    (`scripts/tests/release-scripts-test.sh` checks it). The iPhone's string is unchanged.
  - The status reaches past an hour: "Listening · last 14 h".
  - **#108**: the Keep going footnote is now "Keep going keeps everything instead of deleting sound after an hour. It
    saves a recording every 3 hours of audio, and whenever Transcribe stopped listening for an hour or more (for example
    the Mac was in sleep mode / Transcribe was closed), then carries on. Turning Keep going off saves what it has kept as
    one recording." (`keepGoingFootnote(window:platform:)`; the old `since:` form and its time are gone). A line by the
    save buttons, while Keep going is off: "Always-on holds the last hour. Saving keeps a copy of the last few minutes and
    leaves everything else as it is." (`saveButtonsNote`).

## What is built (2026-12-19; compiled, the app never run)

- Core (`TranscribeCore/AlwaysOn/`): `AlwaysOnWindow`, `AlwaysOnBuffer.maxBufferBytes`/`minFreeBytes`,
  `BufferSegment.bytes`/`isCompressed`, `SegmentName.compressedName(for:)`, the window in `BufferRetention.deletions`
  and `SaveChoices`, `BufferRetention.capDeletions`, `SaveChoice.span(from:to:)`, `SpanPlanner.parts`, `BufferSummary`
  and `BufferIndex.summary`, the `SegmentCodec` protocol and `SpanWriter`'s codec.
- Kit: `ALACSegmentCodec` (`Audio/`), `SegmentCompressor` (an actor), `AlwaysOnSaver.codec` and `saveParts`;
  `AlwaysOnController`: `window`, `setWindow`, `turnOffQuestionSeconds`, `disable(keepBuffer:)`, `deleteAll`,
  `keepsSoundWhileOff`, `allowsSaving`, `summary`, `spanBounds`, `spanAudioSeconds(from:to:)`, compression on the save
  chain, the cap in `prune`, the kept-while-off paths (launch, front, heartbeat, `otherCopyMayHaveQuit`), `init(codec:)`;
  `AlwaysOnOffChoice` (`Features/AlwaysOn.swift`), `CustomSave.maxDigits` 5; the strings in `AlwaysOnCopy`;
  `DeviceCopy(alwaysOnWindow:)`; `MenuBarCopy` and `NowCardSave` long labels; `AppEnvironment.alwaysOnCodec`.
- Apps: `AlwaysOnSettingsSection` (rewritten: the window card, the held card, the question, Delete All),
  `AlwaysOnTurnOffQuestion.swift` (the modifier), `AlwaysOnWindowConsentSheet.swift`, `AlwaysOnSpanSheet.swift` (Mac),
  `AlwaysOnPanel` (the question, the save note, Choose Span…, the off-but-kept layout), `AlwaysOnConsentSheet` (its
  window), `MacMenuBar` (the alert), `SyncSettingsSection` (the privacy copy's window).
- Ids (`AX.AlwaysOn`): `settingsWindow`, `settingsWindowOption(_:)`, `settingsWindowFootnote`, `windowConsentSheet`,
  `windowConsentConfirm`, `windowConsentNotNow`, `settingsHeld`, `settingsSaveKept`, `settingsDeleteAll`,
  `settingsKeptFootnote`, `deleteAllConfirm`, `deleteAllCancel`, `offQuestion`, `offKeep`, `offDelete`, `offCancel`,
  `saveNote`, `chooseSpan`, `spanSheet`, `spanFrom`, `spanTo`, `spanNote`, `spanSave`, `spanCancel`.
- Settings keys: always-on now has six keys under "fake." in a plain fake-engine run (`alwaysOn`, `consentShown`,
  `keepFrom`, `offNoticeSent`, `window`, `keptWhileOff`).

## Tests (passed on the Mac 2026-12-19, except the UI tests)

- Core: `BufferCapTests`, `SaveChoicesWindowTests`, `SegmentCompressedNameTests`, `SpanPlannerPartsTests`,
  `SpanWriterCodecTests`; Kit: `ALACSegmentCodecTests` (the bit-identical round trip).
- `AlwaysOnRetentionTests` (controller, over `AlwaysOnRig`): the question only for unsaved sound with Keep going off;
  Delete Now as before; Keep Until It Expires keeps the sound, closes the microphone and still saves; kept sound pruned
  by the window while off, then the folder goes; a relaunch keeps it and turning on carries on; Delete All while off,
  while listening, and not while Keep going is on; the iPhone keeps an hour; a day keeps sound over an hour old and the
  hour deletes it at once; the cap under 5 GB free; the hour never caps; a span saves through the saver.
- `AlwaysOnRetentionCopyTests` and `AlwaysOnWindowWordingTests`: every new string, the privacy sentence per window, the
  menu bar's and the Now card's long labels.
- Changed: `AlwaysOnEnvironmentTests` (the launch test compares segments by start, run, seq and frames: the Mac
  compresses them at launch, which renames them), `AlwaysOnCopyTests` (the on footnote, the Mac consent's second paragraph, the #108 Keep going footnote and the
  save note), `AlwaysOnPolicyTests` (five digits), `NowCardTests` (`AlwaysOnController.value` for pills).
- UI tests ported, not run: `AlwaysOnFlowTests` (Keep going's footnote text; Turn Off with an unsaved buffer answers
  Delete Now), `MacAlwaysOnTests` (Keep going's footnote text). No new UI tests.

## Not yet verified

- Nothing above has been seen in a running app. Risks to look at first on the Mac: the `confirmationDialog` with
  `.keyboardShortcut(.defaultAction)` on Keep (and whether its buttons carry their identifiers on iOS); the `#if` in the
  consent sheet's modifier chain; `extension AlwaysOnWindow: @retroactive Identifiable`; a sheet presented from the Mac
  panel's popover (Choose Span…); the `NSAlert` from the menu bar while another app is in front; `@Observable` reads of
  the computed `alwaysOnKeptWhileOff` (it is read through the controller's published `summary`).
- ALAC on real audio: encode time per 60 s segment on a real Mac, the real size per hour (the footnote's 36 MB an hour
  is an estimate for speech), and that a crash mid-compress leaves the WAV (the compressor writes to a temporary name
  first).
- A week's buffer on a real Mac: launch repair and the directory scan over about 10,000 segments, the heartbeat's cost,
  `BufferIndex.summary` on every prune, and Settings' "Holding …" line staying current.
- On real devices: the question at each place, Keep Until It Expires surviving a relaunch and a Sparkle update, the
  heartbeat pruning while off, Delete All, Choose Span… with a span over 3 h saved as parts, the "All 14 h" pills.
- Open, for Liam: a save does not mark sound as saved, so the question and "Holding …" count saved sound too; lowering
  the window deletes older sound with no confirmation; the window consent is asked at every raise; the iPhone gets the
  question and Keep Until It Expires too, with the hour.
