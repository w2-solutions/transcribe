import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Recording on the Mac (board S-Mac-Recording of the glass build, 2026-12-19; `settings-glass.md`): what a
/// new recording captures and how speakers are worked out.
///
/// - "Record From": the three choice cards and their footnote (`RecordingSourceSection`; only where this Mac can
///   record Mac audio).
/// - "Shortcut": the "Start or stop a recording" recorder (the same binding as General's table).
/// - "Language and speakers": Language, Identify speakers, Recognise saved voices and the footnote
///   (`SpeakersSettingsSection` with its Language row).
/// - "Speech models": the state row with Details… (`ModelSettingsRow`).
///
/// "Ask to record calls" has its own pane (Calls), and always-on its own (Always-on).
struct MacSettingsRecordingPane: View {
    /// Shows a toast on the window: (text, SF Symbol).
    let showToast: (String, String) -> Void

    static let shortcutHeading = "Shortcut"
    static let speakersHeading = "Language and speakers"
    static let speechModelsHeading = "Speech models"

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            RecordingSourceSection()
            SectionHeading(Self.shortcutHeading, style: .list)
            ShortcutRowsCard(actions: [.toggleRecording], id: AX.MacSettings.recordingShortcut)
            SectionHeading(Self.speakersHeading, style: .list)
            SpeakersSettingsSection(includesLanguage: true, showToast: showToast)
            SectionHeading(Self.speechModelsHeading, style: .list)
            ListCard { ModelSettingsRow() }
        }
    }
}
