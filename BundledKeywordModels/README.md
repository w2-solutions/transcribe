# BundledKeywordModels

FluidAudio's CTC keyword model, which ships inside the Mac app only, at `Transcribe.app/Contents/Resources/BundledKeywordModels`. Dictation uses it to rescore its text towards the user's word list (`VocabularyBoostingSession`). The app reads it from here, read-only. It never downloads models. The iPhone app does not ship it.

This folder is filled by `./scripts/fetch-models.sh` (or `make models`, which fills `BundledModels` too) from the pins in `scripts/keyword-models.lock`; `--only keyword` fetches this folder alone. Add `--from ~/Library/Application\ Support/FluidAudio/Models` to copy files you already have instead of downloading them. About 103 MB.

- `parakeet-ctc-110m-coreml/`: NVIDIA Parakeet TDT-CTC 110M, converted to Core ML by FluidInference. Exactly what `CtcModels.loadDirect(from:)` reads (`MelSpectrogram.mlmodelc`, `AudioEncoder.mlmodelc`, `vocab.json`) and the `tokenizer.json` that vocabulary boosting reads from the same folder.

Rules:

- Never commit model files. Git ignores everything here except this README.
- Never edit files here or add hidden files. `fetch-models.sh` deletes anything the lock does not list.
- `./scripts/check-models.sh` runs before every build of the TranscribeMac target. Release builds and archives fail unless every file matches the lock by size and sha256. Debug builds only warn.
- To change the model (for example after a FluidAudio update), edit `KEYWORD_PINS` in `fetch-models.sh`, run `./scripts/fetch-models.sh --update-lock`, and make `swift test` pass.
