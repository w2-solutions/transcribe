import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac's home (glass build of 2026-12-19, board Main; `home-timeline-built.md` "Mac window shell (glass build)"):
/// on the cool wash (`glassWash`), a glass sidebar that only navigates (`GlassSidebar { MacHomeSidebar }`: Recordings,
/// Shared with Me, People, the spaces, the pinned Now area, Settings) and beside it the content: the list column and
/// the detail pane, or `MacPeopleView`, with the top bar (`MacTopBar`: the one Record capsule and the search field)
/// floating over the content's top strip. The main window's only content; the window's sheets, alerts, importer and
/// toasts stay `MacRootView`'s, and the menus are `MacCommands` plus `MacHomeCommands`.
///
/// What fits is `MacHomeLayout.fit`: a narrow window drops the transcript's inspector first, then the sidebar, so the
/// window works down to 700 × 520 (`MacHomeLayout.minWindow`).
struct MacHomeView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @State private var home = MacHomeState.shared
    @Query(Self.oneRecording) private var anyRecording: [Recording]
    /// The window's content width (sidebar included).
    @State private var windowWidth: CGFloat = 1280
    /// The inspector's stored state was read into `MacSelection.inspector` (once per window).
    @State private var inspectorLoaded = false

    private static var oneRecording: FetchDescriptor<Recording> {
        var d = FetchDescriptor<Recording>()
        d.fetchLimit = 1
        return d
    }

    /// No recording here and nobody who shares with this account, as `MacHomeDetail` reads it for the same pane.
    private var libraryIsEmpty: Bool { anyRecording.isEmpty && env.sharedWithMe?.hasSenders != true }

    var body: some View {
        @Bindable var home = home
        let wantsSidebar = !env.settings.macSidebarHidden
        // The inspector takes room only beside a transcript, on Recordings.
        let wantsInspector = home.pane == .recordings && selection.inspector.isOpen
        let fit = MacHomeLayout.fit(windowWidth: windowWidth, listWidth: env.settings.macListWidth,
                                    wantsSidebar: wantsSidebar, wantsInspector: wantsInspector)
        // Whether there is room for it, open or not: `fit` says only whether it shows, so its toggle, once it had closed
        // the inspector, read "no room" and stayed disabled (Liam, 2026-12-19).
        let inspectorFits = MacHomeLayout.fit(windowWidth: windowWidth, listWidth: env.settings.macListWidth,
                                              wantsSidebar: wantsSidebar, wantsInspector: true).showsInspector
        let contentWidth = max(0, windowWidth - (fit.showsSidebar ? MacHomeLayout.sidebarWidth : 0))
        // The room the list and the pane share: the inspector's width is the pane's to give, not the list's.
        let shared = max(0, contentWidth - (fit.showsInspector ? MacHomeLayout.inspectorWidth : 0))
        HStack(spacing: 0) {
            if fit.showsSidebar {
                GlassSidebar { MacHomeSidebar() }
                    .frame(width: MacHomeLayout.sidebarWidth)
                    // Over the list, so the panel's shadow falls on the pinned headings as on the wash beside them.
                    .zIndex(1)
            }
            ZStack(alignment: .topLeading) {
                Group {
                    switch home.pane {
                    case .recordings:
                        HStack(spacing: 0) {
                            // Nothing to list yet: the first-launch pane has the whole width (board M-FirstLaunch).
                            if !libraryIsEmpty {
                                MacTimelineColumn()
                                    .frame(width: MacListDivider.width(env: env, available: shared))
                                MacListDivider(available: shared)
                            }
                            MacHomeDetail(inspectorFits: inspectorFits)
                                // With neither a list nor the sidebar beside it, the window's gap here too.
                                .padding(.leading, libraryIsEmpty && !fit.showsSidebar ? MacHomeMetrics.paneInset : 0)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    case .people:
                        // The words of "Search People" come from the top bar's field.
                        MacPeopleView(searchText: home.peopleSearchText, available: contentWidth)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                MacTopBar(sidebarShown: fit.showsSidebar)
                    .zIndex(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .modifier(GlassWindowChrome())
        .glassWash()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacHome.screen)
        // The inspector opens as it was left on this Mac, and is kept as it changes (`AppSettings.macInspectorOpen`,
        // `macInspectorTab`). Read here, not in the detail pane, which People replaces: a later read there would undo
        // a Show Chat chosen meanwhile.
        .onAppear {
            guard !inspectorLoaded else { return }
            inspectorLoaded = true
            selection.inspector = TranscriptInspectorState(isOpen: env.settings.macInspectorOpen,
                                                           tabRaw: env.settings.macInspectorTab)
        }
        .onChange(of: selection.inspector) { _, state in
            if env.settings.macInspectorOpen != state.isOpen { env.settings.macInspectorOpen = state.isOpen }
            if env.settings.macInspectorTab != state.tabRaw { env.settings.macInspectorTab = state.tabRaw }
        }
        // Help → Get Started: Recordings with nothing chosen, so the detail pane shows the first-launch pane; choosing
        // a recording ends it.
        .onChange(of: home.getStartedRequested, initial: true) { _, requested in
            guard requested else { return }
            home.show(.recordings)
            selection.sidebar = .all
            selection.sharedCopy = nil
            selection.recording = nil
            selection.showsLiveRecording = false
        }
        .onChange(of: selection.recording) { _, id in
            if id != nil { home.getStartedRequested = false }
        }
        .onChange(of: selection.sharedCopy) { _, key in
            if key != nil {
                home.getStartedRequested = false
                selection.showsLiveRecording = false
            }
        }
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

/// The Mac home's fixed sizes (board Main; the widths are `MacHomeLayout`'s).
enum MacHomeMetrics {
    /// The sidebar's frame, its 8 pt insets included (`GlassSidebar` pads itself).
    static let sidebarWidth: CGFloat = MacHomeLayout.sidebarWidth
    /// The least the list (the timeline or People) and the pane beside it can be; the divider sets the list's width.
    static let listMinWidth: CGFloat = MacHomeLayout.listMin
    static let paneMinWidth: CGFloat = MacHomeLayout.paneMin
    /// How far a row's card sits in from the list column's edges (the selected row's outline, a shared copy's).
    static let listEdgeInset: CGFloat = 8
    /// Where the rows' words start and end in the list column: the card's inset and its own 12 pt padding.
    static let listTextInset: CGFloat = 20
    /// The search field's height (the top bar's glass groups).
    static let searchHeight: CGFloat = GlassMetrics.groupHeight
    /// A plain pane in the detail column (the first-launch pane): radius 18; the gap to the window's edge is 8.
    static let paneRadius: CGFloat = 18
    static let paneInset: CGFloat = GlassMetrics.sidebarInset
    /// The strip at the top of the content, which the top bar floats over.
    static let topBarHeight: CGFloat = GlassMetrics.topBarHeight
    /// Kept free at the top bar's trailing edge for the transcript's toolbar groups (`MacTranscriptPaneLayout`).
    static let toolbarReserve: CGFloat = 300
    /// The search field is never drawn wider.
    static let searchMaxWidth: CGFloat = 420
}
