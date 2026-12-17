import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Identify speakers, Recognise saved voices (off and disabled while Identify is off) and the footnote.
///
/// iPhone: the Recording page, with the Language row first. Mac: the Recording pane's "Speakers" block, without
/// Language (the pane shows its own language menu with the default source).
struct SpeakersSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    /// Shows a toast on the hosting screen: (text, SF Symbol name). Nothing in this section shows one any more (Copy
    /// voice matching log moved to `TroubleshootingSettingsSection`); kept so the hosts' call sites stay the same.
    let showToast: (String, String) -> Void
    /// Whether the Language row leads the card (the iPhone root's Recording section).
    let includesLanguage: Bool

    init(includesLanguage: Bool = Self.defaultIncludesLanguage, showToast: @escaping (String, String) -> Void = { _, _ in }) {
        self.includesLanguage = includesLanguage
        self.showToast = showToast
    }

    #if os(macOS)
    static let defaultIncludesLanguage = false
    #else
    static let defaultIncludesLanguage = true
    #endif

    /// The redesign (boards S-iPhone-Recording, S-Mac-Recording): Language (iPhone), the two switches and the
    /// footnote, no heading (the iPhone's page is called Recording; the Mac's pane puts "Speakers" above it).
    var body: some View {
        @Bindable var settings = env.settings
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                if includesLanguage { LanguageSettingsRow() }
                SettingsListToggle(title: "Identify speakers", isOn: $settings.identifySpeakers)
                    .accessibilityIdentifier(AX.Settings.identifySpeakers)
                SettingsListToggle(title: "Recognise saved voices",
                                   isOn: Binding(get: { settings.identifySpeakers && settings.recogniseVoices },
                                                 set: { settings.recogniseVoices = $0 }),
                                   isEnabled: settings.identifySpeakers)
                    .accessibilityIdentifier(AX.Settings.recogniseVoices)
            }
            SettingsListFootnote(SettingsPagesModel.speakersFootnote)
        }
    }
}
