import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeKit

/// Sharing's prompts at the app's root (`sharing-ui.md` "Removals that ask"), like `.syncPrompts()`: removals the
/// owner's coordinator holds (`ShareOwnerCoordinator.heldRemovals`: copies another device or an older build would take
/// from someone, or more than the brake allows), one person at a time. Stop Sharing confirms them, Keep Sharing keeps
/// them for this launch. Accepting an invitation joins these with the accept sheet (M24).
struct SharingPrompts: ViewModifier {
    @Environment(AppEnvironment.self) private var env

    func body(content: Content) -> some View {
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
    /// Sharing's prompts (held removals), attached at each app's root.
    func sharingPrompts() -> some View { modifier(SharingPrompts()) }
}
