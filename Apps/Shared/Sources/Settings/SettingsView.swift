import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings (redesign §2.6). The iPhone root is short: iCloud and Always-on listening (each a page of its own), then
/// Recording, Transcripts, General and About, and the footer. Settings keep defaults, privacy statements and one-time
/// setup; choices for a recording or a transcript are offered where the user acts.
///
/// The screen composes the section views in `Settings/Sections/` (and the feature sections beside them), so the
/// Mac's Settings tabs host the same pieces. Until the Mac's tabbed window replaces it there, the Mac shows every
/// section in one scrolling list.
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var toast = SettingsToast()
    #if os(macOS)
    @Environment(MacSelection.self) private var selection
    @Environment(MacWindowOpener.self) private var opener
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                #if os(macOS)
                macSections
                #else
                phoneRoot
                #endif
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
        .toast(toast.text, systemImage: toast.icon, id: toast.id)
        #if os(macOS)
        // Turning always-on off while Keep going holds audio saves it first: "Saved 1 h 14 min" with Open and Delete.
        // (On the iPhone the switch is on the Always-on page, which shows that toast.)
        .alwaysOnToast(onOpen: openSavedRecording)
        #endif
        .task { await env.models.refresh() }
    }

    #if !os(macOS)
    /// The iPhone root (§2.6).
    @ViewBuilder private var phoneRoot: some View {
        SettingsCard {
            if env.sync != nil {
                Button { router.path.append(.settingsPage(.icloud)) } label: {
                    ValueRow(systemImage: "icloud", tint: .accent, title: "iCloud", value: Self.syncValue(env))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Settings.syncRow)
            }
            Button { router.path.append(.settingsPage(.alwaysOn)) } label: {
                ValueRow(systemImage: "ear", tint: .accent, title: AlwaysOnCopy.settingsToggle,
                         value: Self.alwaysOnValue(env))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(AX.Settings.alwaysOnRow)
        }
        .padding(.top, 12)

        // RECORDING: Language, Identify speakers, Recognise saved voices and the footnote.
        SpeakersSettingsSection()

        // TRANSCRIPTS: Copy when a recording finishes, Hide filler words and the copy footnote.
        TranscriptsSettingsSection()

        // GENERAL: Appearance.
        AppearanceSettingsSection()

        // ABOUT: Speech models, Privacy, Acknowledgements, Troubleshooting, Version.
        AboutSettingsSection()
    }
    #endif

    #if os(macOS)
    /// Every section in one list, until the Mac's tabbed Settings window hosts them (§3.7).
    @ViewBuilder private var macSections: some View {
        AppearanceSettingsSection()
        TranscriptsSettingsSection()
        // RECORDING (Mac only, when Mac audio can be recorded): the default source.
        RecordingSourceSection()
        SettingsCard { LanguageSettingsRow(); ModelSettingsRow() }.padding(.top, 14)
        SpeakersSettingsSection()
        AlwaysOnSettingsSection()
        SyncSettingsSection()
        ShortcutsSettingsSection()
        // Its toasts use this screen's overlay, so they show wherever the list is scrolled.
        ClaudeSettingsSection { toast.show($0, systemImage: $1, id: AX.Claude.copiedToast) }
        UpdatesSettingsSection()
        AboutSettingsSection()
        TroubleshootingSettingsSection { toast.show($0, systemImage: $1) }
    }
    #endif

    /// The iCloud row's value: "Off", "On · Up to date", "Syncing" or "Paused".
    static func syncValue(_ env: AppEnvironment) -> String {
        guard env.settings.syncEnabled, let status = env.sync?.status else { return "Off" }
        switch status {
        case .off: return "Off"
        case .joining, .syncing: return "Syncing"
        case .paused: return "Paused"
        case .idle: return "On · Up to date"
        }
    }

    /// The Always-on row's value: "Off", "Listening", "Paused" or "Not available".
    static func alwaysOnValue(_ env: AppEnvironment) -> String {
        let alwaysOn = env.alwaysOn
        if !alwaysOn.mayChangeSetting || alwaysOn.status.isUnavailable { return "Not available" }
        guard env.settings.alwaysOn else { return "Off" }
        switch alwaysOn.status {
        case .listening, .starting: return "Listening"
        case .off: return "Off"
        default: return "Paused"
        }
    }

    #if os(macOS)
    /// An always-on toast's Open: the saved recording's transcript in the Mac's main window.
    private func openSavedRecording(_ id: UUID) {
        if selection.sidebar == .voices { selection.sidebar = .all }
        selection.recording = id
        opener.showApp()
    }
    #endif

    /// "1.0 (1)" (kept here for `UpdatesSettingsSection`; the About section owns it).
    static var versionText: String { AboutSettingsSection.versionText }
}

/// A Settings screen's toast ("Log copied"): restarted on every show, so the same text shows again.
@MainActor @Observable
final class SettingsToast {
    var text: String?
    var icon = "checkmark"
    var id = AX.Settings.copiedToast

    func show(_ text: String, systemImage: String, id: String = AX.Settings.copiedToast) {
        self.text = nil
        icon = systemImage
        self.id = id
        Task {
            await Task.yield()
            self.text = text
        }
    }
}
