import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// A person's page (redesign of 2026-12-16; boards P-iPhone-Person and P-Mac-Person; `people.md` "A person"): their
/// name and colour, their spaces, auto-labelling, samples and sound groups, the recordings they appear in, Merge and
/// Forget. Reached through `Route.person(_:)`; replaces the Voice profile screen (`VoiceDetailView`) when the new home
/// is on.
///
/// SKELETON (workstream 0.3; tranche 2.4 owns it): a placeholder.
struct PersonView: View {
    let profileID: UUID

    init(profileID: UUID) {
        self.profileID = profileID
    }

    var body: some View {
        Text("A person's page comes here.")
            .foregroundStyle(DS.Colour.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .screenBackground()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Person.screen)
    }
}
