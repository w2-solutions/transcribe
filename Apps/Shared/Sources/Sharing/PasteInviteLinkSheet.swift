import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Paste Invite Link (`sharing-ui.md` "Recipient screens"), from Settings → Sharing: the fallback for a link that does
/// not open Transcribe by itself (a Developer ID Mac app may never get it). A field and a Paste button; Continue is
/// enabled once the field holds anything, and reads the link's invitation (`sharedWithMe.invitation(forLink:)`, which
/// finds the link in the text and accepts nothing). The sheet then asks "Accept shared recordings?" in place
/// (`AcceptShareSheet`), as for an invitation from the system (`sharing-ui.md` "Decisions": accepting asks first for
/// both entry points; Return never accepts; final review). Errors reading the link show under the field; after an
/// accept the sheet closes and the root goes to that sender.
struct PasteInviteLinkSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isReading = false
    @State private var error: ShareAcceptError?
    /// The link's invitation, once read: the sheet asks about it.
    @State private var invitation: ShareInvitation?
    @FocusState private var focused: Bool

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if let invitation {
            AcceptShareSheet(invitation: invitation)
        } else {
            linkForm
        }
    }

    private var linkForm: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(SharingCopy.inviteLinkField, text: $text, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($focused)
                        .autocorrectionDisabled()
                        .inputCapitalization(.never)
                        .accessibilityIdentifier(AX.Sharing.pasteField)
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { text = first; error = nil }
                    }
                    .accessibilityIdentifier(AX.Sharing.pasteButton)
                } header: {
                    Text(SharingCopy.inviteLinkField)
                }
                if isReading {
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
                        .disabled(isReading)
                        .accessibilityIdentifier(AX.Sharing.pasteCancel)
                }
                // Continue only reads the link (Return may press it on the Mac): the accept sheet that follows asks,
                // and there Return never accepts.
                ToolbarItem(placement: .confirmationAction) {
                    Button(SharingCopy.pasteContinue, action: readLink)
                        .disabled(!hasText || isReading || env.sharedWithMe == nil)
                        .accessibilityIdentifier(AX.Sharing.pasteContinue)
                }
            }
            .macSheetIdentifier(AX.Sharing.pasteSheet)
        }
        .accessibilityIdentifier(AX.Sharing.pasteSheet)
        .interactiveDismissDisabled(isReading)
        .sheetSizing(minWidth: 440, minHeight: 300)
        .onAppear { focused = true }
    }

    private func readLink() {
        guard hasText, !isReading, let shared = env.sharedWithMe else { return }
        isReading = true
        error = nil
        Task {
            do {
                invitation = try await shared.invitation(forLink: text)
            } catch {
                self.error = (error as? ShareAcceptError) ?? .offline
            }
            isReading = false
        }
    }
}
