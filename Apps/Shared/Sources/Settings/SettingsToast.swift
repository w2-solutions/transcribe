import Observation
import SwiftUI
import TranscribeCore
import TranscribeKit

// Moved out of the old iPhone Settings root (`SettingsView`) when the swap removed it (2026-12-16, tranche 3.1).

/// A Settings screen's toast ("Log copied"): restarted on every show, so the same text shows again.
@MainActor @Observable
final class SettingsToast {
    var text: String?
    var icon = "checkmark"
    var id = AX.Settings.copiedToast

    func show(_ text: String, systemImage: String, id: String = AX.Settings.copiedToast) {
        self.text = nil
        icon = systemImage
        self.id = id
        Task {
            await Task.yield()
            self.text = text
        }
    }
}
