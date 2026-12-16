import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac Settings window (⌘, and the toolbar gear; redesign §3.7): native toolbar tabs, each a scroll pane hosting
/// the shared section views at the Mac density, 600 × 560 for every tab. The selected tab is `MacSettingsNavigator`'s,
/// so "Shortcuts…", the sidebar's notes, the HUD, "Speaker settings" and the `settings:<page>` launch routes land on
/// the right one. Every privacy footnote of the sections is kept as it is.
///
/// The window has its own `Router`: a shared section that pushes a route (the iPhone's way) never moves the main
/// window. Voices and transcripts are the main window's, so such a push selects them there instead.
struct MacSettingsWindow: View {
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(AppEnvironment.self) private var env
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

    static let paneSize = CGSize(width: 600, height: 560)

    var body: some View {
        @Bindable var navigator = navigator
        TabView(selection: $navigator.tab) {
            pane(.general) { general }
            pane(.recording) { recording }
            // The model list, the wait and the summary instructions (`model-providers.md` §8).
            pane(.summaries) {
                SummariesSettingsSection(onAddServer: { addingServer = true }).settingsSectionHeaderHidden()
            }
            // A tab that is one section, or opens with the section of its own name, does not repeat that name as
            // a header under the tab.
            pane(.icloud) { SyncSettingsSection().settingsSectionHeaderHidden() }
            if Self.hasSharing(env) { sharingPane }
            pane(.shortcuts) { ShortcutsSettingsSection().settingsSectionHeaderHidden() }
            pane(.claude) {
                ClaudeSettingsSection { showToast($0, systemImage: $1, id: AX.Claude.copiedToast) }
                    .settingsSectionHeaderHidden()
            }
            pane(.updates) { UpdatesSettingsSection().settingsSectionHeaderHidden() }
            pane(.about) { about }
        }
        .environment(router)
        .sheet(isPresented: $addingServer) { AddServerSheet { addingServer = false } }
        .toast(toastText, systemImage: toastIcon, id: toastID)
        // Turning always-on off while Keep going holds audio saves it first: "Saved 1 h 14 min" with Open and Delete.
        .alwaysOnToast(onOpen: openSavedRecording)
        // Held removals ask here while the main window is closed (an unshare made in Settings → Sharing over the
        // brake, with no other window): nothing more is removed for that person until they are answered.
        .heldRemovalsPrompt(isActive: !SharingNavigation.shared.mainWindowShown)
        .task { await env.models.refresh() }
        .onChange(of: router.path) { _, path in absorb(path) }
        // Settings may be the only window this run (opened from the menu bar item after a launch that restored none):
        // its actions let `showApp` open the main window, for a link pasted here (M24 review).
        .onAppear { opener.fill(open: openWindow, dismiss: dismissWindow, settings: openSettings) }
    }

    // MARK: Tabs

    /// Appearance, tag icons, the copy rows and the copy footnote.
    @ViewBuilder private var general: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader("General").settingsSectionHeaderHidden()
            SettingsCard {
                AppearanceSettingsRow()
                TagIconsSettingsRow()
                AutoCopySettingsRow()
                FillerWordsSettingsRow()
            }
            SettingsFootnote(TranscriptsSettingsSection.footnote)
        }
    }

    /// Default source and language, asking to record calls, speakers, speech models, always-on.
    @ViewBuilder private var recording: some View {
        RecordingSourceSection().settingsSectionHeaderHidden()
        CallPromptSettingsSection()
        SpeakersSettingsSection(includesLanguage: false) { showToast($0, systemImage: $1) }
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Speech models").padding(.top, 14).padding(.bottom, 6)
            SettingsCard { ModelSettingsRow() }
        }
        AlwaysOnSettingsSection()
    }

    /// Privacy (expanded), Acknowledgements…, the troubleshooting logs and the closing line.
    @ViewBuilder private var about: some View {
        AboutSettingsSection(expandsPrivacy: true).settingsSectionHeaderHidden()
        TroubleshootingSettingsSection { showToast($0, systemImage: $1) }
        SettingsFooter()
    }

    /// Sharing is in this build: a share transport made the owner's or the recipient's coordinator.
    static func hasSharing(_ env: AppEnvironment) -> Bool { env.sync?.sharing != nil || env.sharedWithMe != nil }

    /// The Sharing tab (`sharing-ui.md`): its own `NavigationStack` outside the pane's scroll view, so the person
    /// detail can be pushed (`MacSettingsNavigator.sharePerson`).
    private var sharingPane: some View {
        @Bindable var navigator = navigator
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    SharingSettingsSection().settingsSectionHeaderHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 20)
            }
            .screenBackground()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Settings.screen)
            .navigationDestination(item: $navigator.sharePerson) { id in
                SharePersonDetailView(personID: id)
            }
        }
        .frame(width: Self.paneSize.width, height: Self.paneSize.height)
        .tabItem {
            Label(MacSettingsTab.sharing.title, systemImage: MacSettingsTab.sharing.systemImage)
                .accessibilityIdentifier(AX.Settings.tab(MacSettingsTab.sharing.rawValue))
        }
        .tag(MacSettingsTab.sharing)
    }

    private func pane(_ tab: MacSettingsTab, @ViewBuilder content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 20)
        }
        .frame(width: Self.paneSize.width, height: Self.paneSize.height)
        .screenBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.screen)
        .tabItem {
            Label(tab.title, systemImage: tab.systemImage)
                .accessibilityIdentifier(AX.Settings.tab(tab.rawValue))
        }
        .tag(tab)
    }

    // MARK: Toasts and routes

    private func showToast(_ text: String, systemImage: String, id: String = AX.Settings.copiedToast) {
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

    /// A shared section pushed a route: Settings pages become tabs; voices and transcripts are selected in the main
    /// window.
    private func absorb(_ path: [Route]) {
        guard let first = path.first else { return }
        router.path = []
        switch first {
        case .settingsPage(let page): navigator.tab = MacSettingsTab(page)
        case .modelSettings, .language: navigator.tab = .recording
        case .attributions: navigator.tab = .about
        case .settings: break
        case .sharePerson(let id):
            navigator.tab = .sharing
            navigator.sharePerson = id
        case .voices:
            selection.sidebar = .voices
            opener.showApp()
        case .voice(let id):
            selection.sidebar = .voices
            selection.voice = id
            opener.showApp()
        case .transcript(let id):
            selection.showLibraryRecording(id)
            opener.showApp()
        case .sharedWithMe:
            MacRootView.showShared(copyKey: nil, ownerKey: nil, selection: selection, env: env)
            opener.showApp()
        case .sharedRecording(let key):
            MacRootView.showShared(copyKey: key, ownerKey: nil, selection: selection, env: env)
            opener.showApp()
        // The redesign's pages belong to the main window's new home (`redesign-skeleton.md`).
        case .person, .space, .manageSpaces:
            opener.showApp()
        }
    }
}
