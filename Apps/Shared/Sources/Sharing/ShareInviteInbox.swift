import Foundation
import Observation
import TranscribeCore
import TranscribeKit

/// Invitations waiting for the user (`sharing-ui.md` "Recipient screens"): the iPhone's scene delegate (a link opened
/// while the app runs, or a cold launch through `connectionOptions.cloudKitShareMetadata`) and the Mac's app delegate
/// put one here, and so does `TRANSCRIBE_SHARE_INVITE` in UI-test runs. The root's `.sharingPrompts()` shows
/// `AcceptShareSheet` for it once the app has launched (`AppEnvironment.isLaunched`); accepting asks first, since it
/// puts another person's recordings on every device of the user's Apple Account. Static, so the delegates reach it
/// before any view or environment exists. Never logs the invitation: the owner's name and the link are personal.
@MainActor @Observable
final class ShareInviteInbox {
    static let shared = ShareInviteInbox()

    struct Pending: Identifiable {
        let id = UUID()
        let invitation: ShareInvitation
    }

    /// The accept that went through last, for the root: it goes to that sender and says where the recordings are.
    struct Accepted: Identifiable, Equatable {
        let id = UUID()
        let ownerKey: String
        let name: String
    }

    /// The invitation the accept sheet asks about; a newer one replaces it.
    var pending: Pending?
    /// An invitation that could not be read (another app's share): "Couldn't accept" with the reason.
    var failure: ShareAcceptError?
    /// Set after an accept (from an invitation or a pasted link); the root navigates and shows the toast.
    var accepted: Accepted?

    /// Mac: brings Transcribe forward with its main window when an invitation arrives (activating alone does not open
    /// a closed `Window`). Set by the Mac app; nil on the iPhone, which the system has already brought forward.
    @ObservationIgnored static var onReceive: (@MainActor () -> Void)?

    func receive(_ invitation: ShareInvitation) {
        pending = Pending(invitation: invitation)
        Self.onReceive?()
    }

    func refuse(_ error: ShareAcceptError) {
        failure = error
        Self.onReceive?()
    }

    /// After `sharedWithMe.accept` from `AcceptShareSheet` (it fetches before it returns; a pasted link asks there
    /// too): the sender's name as their `info` record gave it, else the invitation's, else "someone". On the Mac the main window comes forward too
    /// (`onReceive`): a paste from the Settings window with the main window closed would otherwise leave nothing to
    /// navigate or show the toast; the root's `.sharingPrompts()` reads `accepted` when that window appears.
    func didAccept(_ share: AcceptedShare, shared: SharedWithMeCoordinator, invitedBy: String?) {
        let ownerKey = share.zone.ownerKey
        let sent = shared.senders().first { $0.ownerKey == ownerKey }?.senderName
        let name = [sent, invitedBy].compactMap { $0?.isEmpty == false ? $0 : nil }.first
            ?? SharingCopy.someone.lowercased()
        accepted = Accepted(ownerKey: ownerKey, name: name)
        Self.onReceive?()
    }
}
