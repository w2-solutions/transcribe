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
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            #if os(macOS)
            SectionHeading(SettingsPagesModel.troubleshootingHeading, style: .list)
            #endif
            ListCard {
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
    let showToast: (String, String) -> Void

    var body: some View {
        TroubleshootingCopyRow(title: "Copy voice matching log",
                               hint: "Copies match scores for tuning. No voices, names or text.",
                               id: AX.Settings.copyMatchLogRow) { copyLog() }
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
    @State private var isReading = false

    var body: some View {
        TroubleshootingCopyRow(title: "Copy sync log",
                               hint: "Copies what sync did, for troubleshooting. No titles, names or text.",
                               id: "sync.copyLog") {
            guard !isReading else { return }
            isReading = true
            // Reading the log store can take seconds: off the main actor, so the screen never stalls meanwhile.
            Task {
                let text = await Task.detached(priority: .userInitiated) { SyncLogExport.text() }.value
                Pasteboard.copy(text)
                showToast("Log copied", "checkmark")
                isReading = false
            }
        }
    }
}

/// One log row. iPhone: the whole row is the action, in accent text. Mac (board S-Mac-About): the title, with "Copy"
/// at its right; the button carries the id, and the row's title as its label.
private struct TroubleshootingCopyRow: View {
    let title: String
    let hint: String
    let id: String
    let action: () -> Void

    var body: some View {
        #if os(macOS)
        HStack(spacing: SettingsListMetrics.spacing) {
            SettingsListRow(title)
            Button("Copy", action: action)
                .buttonStyle(SettingsPillButtonStyle())
                .accessibilityLabel(title)
                .accessibilityHint(hint)
                .accessibilityIdentifier(id)
        }
        #else
        Button(action: action) {
            SettingsListAction(title: title)
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
        .accessibilityIdentifier(id)
        #endif
    }
}
