import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Recordings, the new home (redesign of 2026-12-16; board Main and A2-Mac; `home-timeline.md`): the space switcher,
/// the Now card, and one timeline of the user's recordings and those shared with them, grouped by day, week, month or
/// year. The iPhone shows it in `TabShell`'s first tab, the Mac in `MacHomeView`.
///
/// SKELETON (workstream 0.3; tranche 2.1 owns it): the switcher, an empty Now card and a placeholder for the timeline.
struct HomeView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SpaceSwitcherView(showsNewButton: true)
            NowCardView(card: NowCard())
            Text("The timeline comes here.")
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityIdentifier(AX.Home.timeline)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .screenBackground()
        .navigationTitle("Recordings")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Home.screen)
    }
}
