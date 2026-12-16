import TranscribeKit

extension AppEnvironment {
    /// Whether the redesign of 2026-12-16 replaces the Library as the root (iPhone: `TabShell`; Mac: `MacHomeView`).
    /// Debug builds only: the launch argument `-newHome` or the Debug setting "Use new home"
    /// (`AppSettings.useNewHome`, Settings on the iPhone). Release builds always show the old root until the swap
    /// (tranche 3.1). See `.claude/rules/redesign-skeleton.md`.
    var usesNewHome: Bool {
        #if DEBUG
        config.newHome || settings.useNewHome
        #else
        false
        #endif
    }
}
