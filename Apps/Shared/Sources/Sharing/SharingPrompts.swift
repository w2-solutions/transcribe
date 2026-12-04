import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Sharing's prompts at the app's root (`sharing-ui.md` "Removals that ask", "Recipient screens"), like
/// `.syncPrompts()`:
/// - removals the owner's coordinator holds (`ShareOwnerCoordinator.heldRemovals`: copies another device or an older
///   build would take from someone, or more than the brake allows), one person at a time. Stop Sharing confirms them,
///   Keep Sharing keeps them for this launch;
/// - an invitation waiting in `ShareInviteInbox` (`AcceptShareSheet`, once the app has launched), one that could not
///   be read ("Couldn't accept"), and after an accept the toast "Recordings from Sam appear under Shared with me." and
///   `onAccepted` (each app goes to that sender);
/// - shared copies that went (`Router.dropGoneShared`): their screens close as plain navigation, with no notice here.
struct SharingPrompts: ViewModifier {
    let onAccepted: (ShareInviteInbox.Accepted) -> Void
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var acceptedToast: String?

    func body(content: Content) -> some View {
        @Bindable var inbox = ShareInviteInbox.shared
        let held = heldPrompt()
        content.alert(held?.title ?? "", isPresented: Binding(get: { held != nil }, set: { _ in })) {
            if let held, let owner = env.sync?.sharing {
                Button(SharingCopy.stopSharing, role: .destructive) { owner.confirmRemovals(personID: held.personID) }
                    .accessibilityIdentifier(AX.Sharing.heldConfirm)
                Button(SharingCopy.keepSharing, role: .cancel) { owner.keepRemovals(personID: held.personID) }
                    .accessibilityIdentifier(AX.Sharing.heldKeep)
            }
        } message: {
            if let message = held?.message { Text(message) }
        }
        // An invitation waits until launch has finished (the coordinator's stores are open and its first fetch has
        // started); a run with no sharing (no share transport) never shows it.
        .sheet(item: Binding(get: { env.isLaunched && env.sharedWithMe != nil ? inbox.pending : nil },
                             set: { if $0 == nil { inbox.pending = nil } })) { pending in
            AcceptShareSheet(invitation: pending.invitation)
        }
        .alert(SharingCopy.couldntAccept, isPresented: Binding(get: { inbox.failure != nil },
                                                               set: { if !$0 { inbox.failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(inbox.failure.map(SharingCopy.acceptError) ?? "")
        }
        .toast(acceptedToast, systemImage: "checkmark", id: AX.Sharing.acceptedToast)
        .toast(SharingNavigation.shared.leftNotice, systemImage: "checkmark", id: AX.SharedWithMe.removedToast)
        // `initial`: a root that appears with an accept already waiting (the Mac's main window opened by the accept
        // itself, after a paste in the Settings window) still goes to the sender and shows the toast.
        .onChange(of: inbox.accepted, initial: true) { _, accepted in
            guard let accepted else { return }
            inbox.accepted = nil
            acceptedToast = nil
            Task {
                await Task.yield()
                acceptedToast = SharingCopy.accepted(accepted.name)
            }
            onAccepted(accepted)
        }
        .onChange(of: env.sharedWithMe?.revision) { _, _ in
            guard let shared = env.sharedWithMe else { return }
            router.dropGoneShared(live: Set(shared.copies().map(\.key)), hasSenders: shared.hasSenders)
        }
    }

    struct Held {
        let personID: UUID
        let title: String
        let message: String?
    }

    /// The first person (in people order) with held removals, and the words: the recording's title for one, the count
    /// for several.
    private func heldPrompt() -> Held? {
        guard let owner = env.sync?.sharing, !owner.heldRemovals.isEmpty else { return nil }
        for person in owner.people() {
            guard let ids = owner.heldRemovals[person.id], !ids.isEmpty else { continue }
            if ids.count == 1, let id = ids.first {
                let descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })
                let title = (try? env.container.mainContext.fetch(descriptor).first)?.displayTitle
                if let title {
                    return Held(personID: person.id, title: SharingCopy.heldOneTitle(title: title, name: person.label),
                                message: SharingCopy.heldOneMessage)
                }
            }
            return Held(personID: person.id, title: SharingCopy.heldTitle(count: ids.count, name: person.label),
                        message: SharingCopy.heldOneMessage)
        }
        return nil
    }
}

extension View {
    /// Sharing's prompts (held removals, accepting an invitation, closing the screens of copies that went), attached
    /// at each app's root. `onAccepted` goes to the sender an accept added.
    func sharingPrompts(onAccepted: @escaping (ShareInviteInbox.Accepted) -> Void = { _ in }) -> some View {
        modifier(SharingPrompts(onAccepted: onAccepted))
    }
}
