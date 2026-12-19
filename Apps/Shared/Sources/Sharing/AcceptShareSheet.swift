import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// "Accept shared recordings?" (`sharing-ui.md` "Recipient screens"), the `AlwaysOnConsentSheet` pattern: accepting
/// puts another person's recordings on every device of the user's Apple Account, so it asks first, for an invitation
/// from the system and for `TRANSCRIBE_SHARE_INVITE` alike. Accept shows a spinner while `sharedWithMe.accept` runs
/// (it fetches before it returns), then closes and hands the result to the inbox, whose root goes to that sender.
/// The account's own share, or an invitation known to have ended (`ShareInvitation.refusal`), is said up front under
/// "Couldn't accept" with only Done. A refusal found while accepting shows under the message, with Accept still there
/// for a retry after a network error.
///
/// Return never accepts (Accept needs a click or a tap); Esc and swipe-down are Not Now.
struct AcceptShareSheet: View {
    let invitation: ShareInvitation
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var isAccepting = false
    @State private var error: ShareAcceptError?
    /// Medium first; at an accessibility text size the sheet opens at its full height, so the message is read whole.
    @State private var detent: PresentationDetent = .medium
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // The buttons sit under the scroll view as its bottom inset, so at any text size the message scrolls above
        // them and never runs under them (iPhone check, 2026-12-05).
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "person.2")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(DS.Colour.accent)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(DS.Colour.accent.opacity(0.12)))
                    .accessibilityHidden(true)
                if let refusal = invitation.refusal {
                    // The account's own share, or an invitation known to have ended: said up front, nothing to accept.
                    Text(SharingCopy.couldntAccept)
                        .font(DS.Typo.panelTitle)
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)
                        .accessibilityAddTraits(.isHeader)
                    Text(SharingCopy.acceptError(refusal))
                        .font(DS.Typo.subheadline)
                        .foregroundStyle(DS.Colour.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                        .accessibilityIdentifier(AX.Sharing.acceptError)
                        .staticTextOnMac()
                } else {
                    Text(SharingCopy.acceptTitle)
                        .font(DS.Typo.panelTitle)
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)
                        .accessibilityAddTraits(.isHeader)
                    Text(SharingCopy.acceptMessage(invitation.ownerName))
                        .font(DS.Typo.subheadline)
                        .foregroundStyle(DS.Colour.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                        .accessibilityIdentifier(AX.Sharing.acceptMessage)
                        .staticTextOnMac()
                    if let error {
                        AcceptErrorText(error: error)
                            .padding(.top, 14)
                            .accessibilityIdentifier(AX.Sharing.acceptError)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear { if dynamicTypeSize.isAccessibilitySize { detent = .large } }
        .interactiveDismissDisabled(isAccepting)
        .sheetSizing(minWidth: 440, minHeight: 360)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Sharing.acceptSheet)
    }

    /// Accept and Not Now; for an invitation refused up front, only a button that closes the sheet.
    @ViewBuilder private var buttons: some View {
        VStack(spacing: 0) {
            if invitation.refusal != nil {
                PrimaryButton(SharingCopy.done) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .padding(.top, 8)
                    .accessibilityIdentifier(AX.Sharing.acceptClose)
            } else {
                if isAccepting {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                        .accessibilityIdentifier(AX.Sharing.acceptSpinner)
                } else {
                    PrimaryButton(SharingCopy.accept) { accept() }
                        .disabled(env.sharedWithMe == nil)
                        .padding(.top, 8)
                        .accessibilityIdentifier(AX.Sharing.acceptButton)
                }
                LinkButton(SharingCopy.notNow, font: .subheadline.weight(.semibold)) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isAccepting)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .accessibilityIdentifier(AX.Sharing.acceptNotNow)
            }
        }
        .padding(.horizontal, 24)
        // The Mac's sheet has no home-indicator inset: 24 pt under a lone Done, as at the sides, and 15 under Not Now,
        // which leaves 24 under its words (a 32 pt button around an 11 pt line).
        #if os(macOS)
        .padding(.bottom, invitation.refusal != nil ? 24 : 15)
        #else
        .padding(.bottom, 8)
        #endif
    }

    private func accept() {
        guard !isAccepting, let shared = env.sharedWithMe else { return }
        isAccepting = true
        error = nil
        Task {
            do {
                let share = try await shared.accept(invitation)
                ShareInviteInbox.shared.didAccept(share, shared: shared, invitedBy: invitation.ownerName)
                isAccepting = false
                dismiss()
            } catch {
                self.error = (error as? ShareAcceptError) ?? .offline
                isAccepting = false
            }
        }
    }
}

/// "Couldn't accept" over the reason, in the accept and paste sheets.
struct AcceptErrorText: View {
    let error: ShareAcceptError

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(SharingCopy.couldntAccept).font(DS.Typo.meta.weight(.semibold))
            Text(SharingCopy.acceptError(error)).font(DS.Typo.meta)
        }
        .foregroundStyle(DS.Colour.destructive)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .staticTextOnMac()
    }
}
