import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The language row: the chosen language and, on a tap, the language list (`LanguagePickerView`). Both platforms
/// push the list today; the Mac's Recording tab will use an inline menu instead (spec 3.7).
struct LanguageSettingsRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router

    var body: some View {
        Button { router.path.append(.language) } label: {
            ValueRow(systemImage: "globe", tint: .neutral, title: "Language",
                     value: Languages.displayName(env.settings.language))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.languageRow)
    }
}
