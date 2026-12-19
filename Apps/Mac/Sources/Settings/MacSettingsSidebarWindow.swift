import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import TranscribeMCPHost

/// The Mac Settings window (boards S-Mac-*; glass build of 2026-12-19, `settings-glass.md`; the sidebar window of
/// 2026-12-16 before it, `settings-redesign.md` "Mac"): a glass sidebar with "Search Settings" and 11 panes grouped by
/// job (Overview, then "Record", "Dictate", "After recording", "Your data" and "App": `SettingsPanes.groups`), each
/// row with its state's short form at the right (`SettingsPanes.suffix(for:rows:input:)`), and the chosen pane beside
/// it under its title and one-line subtitle, on the soft wash (`glassWash`). Words sit on plain cards.
///
/// - Search filters the rows (`SettingsPanes.matches`); Return opens the first one left.
/// - Summaries & Models shows its Summaries | Models control at the header's trailing end.
/// - The selected pane is `MacSettingsNavigator.pane`, so everything that opens Settings at a tab or a page lands on its
///   pane. The first time Settings opens in a run it opens at the pane last shown on this Mac
///   (`AppSettings.macSettingsPane`, through `SettingsPanes.restored`), unless something chose one first; every pane
///   shown is stored.
/// - ⌘[ and ⌘], and ↑ and ↓ while the sidebar has the keyboard focus, move to the pane above or below
///   (`SettingsPanes.previous` / `next`, which stop at the ends).
/// - Panes are the existing sections, placed as the boards order them (`MacSettingsPaneContent`); the Sharing pane
///   pushes a person's page on its own stack, with a back button.
///
/// The Settings scene's only window since the swap (2026-12-16, tranche 3.1, which removed the tabbed
/// `MacSettingsWindow`). It has its own `Router`: a shared section that pushes a route never moves the main window;
/// people and transcripts are selected there instead.
struct MacSettingsSidebarWindow: View {
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(AppEnvironment.self) private var env
    @Environment(ClaudeAccess.self) private var claude
    @Environment(AppUpdater.self) private var updater
    @Environment(MacSelection.self) private var selection
    @Environment(MacWindowOpener.self) private var opener
    @Environment(ShortcutSettings.self) private var shortcutSettings
    @Environment(ShortcutPermissions.self) private var permissions
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openSettings) private var openSettings
    @State private var router = Router()
    @State private var toastText: String?
    @State private var toastIcon = "checkmark"
    @State private var toastID = AX.Settings.copiedToast
    /// Settings → Summaries → Add Model… → "Add a Server Address…".
    @State private var addingServer = false
    @FocusState private var sidebarFocused: Bool
    /// "Search Settings".
    @State private var search = ""

    /// The board's window: 960 wide, at least 760 by 560; the sidebar's glass panel is 216 inside its 8 pt insets.
    static let idealSize = CGSize(width: 960, height: 680)
    static let minimumSize = CGSize(width: 760, height: 560)
    static let sidebarWidth: CGFloat = 216 + 2 * GlassMetrics.sidebarInset
    /// A sidebar row's inset inside its 8 pt rounded fill, and its heading's: the main window's sidebar rows' 10.
    static let rowInset: CGFloat = 10
    /// The pane's cards sit 16 pt from the sidebar's panel and 16 from the window's edge (boards S-Mac-*: cards from
    /// 240 to 944 of 960); the sidebar's own 8 pt inset is the rest of the leading gap.
    static let paneLeading: CGFloat = 16 - GlassMetrics.sidebarInset
    static let paneTrailing: CGFloat = 16

    var body: some View {
        let input = MacSettingsOverviewRows.input(env: env, claude: claude, updater: updater,
                                                  shortcuts: shortcutSettings, permissions: permissions)
        let rows = SettingsOverview.rows(input)
        HStack(spacing: 0) {
            sidebar(rows, input: input)
                .zIndex(1)   // its shadow falls on the pane beside it, Sharing's own ground included
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: Self.minimumSize.width, idealWidth: Self.idealSize.width, maxWidth: .infinity,
               minHeight: Self.minimumSize.height, idealHeight: Self.idealSize.height, maxHeight: .infinity)
        .background { paneKeys }
        .modifier(GlassWindowChrome())
        .glassWash()
        .environment(router)
        .sheet(isPresented: $addingServer) { AddServerSheet { addingServer = false } }
        .toast(toastText, systemImage: toastIcon, id: toastID)
        // Turning always-on off while Keep going holds audio saves it first: "Saved 1 h 14 min" with Open and Delete.
        .alwaysOnToast(onOpen: openSavedRecording)
        // Held removals ask here while the main window is closed (as in the tabbed window).
        .heldRemovalsPrompt(isActive: !SharingNavigation.shared.mainWindowShown)
        .task { await env.models.refresh() }
        .onChange(of: router.path) { _, path in absorb(path) }
        .onChange(of: navigator.pane) { _, pane in env.settings.macSettingsPane = pane.rawValue }
        .onAppear {
            navigator.restoreIfNeeded(env.settings.macSettingsPane)
            env.settings.macSettingsPane = navigator.pane.rawValue
            sidebarFocused = true
            // Settings may be the only window this run: its actions let `showApp` open the main window.
            opener.fill(open: openWindow, dismiss: dismissWindow, settings: openSettings)
        }
        .navigationTitle(navigator.pane.title)
        // Kept for the Window menu and VoiceOver, never drawn: the pane has its own heading.
        .toolbar(removing: .title)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.sidebarWindow)
    }

    // MARK: Sidebar

    /// The glass sidebar: the search field, then the groups. The rows' scroll view takes the keyboard focus (↑ and ↓
    /// move between panes); the search field is outside it.
    private func sidebar(_ rows: [SettingsOverviewRow], input: SettingsOverview.Input) -> some View {
        GlassSidebar {
            VStack(alignment: .leading, spacing: 0) {
                searchField
                    .padding(.horizontal, 10)
                    .padding(.top, 40)   // under the window's three buttons
                    .padding(.bottom, 4)
                paneList(rows, input: input)
            }
        }
        .frame(width: Self.sidebarWidth)
        .frame(maxHeight: .infinity)
    }

    /// "Search Settings": a plain field on the sidebar (not glass on glass).
    private var searchField: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField(SettingsPanes.searchPrompt, text: $search)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onSubmit { openFirstMatch() }
                .accessibilityLabel(SettingsPanes.searchPrompt)
                .accessibilityIdentifier(AX.MacSettings.search)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background { shape.fill(DS.Colour.surface) }
        .overlay { shape.strokeBorder(DS.Colour.divider, lineWidth: 1) }
    }

    /// Return in the search field: the first pane left in the list.
    private func openFirstMatch() {
        guard let first = SettingsPanes.all.first(where: { SettingsPanes.matches($0, search: search) }) else { return }
        select(first)
    }

    private func paneList(_ rows: [SettingsOverviewRow], input: SettingsOverview.Input) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsPanes.groups.indices, id: \.self) { g in
                    let group = SettingsPanes.groups[g]
                    let panes = group.panes.filter { SettingsPanes.matches($0, search: search) }
                    if let heading = group.heading, !panes.isEmpty {
                        // The main window's sidebar heading (11 pt capitals, `InspectorSectionHeading`), on the rows'
                        // text inset; 16 above and 6 below it with the stack's spacing (board S-Mac-Overview).
                        InspectorSectionHeading(heading)
                            .padding(.leading, Self.rowInset)
                            .padding(.top, 14)
                            .padding(.bottom, 4)
                    }
                    ForEach(panes, id: \.self) { pane in
                        sidebarRow(pane, suffix: SettingsPanes.suffix(for: pane, rows: rows, input: input))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 10)
        }
        .scrollIndicators(.never)
        .frame(maxHeight: .infinity)
        .focusable()
        .focused($sidebarFocused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) {
            select(SettingsPanes.previous(before: navigator.pane))
            return .handled
        }
        .onKeyPress(.downArrow) {
            select(SettingsPanes.next(after: navigator.pane))
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
        .accessibilityIdentifier(AX.MacSettings.sidebar)
    }

    /// A row: symbol, name and the suffix ("On", "2 people", About's "Update" in accent, a problem's in amber). The
    /// selected row is accent-tinted with semibold accent text.
    private func sidebarRow(_ pane: MacSettingsPane, suffix: SettingsPanes.Suffix?) -> some View {
        let selected = navigator.pane == pane
        let suffixColour: Color = suffix.map { s in
            s.isProblem ? DS.Colour.warningText : (s.isBadge ? DS.Colour.accentText : DS.Colour.secondary)
        } ?? DS.Colour.secondary
        return Button { select(pane) } label: {
            HStack(spacing: 8) {
                Image(systemName: pane.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? DS.Colour.accentText : DS.Colour.secondary)
                    .frame(width: 16)
                Text(pane.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? DS.Colour.accentText : DS.Colour.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let suffix {
                    Text(suffix.text)
                        .font(.system(size: 12))
                        .foregroundStyle(suffixColour)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Self.rowInset)
            .frame(height: 30)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.accentFill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pane.title)
        .accessibilityValue(suffix?.text ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(AX.Settings.pane(pane.rawValue))
    }

    /// ⌘[ and ⌘]: two buttons the window holds but never draws.
    private var paneKeys: some View {
        ZStack {
            Button("Previous Pane") { select(SettingsPanes.previous(before: navigator.pane)) }
                .keyboardShortcut("[", modifiers: .command)
                .accessibilityIdentifier(AX.MacSettings.previousPane)
            Button("Next Pane") { select(SettingsPanes.next(after: navigator.pane)) }
                .keyboardShortcut("]", modifiers: .command)
                .accessibilityIdentifier(AX.MacSettings.nextPane)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Selects a pane. Choosing the pane already shown changes nothing (so a click on Summaries & Models keeps its
    /// segment); `.models` still switches the segment of the pane that holds it.
    private func select(_ pane: MacSettingsPane) {
        if pane != .sharing { navigator.sharePerson = nil }
        guard pane != navigator.pane else { return }
        navigator.pane = pane
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if navigator.pane == .sharing {
            sharingPane
        } else {
            scrollPane(navigator.pane)
        }
    }

    /// A pane: its title (22 pt bold) with its subtitle, and its sections 10 pt apart (the boards' gap), scrolling; a
    /// new scroll view per pane, so each opens at its top and Dictation's permissions see themselves come on screen.
    private func scrollPane(_ pane: MacSettingsPane) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                paneHeader(pane)
                MacSettingsPaneContent(pane: pane, open: { select($0) }, onAddServer: { addingServer = true },
                                       showToast: showToast)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Self.paneLeading)
            .padding(.trailing, Self.paneTrailing)
            .padding(.top, 22)
            .padding(.bottom, 20)
        }
        .id(pane)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.screen)
    }

    /// The pane's title and one-line subtitle; Summaries & Models has its Summaries | Models control at the right.
    private func paneHeader(_ pane: MacSettingsPane) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(pane.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityValue(pane.title)
                    .accessibilityIdentifier(AX.MacSettings.paneTitle)
                Text(pane.subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.MacSettings.paneSubtitle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if pane == .summaries {
                MacSummariesSegmentControl()
            }
        }
        // On the headings' and footnotes' edge (4 pt inside the cards'), so the pane has one text edge.
        .padding(.leading, 4)
        .padding(.bottom, 4)
    }

    /// Sharing (`sharing-ui.md`): its own `NavigationStack`, so a person's page is pushed in the pane with a back
    /// button (`MacSettingsNavigator.sharePerson`).
    private var sharingPane: some View {
        @Bindable var navigator = navigator
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                    paneHeader(.sharing)
                    if Self.hasSharing(env) {
                        SharingSettingsSection()
                    } else {
                        ListFootnote(MacSettingsPaneContent.sharingUnavailable,
                                     id: AX.MacSettings.sharingUnavailable)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Self.paneLeading)
                .padding(.trailing, Self.paneTrailing)
                .padding(.top, 22)
                .padding(.bottom, 20)
            }
            .scrollContentBackground(.hidden)
            // The stack draws an opaque ground: the window's wash, lined up, over it.
            .glassWashSlice()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Settings.screen)
            .navigationDestination(item: $navigator.sharePerson) { id in
                SharePersonDetailView(personID: id)
            }
        }
    }

    // MARK: Toasts and routes

    /// Sharing is in this build: a share transport made the owner's or the recipient's coordinator.
    static func hasSharing(_ env: AppEnvironment) -> Bool { env.sync?.sharing != nil || env.sharedWithMe != nil }

    private func showToast(_ text: String, systemImage: String, id: String) {
        toastText = nil
        toastIcon = systemImage
        toastID = id
        Task {
            await Task.yield()
            toastText = text
        }
    }

    /// An always-on toast's Open: the saved recording, selected in the main window.
    private func openSavedRecording(_ id: UUID) {
        selection.showLibraryRecording(id)
        opener.showApp()
    }

    /// A shared section pushed a route: Settings pages become panes; people and transcripts are selected in the main
    /// window (as `MacRootView.absorb`).
    private func absorb(_ path: [Route]) {
        guard let first = path.first else { return }
        router.path = []
        switch first {
        case .settingsPage(let page): navigator.show(page)
        case .modelSettings, .language: navigator.show(MacSettingsPane.recording)
        case .attributions: navigator.show(MacSettingsPane.about)
        case .settings: break
        case .sharePerson(let id):
            navigator.show(MacSettingsPane.sharing)
            navigator.sharePerson = id
        case .person(let id):
            selection.voice = id
            MacHomeState.shared.show(.people)
            opener.showApp()
        case .transcript(let id):
            selection.showLibraryRecording(id)
            MacHomeState.shared.show(.recordings)
            opener.showApp()
        case .sharedRecording(let key):
            MacRootView.showShared(copyKey: key, ownerKey: nil, selection: selection, env: env)
            opener.showApp()
        // Spaces belong to the main window's home: it shows them as sheets (`MacRootView.absorb`).
        case .space, .manageSpaces:
            opener.showApp()
        }
    }
}
