import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Calls (Mac only; board S-Mac-Calls of the glass build, 2026-12-19; it was a block of Recording): "Ask to
/// record calls" (`settings.askToRecordCalls`, on by default, per Mac, never synced) with what the prompt does, and
/// which source a call records from, with a link to Recording where it is changed. Turning the switch off hides a
/// prompt that is showing. One switch covers both prompts (asking to record, and asking to stop when the call ends):
/// the board's second switch is not built (decision 6).
struct CallPromptSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    /// "Change in Recording": opens the Recording pane. nil leaves the link out.
    var onOpenRecording: (() -> Void)? = nil

    static let sourceTitle = "Calls record from"
    static let changeInRecording = "Change in Recording"

    var body: some View {
        @Bindable var settings = env.settings
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                SettingsListToggle(title: CallPromptCopy.settingTitle, isOn: $settings.askToRecordCalls)
                    .accessibilityIdentifier(AX.CallPrompt.setting)
                sourceRow
            }
            SettingsListFootnote(CallPromptCopy.settingsFootnote, id: AX.CallPrompt.footnote)
        }
    }

    /// "Calls record from · Microphone and Mac audio (calls and other apps)" and the link.
    private var sourceRow: some View {
        let value = Self.sourceText(env.recordingSource)
        return HStack(spacing: SettingsListMetrics.spacing) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.sourceTitle)
                    .modifier(SettingsListTitleFont()).foregroundStyle(DS.Colour.ink)
                Text(value)
                    .modifier(SettingsListSubtitleFont()).foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.sourceTitle)
            .accessibilityValue(value)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier(AX.MacSettings.callsSource)
            if let onOpenRecording {
                Button(action: onOpenRecording) {
                    Text(Self.changeInRecording)
                        .font(.system(size: 13))
                        .foregroundStyle(DS.Colour.accentText)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityIdentifier(AX.MacSettings.callsChangeSource)
            }
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    /// The source a call prompt's Record uses, in the board's words: Mac audio is spelt out.
    static func sourceText(_ source: CaptureSources) -> String {
        switch source {
        case .microphone: RecordingSourceCopy.title(.microphone)
        case .both: "Microphone and \(RecordingSourceCopy.macAudioLong)"
        case .macAudio: "\(RecordingSourceCopy.macAudioLong), without the microphone"
        }
    }
}
