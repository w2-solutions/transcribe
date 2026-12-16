import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Troubleshooting (redesign §2.6: the iPhone's Troubleshooting page; §3.7: the Mac's About tab): Copy
/// voice matching log and, where this copy of the app can sync, Copy sync log. Both copy to this device's clipboard
/// only and report through the host's toast ("Log copied").
struct TroubleshootingSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    /// Shows a toast on the hosting screen: (text, SF Symbol name).
    let showToast: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            #if os(macOS)
            SettingsSectionHeader("Troubleshooting")
            #endif
            SettingsCard {
                CopyMatchLogRow(showToast: showToast)
                if env.sync != nil { CopySyncLogRow(showToast: showToast) }
            }
        }
    }
}

/// "Copy voice matching log": match scores and settings for tuning thresholds (no vectors, names, titles or text),
/// on this device's clipboard only. Reports "Log copied" (or why it could not) through `showToast`.
struct CopyMatchLogRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.settingsRedesign) private var redesign
    let showToast: (String, String) -> Void

    var body: some View {
        Button { copyLog() } label: {
            if redesign {
                SettingsListAction(title: "Copy voice matching log")
            } else {
                ValueRow(systemImage: "doc.on.clipboard", tint: .neutral, title: "Copy voice matching log", value: nil,
                         accessory: .none)
            }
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

/// "Copy sync log" (moved here from Settings → iCloud): the sync and audio-sync log lines (record names, sizes,
/// error codes; never titles, text or names).
struct CopySyncLogRow: View {
    let showToast: (String, String) -> Void
    @Environment(\.settingsRedesign) private var redesign
    @State private var isReading = false

    var body: some View {
        Button {
            guard !isReading else { return }
            isReading = true
            // Reading the log store can take seconds: off the main actor, so the screen never stalls meanwhile.
            Task {
                let text = await Task.detached(priority: .userInitiated) { SyncLogExport.text() }.value
                Pasteboard.copy(text)
                showToast("Log copied", "checkmark")
                isReading = false
            }
        } label: {
            if redesign {
                SettingsListAction(title: "Copy sync log")
            } else {
                ValueRow(systemImage: "icloud", tint: .neutral, title: "Copy sync log", value: nil, accessory: .none)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Copies what sync did, for troubleshooting. No titles, names or text.")
        .accessibilityIdentifier("sync.copyLog")
    }
}
