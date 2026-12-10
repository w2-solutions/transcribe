import AppKit
import TranscribeCore

/// Opens the app of a model server on this Mac when a summary needs one of its models (`model-providers.md` D23):
/// Ollama.app or LM Studio. Built only for a Mac run that is neither fake-engine nor UI-test (`LocalSourcePlan`).
///
/// It uses NSWorkspace and NSRunningApplication only: it finds the app by its bundle identifier, tells whether it runs,
/// and opens it without bringing it to the front. It never runs a command-line program (the sandbox forbids it, and it
/// would be unsafe) and never quits an app. Other server kinds (llama.cpp, `mlx_lm.server`, a typed address) have no
/// app: they are never installed here, so never offered.
struct ServerAppOpener: ServerAppOpening {
    /// The bundle identifiers each app has shipped under, first the expected one.
    ///
    /// NOT VERIFIED ON A REAL INSTALL: neither app was installed on the Mac these were written on (2026-12-10). They come
    /// from public sources: Ollama's macOS documentation names `com.electron.ollama` (its uninstall steps), and app
    /// catalogues give LM Studio's signed identifier as `ai.elementlabs.lmstudio`; one uninstall guide names a saved
    /// state under `ai.lmstudio.LMStudio`, so that is tried too. Check them with
    /// `mdls -name kMDItemCFBundleIdentifier /Applications/Ollama.app "/Applications/LM Studio.app"`.
    static func bundleIDs(_ kind: ServerKind) -> [String] {
        switch kind {
        case .ollama: ["com.electron.ollama"]
        case .lmstudio: ["ai.elementlabs.lmstudio", "ai.lmstudio.LMStudio"]
        case .llamacpp, .mlx, .other: []
        }
    }

    func isInstalled(_ kind: ServerKind) -> Bool { appURL(kind) != nil }

    func isRunning(_ kind: ServerKind) -> Bool {
        Self.bundleIDs(kind).contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    }

    func open(_ kind: ServerKind) {
        guard let url = appURL(kind) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
    }

    private func appURL(_ kind: ServerKind) -> URL? {
        for id in Self.bundleIDs(kind) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        return nil
    }
}
