import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → General's Appearance and Tag icons rows (redesign §2.6), hosted by the iPhone's General page
/// (`SettingsPhonePages`) and the Mac's General pane (`MacSettingsPaneContent`). The old iPhone section that grouped them
/// went with the old Settings root at the swap (2026-12-16).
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
            SettingsListRow("Appearance", value: settings.appearance.title, accessory: .menu)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Appearance")
        .accessibilityValue(settings.appearance.title)
        .accessibilityIdentifier(AX.Settings.appearanceRow)
    }
}

/// The tag icons menu: Emoji (the default) or Symbols, how this device draws tags (`ui-redesign-rounds.md` "Tag icons").
/// Per device, never synced; the emoji stays in each tag's name either way.
struct TagIconsSettingsRow: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var settings = env.settings
        Menu {
            Picker("Tag icons", selection: $settings.tagIconStyle) {
                ForEach(TagIconStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            SettingsListRow("Tag icons", value: settings.tagIconStyle.title, accessory: .menu)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tag icons")
        .accessibilityValue(settings.tagIconStyle.title)
        .accessibilityIdentifier(AX.Settings.tagIconsRow)
    }
}
