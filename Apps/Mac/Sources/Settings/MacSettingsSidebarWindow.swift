import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac Settings window with a sidebar instead of tabs (redesign of 2026-12-16; boards S-Mac-*;
/// `settings-redesign.md` "Mac"): Overview, then "Your data", "Recording" and "App" (`SettingsPanes.groups`), and the
/// chosen pane beside them.
///
/// SKELETON (workstream 0.3; tranche 2.11 owns it): the pane list and a placeholder detail. No scene shows it yet: the
/// Settings scene keeps `MacSettingsWindow` until the swap (tranche 3.1).
struct MacSettingsSidebarWindow: View {
    @State private var pane: MacSettingsPane? = .overview

    var body: some View {
        NavigationSplitView {
            List(SettingsPanes.all, id: \.self, selection: $pane) { item in
                Label(item.title, systemImage: item.systemImage)
                    .accessibilityIdentifier(AX.Settings.pane(item.rawValue))
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            Text(pane?.title ?? "")
                .foregroundStyle(DS.Colour.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.sidebarWindow)
    }
}
