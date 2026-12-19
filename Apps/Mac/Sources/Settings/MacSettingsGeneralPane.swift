import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → General on the Mac (board S-Mac-General of the glass build, 2026-12-19; `settings-glass.md`): how
/// Transcribe looks and copies, in one card (Appearance, Copy when a recording finishes, Hide filler words, Tag icons)
/// with its two footnotes, then "Keyboard shortcuts" (`ShortcutsSettingsSection`: the three changeable shortcuts with
/// Reset to Defaults, the app's own fixed menu keys, the privacy note and the fn-key help). The Shortcuts pane's
/// table lives here now; its permissions are in Dictation.
struct MacSettingsGeneralPane: View {
    /// The tag icons footnote: "in lists, menus and the tag picker", since the home has no tag sidebar.
    static let tagIconsFootnote = "Tag icons: Emoji or Symbols. Symbols draws each tag’s emoji as a matching SF Symbol in lists, menus and the tag picker; the tag’s name keeps its emoji. This Mac only."

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                AppearanceSettingsRow()
                AutoCopySettingsRow()
                FillerWordsSettingsRow()
                TagIconsSettingsRow()
            }
            SettingsListFootnote(TranscriptsSettingsSection.footnote)
            SettingsListFootnote(Self.tagIconsFootnote)
            ShortcutsSettingsSection(inPane: true)
        }
    }
}
