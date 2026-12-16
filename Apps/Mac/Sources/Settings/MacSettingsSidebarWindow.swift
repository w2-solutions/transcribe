import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import TranscribeMCPHost

/// The Mac Settings window with a sidebar instead of tabs (redesign of 2026-12-16; boards S-Mac-*;
/// `settings-redesign.md` "Mac"): Overview, then "Your data", "Recording" and "App" (`SettingsPanes.groups`), each row
/// with its state's short form at the right (`SettingsPanes.suffix`), and the chosen pane beside them.
///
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

    /// The board's window: 880 wide, at least 760 by 560, the sidebar 216.
    static let idealSize = CGSize(width: 880, height: 660)
    static let minimumSize = CGSize(width: 760, height: 560)
    static let sidebarWidth: CGFloat = 216

    var body: some View {
        let rows = MacSettingsOverviewRows.rows(env: env, claude: claude, updater: updater)
        HStack(spacing: 0) {
            sidebar(rows)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: Self.minimumSize.width, idealWidth: Self.idealSize.width, maxWidth: .infinity,
               minHeight: Self.minimumSize.height, idealHeight: Self.idealSize.height, maxHeight: .infinity)
        .background { paneKeys }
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.sidebarWindow)
    }

    // MARK: Sidebar

    private func sidebar(_ rows: [SettingsOverviewRow]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsPanes.groups.indices, id: \.self) { g in
                    let group = SettingsPanes.groups[g]
                    if let heading = group.heading {
                        Text(heading)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.Colour.secondary)
                            .padding(.leading, 8)
                            .padding(.top, 10)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(group.panes, id: \.self) { pane in
                        sidebarRow(pane, suffix: SettingsPanes.suffix(for: pane, rows: rows))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 14)
        }
        .scrollIndicators(.never)
        .frame(width: Self.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(DS.Colour.surface.opacity(0.55))
        .overlay(alignment: .trailing) {
            Rectangle().fill(DS.Colour.divider).frame(width: 1).accessibilityHidden(true)
        }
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
            .padding(.horizontal, 8)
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

    private func select(_ pane: MacSettingsPane) {
        if pane != .sharing { navigator.sharePerson = nil }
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

    /// A pane: its title (20 pt bold) and its sections 10 pt apart (the boards' gap), scrolling; a new scroll view per pane, so each opens at its top
    /// and the Shortcuts section sees itself come on screen.
    private func scrollPane(_ pane: MacSettingsPane) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                paneTitle(pane)
                MacSettingsPaneContent(pane: pane, open: { select($0) }, onAddServer: { addingServer = true },
                                       showToast: showToast)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
        .id(pane)
        .screenBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.screen)
    }

    private func paneTitle(_ pane: MacSettingsPane) -> some View {
        Text(pane.title)
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(DS.Colour.ink)
            .padding(.leading, 2)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(pane.title)
            .accessibilityIdentifier(AX.MacSettings.paneTitle)
    }

    /// Sharing (`sharing-ui.md`): its own `NavigationStack`, so a person's page is pushed in the pane with a back
    /// button (`MacSettingsNavigator.sharePerson`).
    private var sharingPane: some View {
        @Bindable var navigator = navigator
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                    paneTitle(.sharing)
                    if Self.hasSharing(env) {
                        SharingSettingsSection()
                    } else {
                        ListFootnote(MacSettingsPaneContent.sharingUnavailable,
                                     id: AX.MacSettings.sharingUnavailable)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 20)
            }
            .screenBackground()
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
