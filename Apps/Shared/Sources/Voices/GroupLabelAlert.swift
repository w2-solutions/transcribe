import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// "Label this group" (voice sample groups §7), used by the person page (`PersonView`). Moved out of the old Voice
// profile (`VoiceDetailView`) when the swap removed it (2026-12-16, tranche 3.1).

/// The sound group being labelled: the ref captured when Label or Edit was pressed (the store checks it is still the
/// group drawn), and the label it showed then.
struct GroupLabelEditor: Identifiable, Equatable {
    let id = UUID()
    let ref: SampleGroupRef
    /// The shown label's text, "" for an unlabelled group.
    let text: String
    let isLabelled: Bool
}

extension View {
    /// "Label this group" (voice sample groups §7), an alert with a text field: the label field (cut to
    /// `GroupLabelText.maxLength` while typing), Save, Remove Label (only when the group is labelled) and Cancel.
    func groupLabelAlert(editor: Binding<GroupLabelEditor?>, voiceName: String,
                         onSave: @escaping (GroupLabelEditor, String) -> Void,
                         onRemove: @escaping (GroupLabelEditor) -> Void) -> some View {
        modifier(GroupLabelAlert(editor: editor, voiceName: voiceName, onSave: onSave, onRemove: onRemove))
    }
}

private struct GroupLabelAlert: ViewModifier {
    @Binding var editor: GroupLabelEditor?
    let voiceName: String
    let onSave: (GroupLabelEditor, String) -> Void
    let onRemove: (GroupLabelEditor) -> Void
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .alert("Label this group", isPresented: Binding(get: { editor != nil }, set: { if !$0 { editor = nil } })) {
                TextField("Label", text: $text)
                    .inputCapitalization(.sentences)
                    .accessibilityIdentifier(AX.VoiceDetail.GroupLabel.field)
                Button("Save") {
                    if let current = editor { onSave(current, text) }
                    editor = nil
                }
                .accessibilityIdentifier(AX.VoiceDetail.GroupLabel.save)
                if editor?.isLabelled == true {
                    Button("Remove Label", role: .destructive) {
                        if let current = editor { onRemove(current) }
                        editor = nil
                    }
                    .accessibilityIdentifier(AX.VoiceDetail.GroupLabel.remove)
                }
                Button("Cancel", role: .cancel) { editor = nil }
                    .accessibilityIdentifier(AX.VoiceDetail.GroupLabel.cancel)
            } message: {
                Text("A name just for you, like Close, Far or On speaker. It doesn't change how \(voiceName) is recognised.")
            }
            .onChange(of: editor?.id) { _, _ in text = editor?.text ?? "" }
            .onChange(of: text) { _, new in
                if new.count > GroupLabelText.maxLength { text = String(new.prefix(GroupLabelText.maxLength)) }
            }
    }
}
