import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac's new home (redesign of 2026-12-16; board A2-Mac; `home-timeline.md` "Mac shell"): a sidebar with
/// Recordings and People, and the chosen one beside it. `MacRootView` shows it instead of today's three columns with
/// `-newHome` or the Debug setting (`AppEnvironment.usesNewHome`) until the swap (tranche 3.1); the window's menus,
/// sheets and commands stay `MacRootView`'s.
///
/// SKELETON (workstream 0.3; tranche 2.12 owns it): the two sidebar rows and their screens.
struct MacHomeView: View {
    /// The sidebar's rows.
    enum Pane: Hashable { case recordings, people }

    @State private var pane: Pane? = .recordings

    var body: some View {
        NavigationSplitView {
            List(selection: $pane) {
                Label("Recordings", systemImage: "waveform")
                    .tag(Pane.recordings)
                    .accessibilityIdentifier(AX.MacHome.recordings)
                Label("People", systemImage: "person.2")
                    .tag(Pane.people)
                    .accessibilityIdentifier(AX.MacHome.people)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            NavigationStack {
                switch pane {
                case .recordings?: HomeView()
                case .people?: MacPeopleView()
                case nil:
                    Text("Choose Recordings or People.")
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier(AX.MacHome.detailEmpty)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacHome.screen)
    }
}
