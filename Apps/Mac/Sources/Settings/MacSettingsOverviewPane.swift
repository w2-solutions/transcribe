import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import TranscribeMCPHost

/// Settings → Overview on the Mac (board S-Mac-Overview; `settings-redesign.md` "Mac"): "Where your recordings are"
/// with its four steps (This Mac, iCloud, Sharing, Claude), then a card of state rows (Speech models, Always-on
/// listening, Version). Every step and row opens its pane (`SettingsPanes.pane(for:)`). The words are
/// `SettingsOverview`'s; this only lays them out. While the speech models get ready it reads their progress again every
/// second.
struct MacSettingsOverviewPane: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(ClaudeAccess.self) private var claude
    @Environment(AppUpdater.self) private var updater
    /// Opens a pane in the window's sidebar.
    let open: (MacSettingsPane) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: env.models.isReady ? 3600 : 1)) { _ in
            let rows = MacSettingsOverviewRows.rows(env: env, claude: claude, updater: updater)
            VStack(alignment: .leading, spacing: 10) {
                whereCard(SettingsOverview.whereRows(rows))
                stateCard(SettingsOverview.listRows(rows))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacSettings.overview)
    }

    // MARK: Where your recordings are

    private func whereCard(_ steps: [SettingsOverviewRow]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(SettingsOverview.whereTitle)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(SettingsOverview.whereSubtitle(.mac))
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.secondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(steps.indices, id: \.self) { i in
                    let row = steps[i]
                    Button { open(SettingsPanes.pane(for: row.area)) } label: {
                        SettingsStateRow(systemImage: Self.symbol(row.area), title: row.title, state: row.state,
                                         isProblem: row.isProblem, style: .step(isLast: i == steps.count - 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(row.title)
                    .accessibilityValue(row.state)
                    .accessibilityIdentifier(AX.Settings.whereStep(row.area.rawValue))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(radius: 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SettingsOverview.whereTitle)
        .accessibilityIdentifier(AX.Settings.whereCard)
    }

    // MARK: State rows

    /// Speech models, Always-on listening and Version: the state at the right, no chevron (as the board).
    private func stateCard(_ rows: [SettingsOverviewRow]) -> some View {
        ListCard {
            ForEach(rows) { row in
                Button { open(SettingsPanes.pane(for: row.area)) } label: {
                    SettingsStateRow(title: row.title, state: row.state, isProblem: row.isProblem, showsChevron: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.title)
                .accessibilityValue(row.state)
                .accessibilityIdentifier(AX.Settings.row(row.area.rawValue))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacSettings.overviewStates)
    }

    /// The step's symbol (the board's icons).
    static func symbol(_ area: SettingsArea) -> String {
        switch area {
        case .device: "laptopcomputer"
        case .icloud: "icloud"
        case .sharing: "person.2"
        case .claude: "sparkle"
        case .alwaysOn: "ear"
        case .recording: "mic"
        case .models: "cpu"
        case .summaries: "text.alignleft"
        case .general: "gearshape"
        case .about: "info.circle"
        case .speechModels: "waveform"
        }
    }
}

/// The Mac's `SettingsOverview` rows, read from the app (the bundle's version and build, Claude access, the update
/// reminder). The sidebar's suffixes and the Overview read the same rows, so they never disagree.
@MainActor enum MacSettingsOverviewRows {
    static func rows(env: AppEnvironment, claude: ClaudeAccess, updater: AppUpdater) -> [SettingsOverviewRow] {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info["CFBundleVersion"] as? String ?? ""
        let input = SettingsOverview.Input(
            env: env, appVersion: version, build: build,
            claude: ClaudeSettingsSection.overviewState(isEnabled: claude.isEnabled, status: claude.status),
            claudeWaiting: claude.isEnabled ? claude.pendingRequests.count : 0,
            availableUpdate: updater.pendingVersion)
        return SettingsOverview.rows(input)
    }
}
