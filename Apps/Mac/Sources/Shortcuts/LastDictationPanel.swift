import SwiftUI
import TranscribeDesign
import TranscribeKit

/// Edit → Copy Last Dictation… (Mac only): the last dictation in an editable field, so a misheard word can be fixed
/// before it is copied. Copy (Return) puts the field's text on the clipboard with dictation's own markers (this Mac
/// only, transient) and closes the panel; Cancel (Esc) closes it without copying. Nothing in other apps is ever read.
///
/// When the text was changed, the fixes worth learning (`DictationWordList.fixes`) are learned once the user has agreed
/// (`FixLearning`). The first time there is one and the user has never been asked, the panel asks first; either answer
/// copies, and only Learn from Fixes learns and turns learning on. As with the always-on consent, Return never chooses
/// Learn from Fixes (it has no keyboard shortcut and the field is disabled while asking) and Esc is Not Now.
///
/// Beside the buttons (glass build of 2026-12-19, board M-MenuBar): "Word list…", which opens Settings → Dictation
/// where the list and the switch are, and whether "Learn from my fixes" is on, so the user knows before copying
/// whether a fix will be learned. The panel stays open behind Settings.
struct LastDictationPanel: View {
    static let windowID = "lastDictation"
    static let width: CGFloat = 460
    static let wordList = "Word list…"
    static let learningOn = "Learn from my fixes is on"
    static let learningOff = "Learn from my fixes is off"

    @Environment(MacShortcuts.self) private var shortcuts
    @Environment(\.dismissWindow) private var dismissWindow
    /// The dictation as delivered, which the fixes are measured against.
    @State private var dictated = ""
    @State private var text = ""
    /// The fixes waiting for the consent's answer; nil while editing.
    @State private var asking: [DictationFix]?
    /// Copy has run: a second Return (the field's submit and the default button can both see one) does nothing.
    @State private var finished = false
    @FocusState private var fieldFocused: Bool

    private var canCopy: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(DictationWordsCopy.panelTitle, text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...12)
                .focused($fieldFocused)
                .disabled(asking != nil)
                .onSubmit { copy() }
                .accessibilityIdentifier(AX.DictationWords.panelText)
            if let fixes = asking {
                consent(fixes)
            } else {
                Text(DictationWordsCopy.panelHint)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.DictationWords.panelHint)
                HStack {
                    Button(Self.wordList) { shortcuts.showShortcutSettings() }
                        .buttonStyle(.link)
                        .accessibilityIdentifier(AX.MacMenus.lastDictationWordList)
                    Text(shortcuts.settings.learnFromFixes ? Self.learningOn : Self.learningOff)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                        .accessibilityIdentifier(AX.MacMenus.lastDictationLearning)
                    Spacer()
                    Button(DictationWordsCopy.cancel) { close() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier(AX.DictationWords.panelCancel)
                    Button(DictationWordsCopy.copy) { copy() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canCopy)
                        .accessibilityIdentifier(AX.DictationWords.panelCopy)
                }
            }
        }
        .padding(20)
        .frame(width: Self.width)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.DictationWords.panel)
        .onAppear { load() }
        .onChange(of: shortcuts.dictation.lastText) { _, newer in
            // A newer dictation replaces the text only while it is unedited.
            guard let newer, asking == nil, text == dictated else { return }
            dictated = newer
            text = newer
        }
    }

    private func consent(_ fixes: [DictationFix]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(DictationWordsCopy.consentTitle)
                .font(DS.Typo.headline)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            Text(DictationWordsCopy.consentBody)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(DictationWordsCopy.consentNotNow) { answer(learn: false, fixes) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(AX.DictationWords.consentNotNow)
                Button(DictationWordsCopy.consentLearn) { answer(learn: true, fixes) }
                    .accessibilityIdentifier(AX.DictationWords.consentLearn)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.DictationWords.consent)
    }

    private func load() {
        let last = shortcuts.dictation.lastText ?? ""
        dictated = last
        text = last
        fieldFocused = true
    }

    /// Copy (or Return): copies and learns, copies only, or asks first (`FixLearning`).
    private func copy() {
        guard !finished, asking == nil, canCopy else { return }
        let fixes = shortcuts.wordList.fixes(dictated: dictated, corrected: text)
        let settings = shortcuts.settings
        switch FixLearning.decide(hasFixes: !fixes.isEmpty, learningOn: settings.learnFromFixes,
                                  asked: settings.askedLearnFromFixes) {
        case .copyOnly: finish(learning: [])
        case .learn: finish(learning: fixes)
        case .ask: asking = fixes
        }
    }

    /// Learn from Fixes or Not Now: the answer is kept for this Mac, and either copies.
    private func answer(learn: Bool, _ fixes: [DictationFix]) {
        shortcuts.settings.answerLearning(learn)
        finish(learning: learn ? fixes : [])
    }

    private func finish(learning fixes: [DictationFix]) {
        guard !finished else { return }
        finished = true
        shortcuts.copyCorrectedDictation(text, learning: fixes)
        close()
    }

    private func close() { dismissWindow(id: Self.windowID) }
}
