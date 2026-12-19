import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// What each pane of the Settings window holds, below the pane's title (boards S-Mac-*; glass build of 2026-12-19,
/// `settings-glass.md`). The sidebar shows 11 panes; each is a view of its own (`MacSettingsOverviewPane`,
/// `MacSettingsRecordingPane`, `MacSettingsCallsPane`, `MacSettingsAlwaysOnPane`, `MacSettingsDictationPane`,
/// `MacSettingsSummariesPane`, `MacSettingsGeneralPane`, `MacAboutPane`) or a shared section as it is (iCloud, AI app
/// access). Sharing is drawn by the window itself (it needs its own navigation stack). `.shortcuts` and `.models` are
/// never the selected pane (`MacSettingsNavigator` maps them); they draw the pane that holds them.
struct MacSettingsPaneContent: View {
    let pane: MacSettingsPane
    /// Opens another pane (the Overview's rows, "Change in Recording").
    let open: (MacSettingsPane) -> Void
    /// Settings → Summaries & Models → Models → Add Model… → "Add a Server Address…".
    let onAddServer: () -> Void
    /// Shows a toast on the window: text, SF Symbol, id.
    let showToast: (String, String, String) -> Void

    /// Sharing without a share transport in this copy of the app.
    static let sharingUnavailable = "Sharing needs iCloud, which this copy of Transcribe can’t use."

    var body: some View {
        switch pane {
        case .overview:
            MacSettingsOverviewPane(open: open)
        case .recording:
            MacSettingsRecordingPane(showToast: { text, symbol in showToast(text, symbol, AX.Settings.copiedToast) })
        case .calls:
            MacSettingsCallsPane(open: open)
        case .alwaysOn:
            MacSettingsAlwaysOnPane()
        case .dictation:
            MacSettingsDictationPane()
        case .summaries, .models:
            MacSettingsSummariesPane(onAddServer: onAddServer)
        case .iCloud:
            SyncSettingsSection()
        case .sharing:
            // Drawn by `MacSettingsSidebarWindow.sharingPane`.
            EmptyView()
        case .claude:
            ClaudeSettingsSection { text, symbol in showToast(text, symbol, AX.Claude.copiedToast) }
                .settingsSectionHeaderHidden()
        case .general, .shortcuts:
            MacSettingsGeneralPane()
        case .about:
            MacAboutPane(showToast: { text, symbol in showToast(text, symbol, AX.Settings.copiedToast) })
        }
    }
}

/// About (board S-Mac-About): the app's icon, "Transcribe" and the version with the update button and the automatic
/// switch in one card, and its note (`UpdatesSettingsSection`), Acknowledgements… as a pill, Troubleshooting (both
/// logs, each with Copy at its right), and the closing line.
/// There is no Updates pane.
private struct MacAboutPane: View {
    let showToast: (String, String) -> Void
    @State private var isShowingAcknowledgements = false

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            UpdatesSettingsSection()
            // Board S-Mac-About: Acknowledgements… is a grey pill alone in its card.
            ListCard {
                HStack(spacing: 0) {
                    Button("Acknowledgements…") { isShowingAcknowledgements = true }
                        .buttonStyle(SettingsPillButtonStyle())
                        .fixedSize()
                        .accessibilityIdentifier(AX.Settings.acknowledgementsRow)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, SettingsListMetrics.verticalPadding)
                .frame(minHeight: SettingsListMetrics.minHeight)
            }
            TroubleshootingSettingsSection(showToast: showToast)
            SettingsFooter()
        }
        .sheet(isPresented: $isShowingAcknowledgements) {
            NavigationStack {
                AttributionsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { isShowingAcknowledgements = false } }
                    }
            }
            .frame(minWidth: 520, minHeight: 480)
        }
    }
}
