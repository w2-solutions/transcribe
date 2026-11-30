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
            SectionHeader("Transcripts").padding(.top, 14).padding(.bottom, 6)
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

    var body: some View {
        @Bindable var settings = env.settings
        ToggleRow(systemImage: "text.badge.minus", tint: .neutral, title: "Hide filler words", isOn: $settings.removeFillers)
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
            #if os(macOS)
            ValueRow(systemImage: "doc.on.doc", tint: .neutral, title: Self.title,
                     value: settings.autoCopy.title, accessory: .menu)
            #else
            label(value: settings.autoCopy.title)
            #endif
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.autoCopyRow)
    }

    static let title = "Copy when a recording finishes"

    #if !os(macOS)
    /// The iPhone's row: the title and the choice don't fit side by side at 393 pt ("With speakers and times"), so
    /// the choice sits under the title, like a subtitle, at the same metrics as the other rows.
    private func label(value: String) -> some View {
        HStack(spacing: 12) {
            IconTile(systemImage: "doc.on.doc", tint: .neutral)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title).font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(value).font(.callout).foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 9)
        .frame(minHeight: DS.Size.settingsRow)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
    #endif
}
