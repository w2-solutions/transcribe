import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac's new home (redesign of 2026-12-16; board A2-Mac; `home-timeline.md` "Mac home as built"): one header row
/// (Recordings | People, the search with its four menus, Settings), then for Recordings the timeline column (the
/// switcher, the Now card, the timeline, the record control and the privacy footer) beside the transcript pane, and for
/// People `MacPeopleView`. `MacRootView` shows it instead of the three columns with `-newHome` or the Debug setting
/// (`AppEnvironment.usesNewHome`) until the swap (tranche 3.1); the window's sheets, alerts, importer and toasts stay
/// `MacRootView`'s, and the menus are `MacCommands` plus `MacHomeCommands`.
///
/// The header is a row of the window's content, not the window toolbar: the transcript in the pane puts its own items
/// (title, Chat, Share, Copy, ⋯) in the toolbar, as today.
struct MacHomeView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @State private var home = MacHomeState.shared

    var body: some View {
        @Bindable var home = home
        VStack(spacing: 0) {
            MacHomeHeader()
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
                    MacPeopleView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .screenBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacHome.screen)
        // The shared views still push `.voices` and `.voice(id)` (a speaker chip's "Open voice"); `MacRootView.absorb`
        // turns them into the sidebar's Voices, which here is People.
        .onChange(of: selection.sidebar) { _, item in
            if item == .voices { home.show(.people) }
        }
        .onChange(of: home.pane) { _, pane in
            // Back on Recordings, a Voices selection left by People (or by `absorb`) must not hide the transcript pane.
            if pane == .recordings, selection.sidebar == .voices { selection.sidebar = .all }
        }
        .sheet(isPresented: $home.newSpaceRequested) {
            NewSpaceSheet { id in
                home.newSpaceRequested = false
                // The new space is chosen in the switcher, so its (empty) timeline shows at once.
                if let id { env.settings.selectedSpaceID = id }
            }
        }
        .sheet(isPresented: $home.manageSpacesRequested) {
            ManageSpacesView()
                .sheetSizing(minWidth: 480, minHeight: 520)
        }
        .sheet(item: Binding(get: { home.spaceDetail.map(SpaceSheetID.init) },
                             set: { home.spaceDetail = $0?.id })) { item in
            SpaceDetailView(spaceID: item.id)
                .sheetSizing(minWidth: 480, minHeight: 560)
        }
        .sheet(isPresented: $home.manageTagsRequested) {
            TagPicker(mode: .manage)
                .sheetSizing(minWidth: 420, minHeight: 480)
        }
    }

    private struct SpaceSheetID: Identifiable { let id: UUID }
}

/// The Mac home's fixed sizes (board A2-Mac).
enum MacHomeMetrics {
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
