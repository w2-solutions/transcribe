import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// A space's page (redesign of 2026-12-16; board Spaces-Detail; `spaces.md` "A space"): its name, the people and
/// devices that file recordings into it, "Let Claude read", Share, Rename and Delete. Reached through
/// `Route.space(_:)`.
///
/// SKELETON (workstream 0.3; tranche 2.9 owns it): a placeholder.
struct SpaceDetailView: View {
    let spaceID: UUID

    init(spaceID: UUID) {
        self.spaceID = spaceID
    }

    var body: some View {
        Text("A space's page comes here.")
            .foregroundStyle(DS.Colour.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .screenBackground()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Space.detail)
    }
}
