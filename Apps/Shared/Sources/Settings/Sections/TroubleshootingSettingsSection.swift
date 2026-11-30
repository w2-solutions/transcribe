import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Troubleshooting (spec 2.6: the iPhone's Troubleshooting page; 3.7: the Mac's About tab): the copy-log
/// rows. Not shown yet: Copy voice matching log still sits in `SpeakersSettingsSection` and Copy sync log in
/// `SyncSettingsSection` until the redesign moves them here (Copy sync log joins this card then).
struct TroubleshootingSettingsSection: View {
    /// Shows a toast on the hosting screen: (text, SF Symbol name).
    let showToast: (String, String) -> Void

    var body: some View {
        SettingsCard {
            CopyMatchLogRow(showToast: showToast)
        }
    }
}

/// "Copy voice matching log": match scores and settings for tuning thresholds (no vectors, names, titles or text),
/// on this device's clipboard only. Reports "Log copied" (or why it could not) through `showToast`.
struct CopyMatchLogRow: View {
    @Environment(AppEnvironment.self) private var env
    let showToast: (String, String) -> Void

    var body: some View {
        Button { copyLog() } label: {
            ValueRow(systemImage: "doc.on.clipboard", tint: .neutral, title: "Copy voice matching log", value: nil,
                     accessory: .none)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Copies match scores for tuning. No voices, names or text.")
        .accessibilityIdentifier(AX.Settings.copyMatchLogRow)
    }

    private func copyLog() {
        do {
            Pasteboard.copyPrivate(try env.store.matchingLog())
            showToast("Log copied", "checkmark")
        } catch {
            showToast("Couldn't copy the log", "exclamationmark.triangle")
        }
    }
}
