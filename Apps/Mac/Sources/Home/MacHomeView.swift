import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac's home (redesign of 2026-12-16; `home-timeline.md` "Mac home as built"): down the left the sidebar
/// (`MacHomeSidebar`: New Recording, Recordings and People, the spaces, Settings), and beside it the
/// timeline column, with the search at its top, and the transcript pane, or `MacPeopleView`. The main window's only content; the window's
/// sheets, alerts, importer and toasts stay `MacRootView`'s, and the menus are `MacCommands` plus `MacHomeCommands`.
///
/// The header is a row of the window's content, not the window toolbar: the transcript in the pane puts its own items
/// (title, Chat, Share, Copy, ⋯) in the toolbar, as today.
struct MacHomeView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var home = MacHomeState.shared
    /// The room right of the sidebar, which the list and the pane share.
    @State private var contentWidth: CGFloat = 1048

    var body: some View {
        @Bindable var home = home
        HStack(spacing: 0) {
            MacHomeSidebar()
                .frame(width: MacHomeMetrics.sidebarWidth)
            Group {
                switch home.pane {
                case .recordings:
                    HStack(spacing: 0) {
                        MacTimelineColumn()
                            .frame(width: MacListDivider.width(env: env, available: contentWidth))
                        MacListDivider(available: contentWidth)
                        MacHomeDetail()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                case .people:
                    // The words of "Search People", at the top of its list.
                    MacPeopleView(searchText: home.peopleSearchText, available: contentWidth)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        }
        .screenBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacHome.screen)
        .sheet(isPresented: $home.newSpaceRequested) {
            NewSpaceSheet { id in
                home.newSpaceRequested = false
                // The new space is chosen in the switcher, so its (empty) timeline shows at once.
                if let id { env.settings.selectedSpaceID = id }
            }
        }
        // The sheet wrappers, not the bare views: they give Manage Spaces its own navigation stack (a space's page, its
        // pickers and "No space" open inside the sheet), Done and Esc. The bare view had no stack, so "No space" and
        // every row did nothing (Liam, 2026-12-18).
        .sheet(isPresented: $home.manageSpacesRequested) {
            ManageSpacesSheet()
        }
        .sheet(item: Binding(get: { home.spaceDetail.map(SpaceSheetID.init) },
                             set: { home.spaceDetail = $0?.id })) { item in
            SpaceDetailSheet(spaceID: item.id)
        }
        .sheet(isPresented: $home.manageTagsRequested) {
            // Sized by itself to what it holds (`ManageTagsMacSize`).
            ManageTagsView()
        }
    }

    private struct SpaceSheetID: Identifiable { let id: UUID }
}

/// The Mac home's fixed sizes (board A2-Mac).
enum MacHomeMetrics {
    /// The sidebar, left of the timeline or of People.
    static let sidebarWidth: CGFloat = 232
    /// The least the list (the timeline or People) and the pane beside it can be; the divider sets the list's width.
    static let listMinWidth: CGFloat = 280
    static let paneMinWidth: CGFloat = 420
    /// The search field's height.
    static let searchHeight: CGFloat = 34
    /// The transcript pane: white, radius 18, inset 12 from the window's edges and the column.
    static let paneRadius: CGFloat = 18
    static let paneInset: CGFloat = 12
}
