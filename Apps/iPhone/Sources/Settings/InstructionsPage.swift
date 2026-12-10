import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries → Summary instructions on the iPhone (`model-providers.md` D25, §8): the shared editor
/// (`SummaryInstructionsEditor`: "What to put in a summary", the text, the counter, the line hint, the footnote and
/// Reset to default) with Save at the top right. Save is disabled while the text is empty, over a limit, unchanged, or
/// the list can't be edited yet (D3a, `InstructionsDraft.canSave`); once saved the page closes. A refused save says why
/// and keeps the page. Going back without saving keeps what was saved.
struct InstructionsPage: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router

    var body: some View {
        if let ranking = env.ranking {
            InstructionsPageContent(ranking: ranking) {
                if router.path.last == .settingsPage(.summaryInstructions) { router.path.removeLast() }
            }
            .followsModelList(ranking)
        }
    }
}

private struct InstructionsPageContent: View {
    let ranking: ModelRanking
    let onSaved: () -> Void

    @State private var text = ""
    /// What the page last loaded from the ranking (nil before it appeared): while the text is still that, it follows a
    /// newer saved text (`InstructionsDraft.following`).
    @State private var loaded: String?
    @State private var refusal: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SummaryInstructionsEditor(text: $text)
                if let refusal {
                    AmberNote(text: refusal)
                        .accessibilityIdentifier(AX.Summaries.listFull)
                }
            }
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.instructionsPage)
        .navigationTitle(SummaryCopy.instructionsTitle)
        .inlineNavigationTitle()
        .screenBackground()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(SummaryCopy.save, action: save)
                    .disabled(!InstructionsDraft.canSave(text, saved: ranking.promptEditorText,
                                                         canEdit: ranking.editable))
                    .accessibilityIdentifier(AX.Summaries.instructionsSave)
            }
        }
        .onAppear {
            // Once: coming back from the keyboard or a sheet keeps what is being typed.
            guard loaded == nil else { return }
            loaded = ranking.promptEditorText
            text = ranking.promptEditorText
        }
        // The list arriving from iCloud, or another device's edit, while nothing was typed: show the new text.
        .onChange(of: ranking.promptEditorText) { _, saved in
            guard let baseline = loaded else { return }
            let next = InstructionsDraft.following(text: text, loaded: baseline, saved: saved)
            text = next.text
            loaded = next.loaded
        }
    }

    private func save() {
        switch ranking.setPrompt(text) {
        case .saved: onSaved()
        case .listFull: refusal = SummaryCopy.listFull
        case .notNow: refusal = SummaryCopy.listLoading
        }
    }
}
