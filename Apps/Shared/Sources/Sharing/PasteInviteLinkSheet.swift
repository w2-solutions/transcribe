import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Paste Invite Link (`sharing-ui.md` "Recipient screens"), from Settings → Sharing: the fallback for a link that does
/// not open Transcribe by itself (a Developer ID Mac app may never get it). A field and a Paste button; Accept is
/// enabled once the field holds anything, and runs `sharedWithMe.acceptLink` (which finds the link in the text, reads
/// its invitation and accepts it, then fetches). Opening the sheet is the user's own choice to accept a link they
/// pasted, so there is no second question. Errors show under the field; after an accept the sheet closes and the
/// root goes to that sender.
struct PasteInviteLinkSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isAccepting = false
    @State private var error: ShareAcceptError?
    @FocusState private var focused: Bool

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(SharingCopy.inviteLinkField, text: $text, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($focused)
                        .autocorrectionDisabled()
                        .inputCapitalization(.never)
                        .onSubmit(accept)
                        .accessibilityIdentifier(AX.Sharing.pasteField)
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { text = first; error = nil }
                    }
                    .accessibilityIdentifier(AX.Sharing.pasteButton)
                } header: {
                    Text(SharingCopy.inviteLinkField)
                }
                if isAccepting {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier(AX.Sharing.acceptSpinner)
                }
                if let error {
                    AcceptErrorText(error: error)
                        .accessibilityIdentifier(AX.Sharing.pasteError)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(SharingCopy.pasteTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SharingCopy.cancel) { dismiss() }
                        .disabled(isAccepting)
                        .accessibilityIdentifier(AX.Sharing.pasteCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(SharingCopy.accept, action: accept)
                        .disabled(!hasText || isAccepting || env.sharedWithMe == nil)
                        .accessibilityIdentifier(AX.Sharing.pasteAccept)
                }
            }
            .macSheetIdentifier(AX.Sharing.pasteSheet)
        }
        .accessibilityIdentifier(AX.Sharing.pasteSheet)
        .interactiveDismissDisabled(isAccepting)
        .sheetSizing(minWidth: 440, minHeight: 300)
        .onAppear { focused = true }
    }

    private func accept() {
        guard hasText, !isAccepting, let shared = env.sharedWithMe else { return }
        isAccepting = true
        error = nil
        Task {
            do {
                let share = try await shared.acceptLink(text)
                ShareInviteInbox.shared.didAccept(share, shared: shared, invitedBy: nil)
                isAccepting = false
                dismiss()
            } catch {
                self.error = (error as? ShareAcceptError) ?? .offline
                isAccepting = false
            }
        }
    }
}
