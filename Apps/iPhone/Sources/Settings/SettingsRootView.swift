import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The iPhone's Settings root (redesign of 2026-12-16; boards S-iPhone-*; `settings-redesign.md`): "Where your
/// recordings are", then one row per area with its state. Shown by the Settings tab of `TabShell` and by
/// `Route.settings`.
///
/// With the new home on (`AppEnvironment.usesNewHome`, Debug only until the swap) it shows `SettingsHome`; otherwise
/// today's `SettingsView`, so the old root and its UI tests are unchanged. In Debug builds (not UI-test runs) both show
/// the "Use new home" switch (`AppSettings.useNewHome`, `AX.Settings.useNewHome`). Release builds show `SettingsView`.
struct SettingsRootView: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        #if DEBUG
        root
            .safeAreaInset(edge: .bottom) {
                if !env.config.uiTesting { DebugNewHomeToggle(settings: env.settings) }
            }
        #else
        root
        #endif
    }

    @ViewBuilder private var root: some View {
        if env.usesNewHome {
            SettingsHome()
        } else {
            SettingsView()
        }
    }
}

/// The redesigned root (board S-iPhone-Settings): large title "Settings", the "Where your recordings are" card (This
/// iPhone, iCloud, Sharing as steps), then one card of rows (Always-on listening, Recording, Summaries, General,
/// About), each with its state from `SettingsOverview` and opening its page (`SettingsArea.page`).
struct SettingsHome: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router

    var body: some View {
        let input = SettingsOverview.Input(env: env, appVersion: Self.bundleValue("CFBundleShortVersionString"),
                                           build: Self.bundleValue("CFBundleVersion"))
        let rows = SettingsPagesModel.shownRows(SettingsOverview.rows(input), hasSync: env.sync != nil,
                                                hasSharing: env.sync?.sharing != nil || env.sharedWithMe != nil)
        let whereRows = SettingsOverview.whereRows(rows)
        let listRows = SettingsOverview.listRows(rows)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                whereCard(whereRows, platform: input.platform)
                ListCard {
                    ForEach(listRows) { row in
                        Button { open(row.area) } label: {
                            SettingsStateRow(systemImage: SettingsPagesModel.symbol(row.area, platform: input.platform),
                                             title: row.title, state: row.state, isProblem: row.isProblem,
                                             id: AX.Settings.row(row.area.rawValue))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.root)
        .navigationTitle("Settings")
        .largeNavigationTitle()
        .screenBackground()
        .task { await env.models.refresh() }
    }

    private func whereCard(_ rows: [SettingsOverviewRow], platform: DevicePlatform) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(SettingsOverview.whereTitle)
                .scaledFont(size: 17, weight: .semibold, relativeTo: .headline)
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(SettingsOverview.whereSubtitle(platform))
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .padding(.bottom, 12)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                Button { open(row.area) } label: {
                    SettingsStateRow(systemImage: SettingsPagesModel.symbol(row.area, platform: platform),
                                     title: row.title, state: row.state, isProblem: row.isProblem,
                                     style: .step(isLast: i == rows.count - 1),
                                     id: AX.Settings.whereStep(row.area.rawValue))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(radius: DS.Radius.nowCard)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.whereCard)
    }

    private func open(_ area: SettingsArea) {
        router.path.append(.settingsPage(area.page))
    }

    private static func bundleValue(_ key: String) -> String {
        Bundle.main.infoDictionary?[key] as? String ?? ""
    }
}

#if DEBUG
/// Debug only: turns the redesign's home on or off (`AppEnvironment.usesNewHome`). The `-newHome` launch argument wins
/// while it is set.
private struct DebugNewHomeToggle: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Toggle("Use new home (Debug)", isOn: $settings.useNewHome)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
            .accessibilityIdentifier(AX.Settings.useNewHome)
    }
}
#endif
