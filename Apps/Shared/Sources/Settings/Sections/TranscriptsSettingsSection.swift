import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Transcripts (redesign §2.6; on the Mac, the General tab's copy rows, §3.7): Copy when a recording
/// finishes, Hide filler words and the copy footnote. The Copy button itself never reads a setting: it always copies
/// with speakers and times.
struct TranscriptsSettingsSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader("Transcripts")
            SettingsCard {
                AutoCopySettingsRow()
                FillerWordsSettingsRow()
            }
            SettingsFootnote(Self.footnote)
        }
    }

    #if os(macOS)
    static let footnote = "The Copy button always includes speakers and times. Use its menu to copy text only. Hide filler words also applies to dictation."
    #else
    static let footnote = "The Copy button always includes speakers and times. Touch and hold it to copy text only."
    #endif
}

/// The filler-words switch (`settings.removeFillers`), "Hide filler words".
struct FillerWordsSettingsRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.settingsRedesign) private var redesign

    var body: some View {
        @Bindable var settings = env.settings
        if redesign {
            SettingsListToggle(title: "Hide filler words", isOn: $settings.removeFillers)
                .accessibilityIdentifier(AX.Settings.removeFillers)
        } else {
            ToggleRow(systemImage: "text.badge.minus", tint: .neutral, title: "Hide filler words",
                      isOn: $settings.removeFillers)
                .accessibilityIdentifier(AX.Settings.removeFillers)
        }
    }
}

/// "Copy when a recording finishes" (`settings.autoCopy`): Off, Text only, or With speakers and times (the default).
struct AutoCopySettingsRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.settingsRedesign) private var redesign

    var body: some View {
        @Bindable var settings = env.settings
        Menu {
            Picker(Self.title, selection: $settings.autoCopy) {
                ForEach(CopyFormat.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            if redesign {
                // The board's layout: the choice under the title when it doesn't fit beside it.
                SettingsListRow(Self.title, value: settings.autoCopy.title, accessory: .menu)
                    .multilineTextAlignment(.leading)
            } else {
                // On the iPhone the choice doesn't fit beside the title, so ValueRow puts it under the title.
                ValueRow(systemImage: "doc.on.doc", tint: .neutral, title: Self.title,
                         value: settings.autoCopy.title, accessory: .menu)
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.autoCopyRow)
    }

    static let title = "Copy when a recording finishes"
}
