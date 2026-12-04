import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

#if os(iOS)
/// Settings (redesign §2.6). The iPhone root is short: iCloud and Always-on listening (each a page of its own), then
/// Recording, Transcripts, Summaries, General and About, and the footer. Settings keep defaults, privacy statements and one-time
/// setup; choices for a recording or a transcript are offered where the user acts.
///
/// The screen composes the section views in `Settings/Sections/` (and the feature sections beside them); the Mac's
/// tabbed Settings window (`MacSettingsWindow`) hosts the same pieces, so this screen is the iPhone's only.
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var toast = SettingsToast()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                phoneRoot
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
        .task { await env.models.refresh() }
    }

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
            if env.sync?.sharing != nil || env.sharedWithMe != nil {
                Button { router.path.append(.settingsPage(.sharing)) } label: {
                    ValueRow(systemImage: "person.2", tint: .accent, title: SharingCopy.settingsTitle,
                             value: Self.sharingValue(env))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Settings.sharingRow)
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

        // SUMMARIES: Summarise recordings automatically, the Model row and the footnote (no page).
        SummariesSettingsSection()

        // GENERAL: Appearance.
        AppearanceSettingsSection()

        // ABOUT: Speech models, Privacy, Acknowledgements, Troubleshooting, Version.
        AboutSettingsSection()
    }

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

    /// The Sharing row's value: "None", "1 person", "2 people", or "Receiving from Sam".
    static func sharingValue(_ env: AppEnvironment) -> String {
        let people = env.sync?.sharing?.people().count ?? 0
        let senders = env.sharedWithMe?.senders().map { SharedSenderItem($0).shownName } ?? []
        return SharingCopy.settingsValue(people: people, senders: senders)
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
}
#endif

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
