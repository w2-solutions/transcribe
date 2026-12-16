import SwiftUI
import TranscribeDesign
import TranscribeKit

/// Settings → Shortcuts' dictation word list (Mac only), below the shortcut rows: "Learn from my fixes", the words with
/// their misheard forms shown quietly ("heard as Neave, Neve") and a Delete each, a field to add a word by hand (a
/// refusal shows under the card in plain words), and a footer on how the list is used and synced. The list is read
/// when the section appears and after every change made here or in the correction panel.
///
/// In the sidebar window's Dictation pane (`inPane`, board S-Mac-Dictation) "Learn from my fixes" has a card of its own,
/// and the list's heading says where the list is kept: "Syncs with iCloud", or "On this Mac" with sync off.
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
        VStack(alignment: .leading, spacing: 0) {
            if inPane {
                SettingsCard { learnRow }
                HStack {
                    Text(DictationWordsCopy.listTitle)
                    Spacer(minLength: 8)
                    Text(whereText).accessibilityIdentifier(AX.MacSettings.dictationWordsWhere)
                }
                .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            } else {
                Text(DictationWordsCopy.listTitle).font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            }
            SettingsCard {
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
            HStack(spacing: 12) {
                IconTile(systemImage: "text.badge.checkmark", tint: .accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(DictationWordsCopy.learnTitle)
                        .font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink)
                    Text(DictationWordsCopy.learnSubtitle)
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .tint(DS.Colour.accent)
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
        .frame(minHeight: DS.Size.settingsRow)
        .accessibilityIdentifier(AX.DictationWords.learnToggle)
    }

    private func wordRow(_ word: DictationWordItem, index: Int) -> some View {
        HStack(spacing: 12) {
            IconTile(systemImage: "textformat", tint: .neutral)
            VStack(alignment: .leading, spacing: 2) {
                Text(word.text)
                    .font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink)
                if let heard = DictationWordsCopy.heardAs(word.aliases) {
                    Text(heard)
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DictationWordsCopy.rowAccessibilityLabel(word))
            .accessibilityIdentifier(AX.DictationWords.word(index))
            Spacer(minLength: 8)
            Button { delete(word) } label: {
                Image(systemName: "trash").foregroundStyle(DS.Colour.secondary)
            }
            .buttonStyle(.borderless)
            .help(DictationWordsCopy.deleteLabel(word))
            .accessibilityLabel(DictationWordsCopy.deleteLabel(word))
            .accessibilityIdentifier(AX.DictationWords.delete(index))
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 6)
        .frame(minHeight: DS.Size.settingsRow)
    }

    private var addRow: some View {
        HStack(spacing: 12) {
            IconTile(systemImage: "plus", tint: .accent)
            TextField(DictationWordsCopy.addPlaceholder, text: $newWord)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .onSubmit { add() }
                .accessibilityIdentifier(AX.DictationWords.addField)
            Button(DictationWordsCopy.add) { add() }
                .controlSize(.small)
                .disabled(newWord.isEmpty)
                .accessibilityIdentifier(AX.DictationWords.addButton)
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .frame(minHeight: DS.Size.settingsRow)
    }

    private func add() {
        problem = shortcuts.wordList.add(newWord)
        if problem == nil { newWord = "" }
    }

    private func delete(_ word: DictationWordItem) {
        problem = nil
        shortcuts.wordList.delete(id: word.id)
    }

    private func note(_ text: String, id: String, colour: Color = DS.Colour.secondary) -> some View {
        Text(text)
            .font(DS.Typo.meta)
            .lineSpacing(2)
            .foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .accessibilityIdentifier(id)
    }
}
