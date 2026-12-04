import CloudKit
import Foundation
import TranscribeKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The system sharing UI for one person's zone-wide share (`sharing.md` "System sharing UI"), so app sources import no
/// CloudKit: they hand over the `SystemShareHandle` the transport gave them and get an `InviteOutcome` back.
///
/// - iOS: `UICloudSharingController(share:container:)` with `availablePermissions = [.allowPrivate, .allowReadOnly]`,
///   presented from the given view controller. It reports when it is dismissed.
/// - macOS: `NSSharingService(named: .cloudSharing)` with an `NSItemProvider` holding the share
///   (`registerCKShare(_:container:allowedSharingOptions:)`: specified recipients only, read-only).
/// - The outcome: `stoppedSharing` if the owner stopped sharing, else `saved` if the share was saved (people added or
///   changed), else `failed` if a save failed, else `cancelled`. A handle without a `CKShare` (a fake) is `failed`:
///   fake and UI-test runs use an in-app sheet instead (`sharing-ui.md`).
/// - Logs nothing: participants and links are personal.
@MainActor public final class CloudSharingPresenter {
    public nonisolated let containerIdentifier: String
    /// The delegates of presentations still open (the system holds them weakly).
    private var open: [ObjectIdentifier: AnyObject] = [:]

    public init(containerIdentifier: String = CloudKitTransport.containerIdentifier) {
        self.containerIdentifier = containerIdentifier
    }

    /// The outcome from what the UI reported.
    nonisolated static func outcome(saved: Bool, stopped: Bool, failed: Bool) -> InviteOutcome {
        if stopped { return .stoppedSharing }
        if saved { return .saved }
        return failed ? .failed : .cancelled
    }

    private func container() -> CKContainer? {
        guard AccountObserver.hasContainerEntitlement(containerIdentifier) else { return nil }
        return CKContainer(identifier: containerIdentifier)
    }

    #if os(iOS)
    /// Presents the system UI from `presenter` and returns when it is dismissed.
    public func present(_ handle: SystemShareHandle, from presenter: UIViewController) async -> InviteOutcome {
        guard let share = handle.platformHandle as? CKShare, let container = container() else { return .failed }
        return await withCheckedContinuation { (continuation: CheckedContinuation<InviteOutcome, Never>) in
            let delegate = PhoneDelegate()
            let key = ObjectIdentifier(delegate)
            delegate.finish = { [weak self] outcome in
                self?.open[key] = nil
                continuation.resume(returning: outcome)
            }
            open[key] = delegate
            let controller = ObservedSharingController(share: share, container: container)
            controller.availablePermissions = [.allowPrivate, .allowReadOnly]
            controller.delegate = delegate
            controller.onGone = { [weak delegate] in delegate?.done() }
            presenter.present(controller, animated: true)
        }
    }

    final class PhoneDelegate: NSObject, UICloudSharingControllerDelegate {
        var saved = false, stopped = false, failed = false
        var finish: ((InviteOutcome) -> Void)?

        func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: any Error) {
            failed = true
        }
        func itemTitle(for csc: UICloudSharingController) -> String? { CKShareCodec.shareTitle }
        func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) { saved = true }
        func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) { stopped = true }

        /// Once, when the controller is dismissed.
        func done() {
            let finish = self.finish
            self.finish = nil
            finish?(CloudSharingPresenter.outcome(saved: saved, stopped: stopped, failed: failed))
        }
    }

    /// Says when it is dismissed (not when the Messages or Mail sheet covers it).
    final class ObservedSharingController: UICloudSharingController {
        var onGone: (() -> Void)?
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if isBeingDismissed || presentingViewController == nil { onGone?() }
        }
    }
    #elseif os(macOS)
    /// Shows the system UI anchored to `anchor` (a popover from the button, or a window without one) and returns when
    /// it completes.
    public func present(_ handle: SystemShareHandle, anchor: NSView?) async -> InviteOutcome {
        guard let share = handle.platformHandle as? CKShare, let container = container(),
              let service = NSSharingService(named: .cloudSharing) else { return .failed }
        let provider = NSItemProvider()
        let options = CKAllowedSharingOptions(allowedParticipantPermissionOptions: .readOnly,
                                              allowedParticipantAccessOptions: .specifiedRecipientsOnly)
        options.allowsParticipantsToInviteOthers = false
        options.allowsAccessRequests = false
        provider.registerCKShare(share, container: container, allowedSharingOptions: options)
        guard service.canPerform(withItems: [provider]) else { return .failed }
        return await withCheckedContinuation { (continuation: CheckedContinuation<InviteOutcome, Never>) in
            let delegate = MacDelegate(anchor: anchor)
            let key = ObjectIdentifier(delegate)
            delegate.finish = { [weak self] outcome in
                self?.open[key] = nil
                continuation.resume(returning: outcome)
            }
            open[key] = delegate
            service.delegate = delegate
            service.perform(withItems: [provider])
        }
    }

    final class MacDelegate: NSObject, NSCloudSharingServiceDelegate {
        weak var anchor: NSView?
        var saved = false, stopped = false
        var finish: ((InviteOutcome) -> Void)?

        init(anchor: NSView?) { self.anchor = anchor }

        func sharingService(_ sharingService: NSSharingService, didCompleteForItems items: [Any], error: (any Error)?) {
            let finish = self.finish
            self.finish = nil
            finish?(CloudSharingPresenter.outcome(saved: saved, stopped: stopped, failed: error != nil))
        }

        func options(for cloudKitSharingService: NSSharingService, share provider: NSItemProvider) -> NSSharingService.CloudKitOptions {
            [.allowPrivate, .allowReadOnly]
        }

        func sharingService(_ sharingService: NSSharingService, didSave share: CKShare) { saved = true }
        func sharingService(_ sharingService: NSSharingService, didStopSharing share: CKShare) { stopped = true }

        func anchoringView(for sharingService: NSSharingService, showRelativeTo positioningRect: UnsafeMutablePointer<NSRect>,
                           preferredEdge: UnsafeMutablePointer<NSRectEdge>) -> NSView? {
            guard let anchor else { return nil }
            positioningRect.pointee = anchor.bounds
            preferredEdge.pointee = .minY
            return anchor
        }
    }
    #endif
}
