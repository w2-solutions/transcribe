import SwiftUI
import TranscribeDesign
import TranscribeKit

/// Settings → Recording → Calls (Mac only): "Ask to record calls" (`settings.askToRecordCalls`, on by default, per Mac,
/// never synced) and what the prompt does. Turning it off hides a prompt that is showing.
struct CallPromptSettingsSection: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var settings = env.settings
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(CallPromptCopy.settingsHeader)
            SettingsCard {
                ToggleRow(systemImage: "phone", tint: .neutral, title: CallPromptCopy.settingTitle,
                          isOn: $settings.askToRecordCalls)
                    .accessibilityIdentifier(AX.CallPrompt.setting)
            }
            SettingsFootnote(CallPromptCopy.settingsFootnote)
                .accessibilityIdentifier(AX.CallPrompt.footnote)
        }
    }
}
