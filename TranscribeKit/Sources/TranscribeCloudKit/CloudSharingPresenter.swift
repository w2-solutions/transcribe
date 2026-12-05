import CloudKit
import Foundation
import os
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
///   changed), else `failed` if a save failed, else `cancelled` (also when the UI ended with the user's cancel,
///   `NSCocoaErrorDomain` / `NSUserCancelledError`). A handle without a `CKShare` (a fake) is `failed`: UI-test runs
///   with a fake sharing scenario use an in-app sheet instead (`sharing-ui.md`). The owner reads the participants
///   after any outcome but Stop Sharing, since the UI can add a person and report no save or an error.
/// - Logs only an error's domain and code (and its underlying error's), category `sharing`: never its description,
///   participants or links, which are personal.
@MainActor public final class CloudSharingPresenter {
    nonisolated static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "sharing")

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

    /// The outcome from what the UI reported, with the error it ended with: the user's cancel is no failure.
    nonisolated static func outcomeAtEnd(saved: Bool, stopped: Bool, error: (any Error)?) -> InviteOutcome {
        outcome(saved: saved, stopped: stopped, failed: error.map { !isUserCancel($0) } ?? false)
    }

    /// The error is the user cancelling (`NSCocoaErrorDomain` / `NSUserCancelledError`).
    nonisolated static func isUserCancel(_ error: any Error) -> Bool {
        let e = error as NSError
        return e.domain == NSCocoaErrorDomain && e.code == NSUserCancelledError
    }

    /// What may be logged of an error: its domain and code, and its underlying error's; never its description.
    nonisolated static func logCode(_ error: any Error) -> String {
        let e = error as NSError
        var out = "\(e.domain) \(e.code)"
        if let under = e.userInfo[NSUnderlyingErrorKey] as? NSError { out += " (underlying \(under.domain) \(under.code))" }
        return out
    }

    /// Whether a controller whose view just disappeared has left for good (so the wait ends): it is being dismissed,
    /// it was moved out of a parent, or it is no longer what its presenter presents (its presenter, or one further
    /// up, was dismissed with it). Not when a sheet it presented (Messages, Mail) covers it: it is still presented.
    nonisolated static func isGone(isBeingDismissed: Bool, isMovingFromParent: Bool, hasPresenter: Bool,
                                   isPresenterPresentingIt: Bool) -> Bool {
        isBeingDismissed || isMovingFromParent || !hasPresenter || !isPresenterPresentingIt
    }

    /// The view controller to present from: the topmost one presented above `start` (`next` gives what each
    /// presents), so a sheet already up never makes UIKit refuse the presentation.
    nonisolated static func topmost<T: AnyObject>(from start: T, next: (T) -> T?) -> T {
        var top = start
        while let above = next(top), above !== top { top = above }
        return top
    }

    private func container() -> CKContainer? {
        guard AccountObserver.hasContainerEntitlement(containerIdentifier) else { return nil }
        return CKContainer(identifier: containerIdentifier)
    }

    #if os(iOS)
    /// Presents the system UI from the topmost view controller above `presenter` (a sheet may be up) and returns when
    /// it is dismissed. Always returns: `.failed` when the presenter is not in a window or UIKit did not present the
    /// controller, and `.cancelled` (the controller dismissed) when the awaiting task is cancelled.
    public func present(_ handle: SystemShareHandle, from presenter: UIViewController) async -> InviteOutcome {
        guard let share = handle.platformHandle as? CKShare, let container = container() else { return .failed }
        let top = Self.topmost(from: presenter) { $0.presentedViewController.flatMap { $0.isBeingDismissed ? nil : $0 } }
        guard top.viewIfLoaded?.window != nil else { return .failed }
        let delegate = PhoneDelegate()
        let key = ObjectIdentifier(delegate)
        let controller = ObservedSharingController(share: share, container: container)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<InviteOutcome, Never>) in
                delegate.finish = { [weak self] outcome in
                    self?.open[key] = nil
                    continuation.resume(returning: outcome)
                }
                open[key] = delegate
                controller.availablePermissions = [.allowPrivate, .allowReadOnly]
                controller.delegate = delegate
                controller.onGone = { [weak delegate] in delegate?.done() }
                if Task.isCancelled { delegate.done(); return }
                top.present(controller, animated: true) { [weak controller, weak delegate] in
                    // UIKit refuses quietly (already presenting, no window): nothing would ever dismiss it.
                    if controller?.presentingViewController == nil { delegate?.failed = true; delegate?.done() }
                }
            }
        } onCancel: {
            Task { @MainActor in
                if controller.presentingViewController != nil { controller.dismiss(animated: true) }
                delegate.done()
            }
        }
    }

    final class PhoneDelegate: NSObject, UICloudSharingControllerDelegate {
        var saved = false, stopped = false, failed = false
        var finish: ((InviteOutcome) -> Void)?

        func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: any Error) {
            CloudSharingPresenter.log.notice("sharing UI: saving the share failed: \(CloudSharingPresenter.logCode(error), privacy: .public)")
            if !CloudSharingPresenter.isUserCancel(error) { failed = true }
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

    /// Says when it is gone for good (`isGone`), not when the Messages or Mail sheet covers it.
    final class ObservedSharingController: UICloudSharingController {
        var onGone: (() -> Void)?
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            let presenter = presentingViewController
            if CloudSharingPresenter.isGone(isBeingDismissed: isBeingDismissed, isMovingFromParent: isMovingFromParent,
                                            hasPresenter: presenter != nil,
                                            isPresenterPresentingIt: presenter?.presentedViewController === self) {
                onGone?()
            }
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
            if let error {
                CloudSharingPresenter.log.notice("sharing UI: ended with an error: \(CloudSharingPresenter.logCode(error), privacy: .public)")
            }
            let finish = self.finish
            self.finish = nil
            finish?(CloudSharingPresenter.outcomeAtEnd(saved: saved, stopped: stopped, error: error))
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
