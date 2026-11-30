import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Transcription, as it is today: the speech model, the language and Remove filler words.
///
/// The redesign (spec 2.6, 3.7) turns this into "Transcripts" (Copy when a recording finishes, Hide filler words and
/// the copy footnote) and moves the model and language rows to Recording; each row is its own view so they can move
/// without being rewritten.
struct TranscriptsSettingsSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Transcription").padding(.top, 14).padding(.bottom, 6)
            SettingsCard {
                ModelSettingsRow()
                LanguageSettingsRow()
                FillerWordsSettingsRow()
            }
        }
    }
}

/// The filler-words switch (`settings.removeFillers`).
struct FillerWordsSettingsRow: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var settings = env.settings
        ToggleRow(systemImage: "text.badge.minus", tint: .neutral, title: "Remove filler words", isOn: $settings.removeFillers)
            .accessibilityIdentifier(AX.Settings.removeFillers)
    }
}

/// "Copy when a recording finishes" (`settings.autoCopy`), titled "Auto copy" today: a menu of the copy formats.
struct AutoCopySettingsRow: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var settings = env.settings
        Menu {
            Picker("Auto copy", selection: $settings.autoCopy) {
                ForEach(CopyFormat.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            ValueRow(systemImage: "doc.on.doc", tint: .neutral, title: "Auto copy", value: settings.autoCopy.title,
                     accessory: .none)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.autoCopyRow)
    }
}
