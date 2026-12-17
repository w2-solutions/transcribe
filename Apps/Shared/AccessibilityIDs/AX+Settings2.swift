// Ids added by tranche 2.10 (the iPhone's redesigned Settings pages, `settings-redesign.md` "As built (tranche
// 2.10)"). Every control moved from the old pages keeps its existing id (`AX.Settings`, `AX.Sync`, `AX.Sharing`,
// `AX.Summaries`, `AX.AlwaysOn`).
extension AX {
    enum Settings2 {
        /// Recording's "Speech models" block (heading, rows, footnote).
        static let speechModels = "settings.speechModels"
        /// The "Speaker separation" row (the "Parakeet TDT v3" row keeps `AX.Settings.modelRow`); value its state.
        static let separationRow = "settings.speechModels.separation"
        /// Try Again under the speech models when they couldn't load.
        static let speechModelsTryAgain = "settings.speechModels.tryAgain"
        static let speechModelsFootnote = "settings.speechModels.footnote"
    }
}
