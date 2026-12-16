import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Identify speakers, Recognise saved voices (off and disabled while Identify is off) and the footnote.
///
/// iPhone (redesign §2.6): the Settings root's "Recording" section, with the Language row first. Mac (§3.7): the
/// Recording tab's "Speakers" block, without Language (the tab shows its own inline language menu).
struct SpeakersSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    /// Shows a toast on the hosting screen: (text, SF Symbol name). Nothing in this section shows one any more (Copy
    /// voice matching log moved to `TroubleshootingSettingsSection`); kept so the hosts' call sites stay the same.
    let showToast: (String, String) -> Void
    /// Whether the Language row leads the card (the iPhone root's Recording section).
    let includesLanguage: Bool
    @Environment(\.settingsRedesign) private var redesign

    init(includesLanguage: Bool = Self.defaultIncludesLanguage, showToast: @escaping (String, String) -> Void = { _, _ in }) {
        self.includesLanguage = includesLanguage
        self.showToast = showToast
    }

    #if os(macOS)
    static let defaultIncludesLanguage = false
    #else
    static let defaultIncludesLanguage = true
    #endif

    var body: some View {
        if redesign { redesigned } else { classic }
    }

    /// The redesign (board S-iPhone-Recording): Language, the two switches and the footnote, no heading (the page is
    /// called Recording).
    private var redesigned: some View {
        @Bindable var settings = env.settings
        return VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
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

    private var classic: some View {
        @Bindable var settings = env.settings
        return VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(includesLanguage ? "Recording" : "Speakers")
            SettingsCard {
                if includesLanguage { LanguageSettingsRow() }
                ToggleRow(systemImage: "person.2.wave.2", tint: .accent, title: "Identify speakers",
                          isOn: $settings.identifySpeakers)
                    .accessibilityIdentifier(AX.Settings.identifySpeakers)
                ToggleRow(systemImage: "person.crop.circle.badge.checkmark", tint: .accent, title: "Recognise saved voices",
                          isOn: Binding(get: { settings.identifySpeakers && settings.recogniseVoices },
                                        set: { settings.recogniseVoices = $0 }),
                          isEnabled: settings.identifySpeakers)
                    .accessibilityIdentifier(AX.Settings.recogniseVoices)
            }
            SettingsFootnote("Speaker separation runs on-device once a recording ends.")
        }
    }
}
