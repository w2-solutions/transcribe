import Foundation
import Observation
import TranscribeKit

/// An audio import started from home (the ⋯ menu's "Import Audio File…", or "Import instead" on the microphone sheet
/// the record key shows): one per app, so the Now card (`NowCardView`, `NowCard.Input.isImporting`) and the tab
/// shell see what home started. `HomeView` presents the file picker when `pickerRequested` is set and runs the import.
@MainActor @Observable final class HomeImport {
    static let shared = HomeImport()

    /// An import is being copied and set up (the Now card's "Importing audio…").
    private(set) var isImporting = false
    /// Someone asked for the file picker (home shows it, and clears this).
    var pickerRequested = false

    private init() {}

    /// Opens the file picker on home (from another tab too: the shell switches to Recordings first).
    func requestPicker() { pickerRequested = true }

    /// Imports `source`; returns the new recording's id, or throws `importAudio`'s error.
    func run(from source: URL, env: AppEnvironment) async throws -> UUID {
        isImporting = true
        defer { isImporting = false }
        return try await importAudio(from: source, env: env)
    }
}
