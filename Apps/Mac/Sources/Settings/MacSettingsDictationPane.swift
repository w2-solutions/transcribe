import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Dictation on the Mac (boards S-Mac-Dictation and S-Mac-Dictation-Words of the glass build, 2026-12-19;
/// `settings-glass.md`, `shortcuts-dictation.md`): everything about talking instead of typing, top to bottom:
///
/// - the "Try it" card: how to dictate with the hold-to-talk key, and a plain text field to try it in (dictation
///   pastes where the cursor is, so a field with the cursor in it is all it takes);
/// - "Shortcuts": the two dictation recorders (the same bindings as General's table);
/// - "Permissions": Accessibility with the guided "Turn on pasting" setup, Input Monitoring when macOS asks, the
///   clipboard (`DictationShortcutsAndPermissions`, which marks the Now card's notice as seen);
/// - "Learn from my fixes" and the word list (`DictationWordsSettings`), and how dictation pastes.
struct MacSettingsDictationPane: View {
    @Environment(ShortcutSettings.self) private var shortcutSettings
    @State private var tryText = ""
    @FocusState private var tryFocused: Bool

    static let tryLabel = "Try it"
    static let tryDetail = "Transcribed on this Mac. The audio is deleted straight away, and it never joins your recordings."
    static let noShortcutTitle = "Set a dictation shortcut below, then hold it and speak."
    static let noShortcutPrompt = "Click here, then dictate. It lands here."

    static func tryTitle(key: String) -> String { "Hold \(key) and speak. Let go, and it’s typed for you." }
    static func tryPrompt(key: String) -> String { "Hold \(key) and say something. It lands here." }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            tryCard
            DictationShortcutsAndPermissions()
            DictationWordsSettings(inPane: true)
            MacDictationPrivacyLink()
        }
    }

    private var tryCard: some View {
        let key = shortcutSettings.bindings.dictateHold?.display
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(key.map(Self.tryTitle(key:)) ?? Self.noShortcutTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Self.tryDetail)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Text(Self.tryLabel.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(DS.Colour.accentText)
                    .accessibilityHidden(true)
                TextField(Self.tryLabel, text: $tryText,
                          prompt: Text(key.map(Self.tryPrompt(key:)) ?? Self.noShortcutPrompt))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($tryFocused)
                    .accessibilityLabel(Self.tryLabel)
                    .accessibilityIdentifier(AX.MacSettings.dictationTryField)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .background { shape.fill(DS.Colour.surface) }
            .overlay { shape.strokeBorder(tryFocused ? DS.Colour.accent : DS.Colour.divider, lineWidth: tryFocused ? 2 : 1) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(radius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacSettings.dictationTry)
    }
}

/// Dictation's "How dictation pastes, and what stays on this Mac": a link that shows the dictation part of the
/// shortcuts' privacy text (`ShortcutsSettingsSection.dictationPrivacy`) under it.
struct MacDictationPrivacyLink: View {
    @State private var shown = false

    static let title = "How dictation pastes, and what stays on this Mac"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { shown.toggle() } label: {
                Text(Self.title).font(.system(size: 12)).foregroundStyle(DS.Colour.accentText)
                    // A 28 pt click target round the one line, without moving anything.
                    .padding(.vertical, 6).contentShape(Rectangle()).padding(.vertical, -6)
            }
            .buttonStyle(.plain)
            .accessibilityValue(shown ? "expanded" : "collapsed")
            .accessibilityIdentifier(AX.MacSettings.dictationPrivacy)
            if shown {
                Text(ShortcutsSettingsSection.dictationPrivacy)
                    .font(.system(size: 12))
                    .lineSpacing(2)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Shortcuts.privacy)
            }
        }
        .padding(.horizontal, 4)
    }
}
