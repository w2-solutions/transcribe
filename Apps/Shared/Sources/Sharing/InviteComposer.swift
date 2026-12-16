import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
#if os(iOS)
import MessageUI
import UIKit
#elseif os(macOS)
import AppKit
#endif
#if DEBUG
import TranscribeFakes
#endif

/// What Messages or Mail did with the invite.
enum InviteComposeResult: Equatable {
    case sent, cancelled
    /// Neither can send from here: the caller copies the message instead.
    case unavailable
}

/// Opens Messages or Mail with the invite already written (`contact-sharing-invite.md`): nothing is sent unless the user
/// sends it there. iPhone: `MFMessageComposeViewController` or `MFMailComposeViewController` from the topmost view
/// controller, or the system share sheet with the same text when this iPhone can't send that way. Mac:
/// `NSSharingService` (`composeMessage`, `composeEmail`). In UI-test runs with a fake sharing scenario, an in-app stand-in
/// (XCUITest cannot drive Messages).
@MainActor enum InviteComposer {
    static func present(channel: InviteChannel, to address: String, subject: String, body: String) async
        -> InviteComposeResult {
        #if DEBUG
        if FakeInvitePresenter.shared.desk != nil {
            return await FakeInviteComposer.shared.present(to: address, body: body)
        }
        #endif
        #if os(iOS)
        return await PhoneInviteComposer.present(channel: channel, to: address, subject: subject, body: body)
        #else
        return await MacInviteComposer.present(channel: channel, to: address, subject: subject, body: body)
        #endif
    }
}

/// The clipboard, for Copy Invite Link and a message no app here can send.
@MainActor enum InviteClipboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

#if os(iOS)
/// Messages, Mail or the share sheet over whatever is on top (the share sheet itself). Kept alive while shown.
@MainActor final class PhoneInviteComposer: NSObject {
    private static var active: PhoneInviteComposer?
    private var continuation: CheckedContinuation<InviteComposeResult, Never>?

    static func present(channel: InviteChannel, to address: String, subject: String, body: String) async
        -> InviteComposeResult {
        guard let top = topViewController() else { return .unavailable }
        let composer = PhoneInviteComposer()
        active?.finish(.cancelled)
        active = composer
        let result = await withCheckedContinuation { (c: CheckedContinuation<InviteComposeResult, Never>) in
            composer.continuation = c
            composer.show(channel: channel, to: address, subject: subject, body: body, from: top)
        }
        if active === composer { active = nil }
        return result
    }

    static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    private func show(channel: InviteChannel, to address: String, subject: String, body: String,
                      from top: UIViewController) {
        switch channel {
        case .messages where MFMessageComposeViewController.canSendText():
            let controller = MFMessageComposeViewController()
            controller.recipients = [address]
            controller.body = body
            controller.messageComposeDelegate = self
            top.present(controller, animated: true)
        case .mail where MFMailComposeViewController.canSendMail():
            let controller = MFMailComposeViewController()
            controller.setToRecipients([address])
            controller.setSubject(subject)
            controller.setMessageBody(body, isHTML: false)
            controller.mailComposeDelegate = self
            top.present(controller, animated: true)
        default:
            // No Messages or Mail set up: the system share sheet with the same text (the user picks how to send it).
            let controller = UIActivityViewController(activityItems: [body], applicationActivities: nil)
            controller.completionWithItemsHandler = { [weak self] _, completed, _, _ in
                MainActor.assumeIsolated { self?.finish(completed ? .sent : .cancelled) }
            }
            top.present(controller, animated: true)
        }
    }

    fileprivate func finish(_ result: InviteComposeResult) {
        let c = continuation
        continuation = nil
        c?.resume(returning: result)
    }
}

extension PhoneInviteComposer: MFMessageComposeViewControllerDelegate {
    nonisolated func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                                  didFinishWith result: MessageComposeResult) {
        MainActor.assumeIsolated {
            controller.dismiss(animated: true)
            finish(result == .sent ? .sent : .cancelled)
        }
    }
}

extension PhoneInviteComposer: MFMailComposeViewControllerDelegate {
    nonisolated func mailComposeController(_ controller: MFMailComposeViewController,
                                           didFinishWith result: MFMailComposeResult, error: (any Error)?) {
        MainActor.assumeIsolated {
            controller.dismiss(animated: true)
            finish(result == .sent ? .sent : .cancelled)
        }
    }
}
#elseif os(macOS)
/// Messages or Mail through `NSSharingService`, which opens the app with the message written. Kept alive while shown.
@MainActor final class MacInviteComposer: NSObject, NSSharingServiceDelegate {
    private static var active: MacInviteComposer?
    private var continuation: CheckedContinuation<InviteComposeResult, Never>?

    static func present(channel: InviteChannel, to address: String, subject: String, body: String) async
        -> InviteComposeResult {
        let name: NSSharingService.Name = channel == .messages ? .composeMessage : .composeEmail
        guard let service = NSSharingService(named: name), service.canPerform(withItems: [body]) else {
            return .unavailable
        }
        service.recipients = [address]
        if channel == .mail { service.subject = subject }
        let composer = MacInviteComposer()
        active?.finish(.cancelled)
        active = composer
        service.delegate = composer
        let result = await withCheckedContinuation { (c: CheckedContinuation<InviteComposeResult, Never>) in
            composer.continuation = c
            service.perform(withItems: [body])
        }
        if active === composer { active = nil }
        return result
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        MainActor.assumeIsolated { finish(.sent) }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any],
                                    error: any Error) {
        MainActor.assumeIsolated { finish(.cancelled) }
    }

    fileprivate func finish(_ result: InviteComposeResult) {
        let c = continuation
        continuation = nil
        c?.resume(returning: result)
    }
}
#endif

#if DEBUG
/// The stand-in for Messages or Mail in UI-test runs with a fake sharing scenario: an in-app sheet "Message (test)"
/// showing the recipient and the message, with Send and Cancel.
@MainActor @Observable final class FakeInviteComposer {
    static let shared = FakeInviteComposer()

    struct Request: Identifiable, Equatable {
        let id = UUID()
        let to: String
        let body: String
    }

    var request: Request?
    @ObservationIgnored private var continuation: CheckedContinuation<InviteComposeResult, Never>?

    func present(to address: String, body: String) async -> InviteComposeResult {
        finish(.cancelled)
        return await withCheckedContinuation { (c: CheckedContinuation<InviteComposeResult, Never>) in
            continuation = c
            request = Request(to: address, body: body)
        }
    }

    func choose(sent: Bool) {
        guard request != nil else { return }
        request = nil
        finish(sent ? .sent : .cancelled)
    }

    private func finish(_ result: InviteComposeResult) {
        let c = continuation
        continuation = nil
        c?.resume(returning: result)
    }
}

private struct FakeInviteComposerSheet: ViewModifier {
    @State private var composer = FakeInviteComposer.shared

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { composer.request }, set: { if $0 == nil { composer.choose(sent: false) } })) { r in
            VStack(alignment: .leading, spacing: 12) {
                Text(SharingCopy.inviteFakeComposerTitle).font(.headline)
                Text(r.to)
                    .foregroundStyle(DS.Colour.secondary)
                    .accessibilityIdentifier(AX.Invite.fakeComposerTo)
                    .staticTextOnMac()
                Text(r.body)
                    .font(DS.Typo.meta)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Invite.fakeComposerBody)
                    .staticTextOnMac()
                HStack {
                    Button(SharingCopy.cancel) { composer.choose(sent: false) }
                        .accessibilityIdentifier(AX.Invite.fakeComposerCancel)
                    Spacer()
                    Button(SharingCopy.inviteFakeComposerSend) { composer.choose(sent: true) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier(AX.Invite.fakeComposerSend)
                }
            }
            .padding(24)
            .sheetSizing(minWidth: 360, minHeight: 200)
            .presentationDetents([.medium])
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Invite.fakeComposer)
            .macSheetIdentifier(AX.Invite.fakeComposer)
        }
    }
}
#endif

extension View {
    /// The stand-in composer in DEBUG test runs; nothing otherwise.
    func fakeInviteComposer() -> some View {
        #if DEBUG
        modifier(FakeInviteComposerSheet())
        #else
        self
        #endif
    }
}
