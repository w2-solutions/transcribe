import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Manage Spaces (redesign of 2026-12-16; board Spaces-Manage; `spaces.md` "Manage Spaces"): the spaces in order (drag
/// to reorder), New Space, and "No space" with its count. Reached through `Route.manageSpaces`.
///
/// SKELETON (workstream 0.3; tranche 2.9 owns it): a placeholder.
struct ManageSpacesView: View {
    var body: some View {
        Text("Spaces come here.")
            .foregroundStyle(DS.Colour.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .screenBackground()
            .navigationTitle("Spaces")
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Spaces.manage)
    }
}
