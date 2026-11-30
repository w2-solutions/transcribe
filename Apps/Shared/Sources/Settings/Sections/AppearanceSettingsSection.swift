import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → General: Appearance and, as today, Auto copy (`AutoCopySettingsRow`, which the redesign moves to
/// Transcripts, spec 2.6).
struct AppearanceSettingsSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("General").padding(.top, 14).padding(.bottom, 6)
            SettingsCard {
                AppearanceSettingsRow()
                AutoCopySettingsRow()
            }
        }
    }
}

/// The appearance menu: System, Light or Dark.
struct AppearanceSettingsRow: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var settings = env.settings
        Menu {
            Picker("Appearance", selection: $settings.appearance) {
                ForEach(AppearanceSetting.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            ValueRow(systemImage: "circle.lefthalf.filled", tint: .neutral, title: "Appearance",
                     value: settings.appearance.title, accessory: .menu)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.appearanceRow)
    }
}
