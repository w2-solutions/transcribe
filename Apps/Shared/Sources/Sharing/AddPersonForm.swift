import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Add Person (`sharing-ui.md` "Owner screens"): "Their name" (1 to 40 characters, trimmed; only the owner sees it), and
/// "Your name" only when no voice marked as the user has a name, then required. Create makes the person
/// (`ShareOwnerCoordinator.createPerson`) and hands the new id back for the invite step; nothing is sent before an
/// invite. Return creates when the form is valid; Esc and Cancel close it.
struct AddPersonForm: View {
    let owner: ShareOwnerCoordinator
    /// The new person, after Create.
    let onCreated: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var senderName = ""
    @State private var errorText: String?
    @FocusState private var focused: Bool

    private var defaultSender: String? { owner.defaultSenderName() }
    private static let limit = LibraryStore.maxShareNameLength

    private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isValid: Bool {
        let n = trimmed(name), s = trimmed(senderName)
        guard !n.isEmpty, n.count <= Self.limit else { return false }
        return defaultSender != nil || (!s.isEmpty && s.count <= Self.limit)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(SharingCopy.theirName, text: $name)
                        .focused($focused)
                        .inputCapitalization(.words)
                        .autocorrectionDisabled()
                        .onSubmit(create)
                        .accessibilityIdentifier(AX.Sharing.AddPerson.name)
                } header: {
                    Text(SharingCopy.theirName)
                } footer: {
                    Text(SharingCopy.theirNameHelp)
                }
                if defaultSender == nil {
                    Section {
                        TextField(SharingCopy.yourName, text: $senderName)
                            .inputCapitalization(.words)
                            .autocorrectionDisabled()
                            .onSubmit(create)
                            .accessibilityIdentifier(AX.Sharing.AddPerson.senderName)
                    } header: {
                        Text(SharingCopy.yourName)
                    } footer: {
                        Text(SharingCopy.yourNameHelp(trimmed(name).isEmpty ? nil : trimmed(name)))
                    }
                }
                if let errorText {
                    Text(errorText)
                        .foregroundStyle(DS.Colour.destructive)
                        .accessibilityIdentifier(AX.Sharing.AddPerson.error)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(SharingCopy.addPersonTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SharingCopy.cancel) { dismiss() }
                        .accessibilityIdentifier(AX.Sharing.AddPerson.cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(SharingCopy.create, action: create)
                        .disabled(!isValid)
                        .accessibilityIdentifier(AX.Sharing.AddPerson.create)
                }
            }
            .macSheetIdentifier(AX.Sharing.AddPerson.sheet)
        }
        .accessibilityIdentifier(AX.Sharing.AddPerson.sheet)
        .sheetSizing(minWidth: 420, minHeight: 320)
        .onAppear { focused = true }
    }

    private func create() {
        guard isValid else {
            let n = trimmed(name), s = trimmed(senderName)
            if n.count > Self.limit || s.count > Self.limit { errorText = SharingCopy.nameTooLong(Self.limit) }
            return
        }
        do {
            let id = try owner.createPerson(label: name, senderName: defaultSender ?? senderName)
            dismiss()
            onCreated(id)
        } catch {
            errorText = SharingCopy.nameTooLong(Self.limit)
        }
    }
}
