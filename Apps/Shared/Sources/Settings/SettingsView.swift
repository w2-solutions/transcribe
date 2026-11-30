import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Screen 9 (§6.9): speakers, transcription, general and about settings. The screen composes the section views in
/// `Settings/Sections/` (and the feature sections beside them), so the Mac's Settings tabs can host the same pieces.
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var toastText: String?
    @State private var toastIcon = "checkmark"
    @State private var toastID = AX.Settings.copiedToast
    #if os(macOS)
    @Environment(MacSelection.self) private var selection
    @Environment(MacWindowOpener.self) private var opener
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // SPEAKERS
                SpeakersSettingsSection { showToast($0, systemImage: $1) }

                // ALWAYS-ON (both platforms): off by default, per device. The first switch-on shows the consent sheet.
                AlwaysOnSettingsSection()

                #if os(macOS)
                // RECORDING (Mac only, when Mac audio can be recorded): microphone, both, or Mac audio only.
                RecordingSourceSection()
                #endif

                // TRANSCRIPTION
                TranscriptsSettingsSection()

                // GENERAL
                AppearanceSettingsSection()

                // ICLOUD (§8.6): off by default.
                SyncSettingsSection()

                #if os(macOS)
                // SHORTCUTS (Mac only): the global shortcuts for recording and dictation, and their permissions.
                ShortcutsSettingsSection()

                // CLAUDE (Mac only): off by default. Its toasts use this screen's overlay, so they show wherever the
                // list is scrolled.
                ClaudeSettingsSection { showToast($0, systemImage: $1, id: AX.Claude.copiedToast) }

                // UPDATES (Mac only): Sparkle's automatic-check switch, Check for Updates… and the version.
                UpdatesSettingsSection()
                #endif

                // ABOUT
                AboutSettingsSection()

                SettingsFooter()
            }
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.bottom, 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.screen)
        .navigationTitle("Settings")
        .largeNavigationTitle()
        .screenBackground()
        .toast(toastText, systemImage: toastIcon, id: toastID)
        // Turning always-on off while Keep going holds audio saves it first: "Saved 1 h 14 min" with Open and Delete.
        .alwaysOnToast(onOpen: openSavedRecording)
        .task { await env.models.refresh() }
    }

    private func showToast(_ text: String, systemImage: String, id: String = AX.Settings.copiedToast) {
        toastText = nil
        toastIcon = systemImage
        toastID = id
        Task {
            await Task.yield()
            toastText = text
        }
    }

    /// An always-on toast's Open: the saved recording's transcript (the iPhone's stack, or the Mac's main window).
    private func openSavedRecording(_ id: UUID) {
        #if os(macOS)
        if selection.sidebar == .voices { selection.sidebar = .all }
        selection.recording = id
        opener.showApp()
        #else
        router.showTranscript(id, replacingPath: true)
        #endif
    }

    /// "1.0 (1)" (kept here for `UpdatesSettingsSection`; the About section owns it).
    static var versionText: String { AboutSettingsSection.versionText }
}
