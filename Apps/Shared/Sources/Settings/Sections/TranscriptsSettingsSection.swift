import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Transcripts (redesign §2.6; on the Mac, the General pane's copy rows, §3.7): Copy when a recording
/// finishes, Hide filler words and the copy footnote. The Copy button itself never reads a setting: it always copies
/// with speakers and times. The General pages place the rows themselves with Appearance; this view groups the two rows
/// on their own.
struct TranscriptsSettingsSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                AutoCopySettingsRow()
                FillerWordsSettingsRow()
            }
            SettingsListFootnote(Self.footnote)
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

    var body: some View {
        @Bindable var settings = env.settings
        SettingsListToggle(title: "Hide filler words", isOn: $settings.removeFillers)
            .accessibilityIdentifier(AX.Settings.removeFillers)
    }
}

/// "Copy when a recording finishes" (`settings.autoCopy`): Off, Text only, or With speakers and times (the default).
struct AutoCopySettingsRow: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var settings = env.settings
        Menu {
            Picker(Self.title, selection: $settings.autoCopy) {
                ForEach(CopyFormat.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            // The board's layout: the choice under the title when it doesn't fit beside it.
            SettingsListRow(Self.title, value: settings.autoCopy.title, accessory: .menu)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        // The label is a drawn row, which the Mac exposes with no words: say them outright (G3b).
        .accessibilityLabel(Self.title)
        .accessibilityValue(settings.autoCopy.title)
        .accessibilityIdentifier(AX.Settings.autoCopyRow)
    }

    static let title = "Copy when a recording finishes"
}
