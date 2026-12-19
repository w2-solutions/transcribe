import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The iPhone's Settings root (redesign of 2026-12-16; boards S-iPhone-*; `settings-redesign.md`): "Where your
/// recordings are", then one row per area with its state. Shown by the Settings tab of `TabShell` and by
/// `Route.settings`. (Until the swap of 2026-12-16 it chose between this and the old `SettingsView`, with a Debug
/// "Use new home" switch; both went at the swap.)
struct SettingsRootView: View {
    var body: some View {
        SettingsHome()
    }
}

/// The root (board P-Set-Root, glass build of 2026-12-19): large title "Settings", the "Where your recordings are" card
/// (This iPhone, iCloud, Sharing as steps), then the rows grouped by job (`SettingsPagesModel.phoneGroups`: "Record"
/// with Recording and Always-on, "After recording" with Summaries & Models, "Your data" with iCloud and Sharing, "App"
/// with General and About), each with its state from `SettingsOverview` and opening its page (`SettingsArea.page`).
/// Models is a row inside Summaries & Models, no longer on the root. The iPhone has no Calls, Dictation or AI app
/// access.
struct SettingsHome: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router

    var body: some View {
        let input = SettingsOverview.Input(env: env, appVersion: Self.bundleValue("CFBundleShortVersionString"),
                                           build: Self.bundleValue("CFBundleVersion"))
        let rows = SettingsPagesModel.shownRows(SettingsOverview.rows(input), hasSync: env.sync != nil,
                                                hasSharing: env.sync?.sharing != nil || env.sharedWithMe != nil)
        let whereRows = SettingsOverview.whereRows(rows)
        // The steps keep their card and `AX.Settings.whereStep` ids. iCloud and Sharing are also rows under "Your
        // data" (the board), with the same state and page and the id `AX.Settings.row(area)`.
        let groups = SettingsPagesModel.phoneGroups(rows)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                whereCard(whereRows, platform: input.platform)
                    .padding(.bottom, 6)
                ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                    // `.list` headings bring their own 4 pt inset: one more put these 8 pt in from the cards, where
                    // every pushed Settings page's heading is 4 pt in.
                    SectionHeading(group.heading, style: .list, id: AX.PhoneSettings.groupHeading(index))
                        .padding(.top, 6)
                    ListCard {
                        ForEach(group.rows) { row in
                            Button { open(row.area) } label: {
                                SettingsStateRow(systemImage: SettingsPagesModel.symbol(row.area,
                                                                                        platform: input.platform),
                                                 title: row.title, state: row.state, isProblem: row.isProblem,
                                                 id: AX.Settings.row(row.area.rawValue))
                            }
                            .buttonStyle(.plain)
                        }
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
        .tabRootTitle()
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
