import SwiftUI
import TranscribeDesign
import TranscribeKit

/// Settings → Shortcuts' dictation word list (Mac only), below the shortcut rows: "Learn from my fixes", the words with
/// their misheard forms shown quietly ("heard as Neave, Neve") and a Delete each, a field to add a word by hand (a
/// refusal shows under the card in plain words), and a footer on how the list is used and synced. The list is read
/// when the section appears and after every change made here or in the correction panel.
///
/// In the sidebar window's Dictation pane (`inPane`, board S-Mac-Dictation) "Learn from my fixes" has a card of its own,
/// and the list's heading says where the list is kept: "Syncs with iCloud", or "On this Mac" with sync off. The rows are
/// the redesign's (`ListCard`, title with its subtitle, the delete button and Add as plain controls at the right).
struct DictationWordsSettings: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacShortcuts.self) private var shortcuts
    @Environment(ShortcutSettings.self) private var settings
    @State private var newWord = ""
    @State private var problem: String?
    let inPane: Bool

    init(inPane: Bool = false) {
        self.inPane = inPane
    }

    /// The list heading's right side in the Dictation pane.
    private var whereText: String {
        env.sync != nil && env.settings.syncEnabled ? "Syncs with iCloud" : "On this Mac"
    }

    var body: some View {
        let list = shortcuts.wordList
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            if inPane {
                ListCard { learnRow }
                SectionHeading(DictationWordsCopy.listTitle, style: .list) {
                    Text(whereText)
                        .font(.system(size: 11))
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                        .accessibilityIdentifier(AX.MacSettings.dictationWordsWhere)
                }
            } else {
                SectionHeading(DictationWordsCopy.listTitle, style: .list)
            }
            ListCard {
                if !inPane { learnRow }
                ForEach(Array(list.words.enumerated()), id: \.element.id) { index, word in
                    wordRow(word, index: index)
                }
                addRow
            }
            if let problem {
                note(problem, id: AX.DictationWords.problem, colour: DS.Colour.destructive)
            }
            note(DictationWordsCopy.footer, id: AX.DictationWords.footer)
        }
        .onAppear { list.reload() }
    }

    /// The switch, with a line saying where fixes come from. Changing it answers the first-fix question too.
    private var learnRow: some View {
        Toggle(isOn: Binding(get: { settings.learnFromFixes }, set: { settings.answerLearning($0) })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(DictationWordsCopy.learnTitle)
                    .modifier(SettingsListTitleFont()).foregroundStyle(DS.Colour.ink)
                Text(DictationWordsCopy.learnSubtitle)
                    .modifier(SettingsListSubtitleFont()).foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(DS.Colour.accent)
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
        .accessibilityIdentifier(AX.DictationWords.learnToggle)
    }

    /// A word with how it was misheard under it, and its delete button at the right.
    private func wordRow(_ word: DictationWordItem, index: Int) -> some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            VStack(alignment: .leading, spacing: 1) {
                Text(word.text)
                    .modifier(SettingsListTitleFont()).foregroundStyle(DS.Colour.ink)
                if let heard = DictationWordsCopy.heardAs(word.aliases) {
                    Text(heard)
                        .modifier(SettingsListSubtitleFont()).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DictationWordsCopy.rowAccessibilityLabel(word))
            .accessibilityIdentifier(AX.DictationWords.word(index))
            Spacer(minLength: 8)
            Button { delete(word) } label: {
                // A 28 pt target whose glyph ends on the card's inset, where the Add pill under it ends.
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(width: 28, height: 28, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(DictationWordsCopy.deleteLabel(word))
            .accessibilityLabel(DictationWordsCopy.deleteLabel(word))
            .accessibilityIdentifier(AX.DictationWords.delete(index))
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    /// "Add a word or name" and Add.
    private var addRow: some View {
        let isEmpty = newWord.isEmpty
        return HStack(spacing: SettingsListMetrics.spacing) {
            TextField(DictationWordsCopy.addPlaceholder, text: $newWord)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .onSubmit { add() }
                .accessibilityIdentifier(AX.DictationWords.addField)
            Button(DictationWordsCopy.add) { add() }
                .buttonStyle(SettingsPillButtonStyle())
                .fixedSize()
                .disabled(isEmpty)
                .opacity(isEmpty ? 0.5 : 1)
                .accessibilityIdentifier(AX.DictationWords.addButton)
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    private func add() {
        problem = shortcuts.wordList.add(newWord)
        if problem == nil { newWord = "" }
    }

    private func delete(_ word: DictationWordItem) {
        problem = nil
        shortcuts.wordList.delete(id: word.id)
    }

    /// A line under the card (a refusal in red, the footer): 12 pt, inset 4, as the redesign's footnotes.
    private func note(_ text: String, id: String, colour: Color = DS.Colour.secondary) -> some View {
        Text(text)
            .font(.system(size: 12))
            .lineSpacing(2)
            .foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .accessibilityIdentifier(id)
    }
}
