import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// People (redesign of 2026-12-16; boards P-iPhone-People and P-Mac-People; `people.md`): the space switcher, the
/// unnamed voices of recent recordings (name or discard each), the saved voices, and who the user shares with and
/// who shares with them. `PeopleListModel` decides the lists.
///
/// SKELETON (workstream 0.3; tranche 2.4 owns it): the switcher and a placeholder. The Mac wraps it in `MacPeopleView`.
struct PeopleView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SpaceSwitcherView()
            Text("People come here.")
                .foregroundStyle(DS.Colour.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .screenBackground()
        .navigationTitle("People")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.People.screen)
    }
}
