import SwiftUI
import TranscribeCloudKit
import TranscribeCore
import TranscribeDesign
import TranscribeKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
#if DEBUG
import TranscribeFakes
#endif

/// Shows the invitation UI for a person's share and says what the owner did there (`sharing-ui.md` "Invitations go
/// through `ShareInvitePresenting`"): the system's (`CloudSharingPresenter`, in `TranscribeCloudKit`, so this file
/// imports no CloudKit), or, in UI-test runs with a fake sharing scenario, an in-app sheet (XCUITest cannot drive the
/// system UI).
@MainActor protocol ShareInvitePresenting {
    func present(_ handle: SystemShareHandle, personName: String) async -> InviteOutcome
}

@MainActor enum ShareInvite {
    /// The presenter this run uses: the fake sheet when a fake sharing scenario is running, else the system's.
    static var presenter: any ShareInvitePresenting {
        #if DEBUG
        if FakeInvitePresenter.shared.desk != nil { return FakeInvitePresenter.shared }
        #endif
        return SystemInvitePresenter()
    }
}

/// The system sharing UI: `UICloudSharingController` from the topmost view controller on the iPhone,
/// `NSSharingService(.cloudSharing)` on the Mac (a window of its own: no anchor).
@MainActor struct SystemInvitePresenter: ShareInvitePresenting {
    func present(_ handle: SystemShareHandle, personName: String) async -> InviteOutcome {
        let presenter = CloudSharingPresenter()
        #if os(iOS)
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        guard let root = window?.rootViewController else { return .failed }
        return await presenter.present(handle, from: root)
        #else
        return await presenter.present(handle, anchor: nil)
        #endif
    }
}

#if DEBUG
/// The fake invitation (UI-test runs with `TRANSCRIBE_SHARING`; a plain fake-engine run has no sharing): an in-app
/// sheet "Invite (test)" with Send Invite, Send and Accept and Cancel, which invites (and accepts for) the person's
/// account in the fake cloud through the scenario's `FakeInviteDesk`, and reports `saved` or `cancelled` as the system
/// UI would.
@MainActor @Observable final class FakeInvitePresenter: ShareInvitePresenting {
    static let shared = FakeInvitePresenter()

    struct Request: Identifiable, Equatable {
        let zoneName: String
        let personName: String
        var id: String { zoneName }
    }

    /// Set by `Composition` for a fake sharing scenario.
    @ObservationIgnored var desk: FakeInviteDesk?
    var request: Request?
    @ObservationIgnored private var continuation: CheckedContinuation<InviteOutcome, Never>?

    func present(_ handle: SystemShareHandle, personName: String) async -> InviteOutcome {
        finish(.cancelled)
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            request = Request(zoneName: handle.zoneName, personName: personName)
        }
    }

    enum Choice { case send, sendAndAccept, cancel }

    func choose(_ choice: Choice) {
        guard let request else { return }
        self.request = nil
        guard choice != .cancel, let desk else { finish(.cancelled); return }
        Task {
            await desk.invite(zoneName: request.zoneName, accept: choice == .sendAndAccept)
            finish(.saved)
        }
    }

    private func finish(_ outcome: InviteOutcome) {
        let c = continuation
        continuation = nil
        c?.resume(returning: outcome)
    }
}

/// The fake invitation sheet, attached where an invitation starts (the person detail).
private struct FakeInviteSheet: ViewModifier {
    @State private var presenter = FakeInvitePresenter.shared

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { presenter.request }, set: { if $0 == nil { presenter.choose(.cancel) } })) { r in
            VStack(alignment: .leading, spacing: 16) {
                Text(SharingCopy.fakeInviteTitle).font(.headline)
                Text(r.personName).foregroundStyle(DS.Colour.secondary)
                HStack {
                    Button(SharingCopy.cancel) { presenter.choose(.cancel) }
                        .accessibilityIdentifier(AX.Sharing.fakeInviteCancel)
                    Spacer()
                    Button(SharingCopy.fakeSend) { presenter.choose(.send) }
                        .accessibilityIdentifier(AX.Sharing.fakeInviteSend)
                    Button(SharingCopy.fakeSendAndAccept) { presenter.choose(.sendAndAccept) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier(AX.Sharing.fakeInviteSendAndAccept)
                }
            }
            .padding(24)
            .sheetSizing(minWidth: 360, minHeight: 160)
            .presentationDetents([.medium])
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Sharing.fakeInviteSheet)
            .macSheetIdentifier(AX.Sharing.fakeInviteSheet)
        }
    }
}
#endif

extension View {
    /// The fake invitation sheet in DEBUG test runs; nothing otherwise.
    func fakeInviteSheet() -> some View {
        #if DEBUG
        modifier(FakeInviteSheet())
        #else
        self
        #endif
    }
}
