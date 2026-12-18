import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac's new home (redesign of 2026-12-16; board A2-Mac; `home-timeline.md` "Mac home as built"): one header row
/// (Recordings | People, the search with its four menus, Settings), then the spaces down the left
/// (`MacSpacesSidebar`), and beside them for Recordings the timeline column (the Now card, the timeline, the record control and the privacy footer) beside the transcript pane, and for
/// People `MacPeopleView`. The main window's only content since the swap (2026-12-16, tranche 3.1, which removed the
/// three columns); the window's sheets, alerts, importer and toasts stay `MacRootView`'s, and the menus are
/// `MacCommands` plus `MacHomeCommands`.
///
/// The header is a row of the window's content, not the window toolbar: the transcript in the pane puts its own items
/// (title, Chat, Share, Copy, ⋯) in the toolbar, as today.
struct MacHomeView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var home = MacHomeState.shared

    var body: some View {
        @Bindable var home = home
        VStack(spacing: 0) {
            MacHomeHeader()
            HStack(spacing: 0) {
                MacSpacesSidebar()
                    .frame(width: MacHomeMetrics.spacesWidth)
                Group {
                    switch home.pane {
                    case .recordings:
                        HStack(spacing: 0) {
                            MacTimelineColumn()
                                .frame(width: MacHomeMetrics.columnWidth)
                            MacHomeDetail()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    case .people:
                        // The header's "Search People" words, and the same record control and footer as Recordings at the
                        // foot of the list (board P-Mac-People).
                        MacPeopleView(searchText: home.peopleSearchText) {
                            MacHomeRecordArea(drawsFade: false)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    /// The spaces, left of the timeline or of People.
    static let spacesWidth: CGFloat = 172
    /// The timeline column.
    static let columnWidth: CGFloat = 384
    /// The header row's height and the search field's.
    static let headerHeight: CGFloat = 52
    static let searchHeight: CGFloat = 34
    static let searchMaxWidth: CGFloat = 560
    /// The transcript pane: white, radius 18, inset 12 from the window's edges and the column.
    static let paneRadius: CGFloat = 18
    static let paneInset: CGFloat = 12
}
