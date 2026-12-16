import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The language row: the chosen language ("Automatic", or the language's name). iPhone: a tap pushes the language list (`LanguagePickerView`). Mac
/// (redesign §3.7): an inline menu of Automatic and the 25 languages.
struct LanguageSettingsRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.settingsRedesign) private var redesign

    var body: some View {
        #if os(macOS)
        @Bindable var settings = env.settings
        Menu {
            Picker("Language", selection: $settings.language) {
                Text("Automatic").tag(LanguageHint.automatic)
                ForEach(Languages.parakeetV3, id: \.code) { Text($0.name).tag(LanguageHint.language($0.code)) }
            }
        } label: {
            if redesign {
                SettingsListRow("Language", value: Self.value(settings.language), accessory: .menu)
            } else {
                ValueRow(systemImage: "globe", tint: .neutral, title: "Language",
                         value: Self.value(settings.language), accessory: .menu)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.languageRow)
        #else
        Button { router.path.append(.language) } label: {
            if redesign {
                SettingsListRow("Language", value: Self.value(env.settings.language), accessory: .chevron)
            } else {
                ValueRow(systemImage: "globe", tint: .neutral, title: "Language",
                         value: Self.value(env.settings.language))
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.languageRow)
        #endif
    }

    /// "Automatic" (spelt out, as in the language list and the record key's menu), else the language's name.
    static func value(_ hint: LanguageHint) -> String {
        hint == .automatic ? "Automatic" : Languages.displayName(hint)
    }
}
