import SwiftUI
import TranscribeDesign
import TranscribeKit

/// Settings → Recording → Calls (Mac only): "Ask to record calls" (`settings.askToRecordCalls`, on by default, per Mac,
/// never synced) and what the prompt does. Turning it off hides a prompt that is showing.
struct CallPromptSettingsSection: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var settings = env.settings
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            SectionHeading(CallPromptCopy.settingsHeader, style: .list)
            ListCard {
                SettingsListToggle(title: CallPromptCopy.settingTitle, isOn: $settings.askToRecordCalls)
                    .accessibilityIdentifier(AX.CallPrompt.setting)
            }
            SettingsListFootnote(CallPromptCopy.settingsFootnote, id: AX.CallPrompt.footnote)
        }
    }
}
