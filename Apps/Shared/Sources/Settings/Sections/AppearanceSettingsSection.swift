import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → General: Appearance and Tag icons (redesign §2.6; the Mac's General tab hosts `AppearanceSettingsRow` and
/// `TagIconsSettingsRow` beside the copy rows, §3.7).
struct AppearanceSettingsSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader("General")
            SettingsCard {
                AppearanceSettingsRow()
                TagIconsSettingsRow()
            }
        }
    }
}

/// The appearance menu: System, Light or Dark.
struct AppearanceSettingsRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.settingsRedesign) private var redesign

    var body: some View {
        @Bindable var settings = env.settings
        Menu {
            Picker("Appearance", selection: $settings.appearance) {
                ForEach(AppearanceSetting.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            if redesign {
                SettingsListRow("Appearance", value: settings.appearance.title, accessory: .menu)
            } else {
                ValueRow(systemImage: "circle.lefthalf.filled", tint: .neutral, title: "Appearance",
                         value: settings.appearance.title, accessory: .menu)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.appearanceRow)
    }
}

/// The tag icons menu: Emoji (the default) or Symbols, how this device draws tags (`ui-redesign-rounds.md` "Tag icons").
/// Per device, never synced; the emoji stays in each tag's name either way.
struct TagIconsSettingsRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.settingsRedesign) private var redesign

    var body: some View {
        @Bindable var settings = env.settings
        Menu {
            Picker("Tag icons", selection: $settings.tagIconStyle) {
                ForEach(TagIconStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            if redesign {
                SettingsListRow("Tag icons", value: settings.tagIconStyle.title, accessory: .menu)
            } else {
                ValueRow(systemImage: "face.smiling", tint: .neutral, title: "Tag icons",
                         value: settings.tagIconStyle.title, accessory: .menu)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.tagIconsRow)
    }
}
