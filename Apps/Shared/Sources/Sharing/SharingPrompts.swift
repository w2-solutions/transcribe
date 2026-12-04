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
/// - shared copies that went (`Router.dropGoneShared`): their screens close; only a server signal that took a copy on
///   screen says why (`announceWithdrawal`, M25), and its audio stops.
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
        // Removals that came while no root was mounted (the Mac fetches with no window open) concern no screen.
        .onAppear { _ = env.sharedWithMe?.takeRemovals() }
        .onChange(of: env.sharedWithMe?.revision) { _, _ in
            guard let shared = env.sharedWithMe else { return }
            announceWithdrawal(shared)
            router.dropGoneShared(live: Set(shared.copies().map(\.key)), hasSenders: shared.hasSenders)
        }
    }

    /// A server signal took a copy that is on screen (`sharing-ui.md` "Withdrawn"): the root says why: on the iPhone
    /// a toast ("Sam stopped sharing “Weekly sync”."), on the Mac the detail column in place ("Sam stopped sharing
    /// this recording."), or a toast when the whole sender went (the sidebar falls back to All Recordings). Its audio
    /// has already stopped: the coordinator's file delete unloads the player (`onAudioFilesDeleted`). Removals of
    /// copies not on screen, or back since (`takeRemovals` keeps only copies still gone), are dropped quietly, as is
    /// any other disappearance (the user's own Stop Receiving has its own words; an account switch says nothing).
    private func announceWithdrawal(_ shared: SharedWithMeCoordinator) {
        let removals = shared.takeRemovals()
        let open = SharedTranscriptCommands.onScreen()
        guard !removals.isEmpty,
              let (removal, key) = SharedTranscriptModel.removal(of: Set(open.keys), in: removals) else { return }
        let title = open[key] ?? ""
        #if os(macOS)
        if !removal.wholeSender {
            SharingNavigation.shared.withdrawnHere = .init(
                key: key, ownerKey: removal.ownerKey,
                text: SharedTranscriptModel.withdrawalNotice(removal, title: title, inPlace: true))
            return
        }
        #endif
        SharingNavigation.shared.showWithdrawn(SharedTranscriptModel.withdrawalNotice(removal, title: title))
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
