import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The summary instructions (`model-providers.md` D25, §8): "What to put in a summary", one paragraph the user can
/// write, synced with the list. The editor itself: the label, the text, the counter ("250 of 1,000", in amber over the
/// limit), "Use at most 20 lines." in amber past 20 lines, the footnote and Reset to Default (which fills in the
/// default text; saving it stores the default). Saving is its host's: the Mac's sheet (`SummaryInstructionsSheet`)
/// and the iPhone's page, each with Save disabled unless `InstructionsDraft.canSave`.
struct SummaryInstructionsEditor: View {
    @Binding var text: String

    private let copy = SummaryCopy()

    #if os(macOS)
    /// Eight lines of body text on the Mac.
    private static let editorHeight: CGFloat = 8 * 17 + 12
    #else
    private static let editorHeight: CGFloat = 220
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(SummaryCopy.instructionsRow)
                .font(DS.Typo.rowTitle)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityHidden(true)
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: Self.editorHeight)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.fieldFill)
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(DS.Colour.divider, lineWidth: 1)
                        }
                }
                .accessibilityLabel(SummaryCopy.instructionsRow)
                .accessibilityIdentifier(AX.Summaries.instructionsEditor)
            HStack(alignment: .firstTextBaseline) {
                if InstructionsDraft.hasTooManyLines(text) {
                    Text(SummaryCopy.instructionsLineHint)
                        .foregroundStyle(DS.Colour.warningText)
                        .accessibilityIdentifier(AX.Summaries.instructionsLineHint)
                }
                Spacer(minLength: 8)
                Text(InstructionsDraft.count(text))
                    .monospacedDigit()
                    .foregroundStyle(InstructionsDraft.isTooLong(text) ? DS.Colour.warningText : DS.Colour.secondary)
                    .accessibilityIdentifier(AX.Summaries.instructionsCount)
            }
            .font(DS.Typo.meta)
            Text(SummaryCopy.instructionsFootnote)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(copy.resetToDefault) { text = SummaryPrompts.defaultGuidance }
                .disabled(SummaryPrompts.cleanGuidance(text) == SummaryPrompts.defaultGuidance)
                .accessibilityIdentifier(AX.Summaries.instructionsReset)
        }
    }
}

/// The Mac's "Summary instructions" sheet: the editor with Cancel (Esc) and Save. Save is disabled while the text is
/// empty, over a limit, unchanged, or the list can't be edited yet (D3a); a refused save says why and keeps the sheet.
/// An untouched text follows a newer saved one (`InstructionsDraft.following`).
struct SummaryInstructionsSheet: View {
    let ranking: ModelRanking
    let onClose: () -> Void

    @State private var text = ""
    /// What the editor last loaded from the ranking: while the text is still that, it follows a newer saved text.
    @State private var loaded = ""
    @State private var refusal: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(SummaryCopy.instructionsTitle)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            SummaryInstructionsEditor(text: $text)
            if let refusal {
                Text(refusal)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Summaries.listFull)
            }
            HStack {
                Spacer()
                Button(SummaryCopy.cancel, action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(AX.Summaries.instructionsCancel)
                Button(SummaryCopy.save, action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!InstructionsDraft.canSave(text, saved: ranking.promptEditorText,
                                                         canEdit: ranking.editable))
                    .accessibilityIdentifier(AX.Summaries.instructionsSave)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            loaded = ranking.promptEditorText
            text = loaded
        }
        // The list arriving from iCloud, or another device's edit, while nothing was typed: show the new text.
        .onChange(of: ranking.promptEditorText) { _, saved in
            (text, loaded) = InstructionsDraft.following(text: text, loaded: loaded, saved: saved)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.instructionsSheet)
    }

    private func save() {
        switch ranking.setPrompt(text) {
        case .saved: onClose()
        case .listFull: refusal = SummaryCopy.listFull
        case .notNow: refusal = SummaryCopy.listLoading
        }
    }
}
