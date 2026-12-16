import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Search as a tab (redesign of 2026-12-16; boards S-iPhone and S-Mac; `home-timeline.md` "Search"): the field, the
/// space switcher and the Whose filter (Everything, Mine, Shared with me) over the user's recordings and those shared
/// with them.
///
/// SKELETON (workstream 0.3; tranche 2.3 owns it): a placeholder. The Library's own search is unchanged.
struct SearchTabView: View {
    var body: some View {
        Text("Search comes here.")
            .foregroundStyle(DS.Colour.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .screenBackground()
            .navigationTitle("Search")
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Search.tab)
    }
}
