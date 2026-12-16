import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// A page of the redesigned iPhone Settings (redesign of 2026-12-16; boards S-iPhone-*; `settings-redesign.md` "As
/// built (tranche 2.10)"), pushed by `Route.settingsPage` while the new home is on (`SettingsPageView` sends it here).
/// Each page is a `SettingsListPage` (inline title, "Settings" as the back title, `AX.Settings.screen`), and sets
/// `settingsRedesign`, so the shared sections inside draw their redesigned layout with the same controls and ids:
/// Recording, General, Summaries, iCloud, Sharing, Always-on, About, and Troubleshooting (kept for the old route).
/// Models and Summary instructions stay the existing pages (`ModelListPage`, `InstructionsPage`).
struct SettingsRedesignPageView: View {
    let page: SettingsPage
    @State private var toast = SettingsToast()

    var body: some View {
        if page == .models {
            ModelListPage()
        } else if page == .summaryInstructions {
            InstructionsPage()
        } else if let title = SettingsPagesModel.title(page) {
            SettingsListPage(title) {
                content
            }
            .toast(toast.text, systemImage: toast.icon, id: toast.id)
            .modifier(PageAlwaysOnToast(isOn: page == .alwaysOn))
        } else {
            // Shortcuts, Claude and Updates are the Mac's: the root.
            SettingsHome()
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .recording:
            SpeakersSettingsSection(includesLanguage: true)
            SpeechModelsSection()
                .padding(.top, 10)
        case .general:
            GeneralSettingsSection()
        case .summaries:
            // The existing section (switch, Models, Summary instructions, footnote) under the page's title.
            SummariesSettingsSection()
                .settingsSectionHeaderHidden()
        case .icloud:
            SyncSettingsSection()
        case .sharing:
            SharingSettingsSection()
        case .alwaysOn:
            // Owned by always-on (`always-on.md`): hosted unchanged.
            AlwaysOnSettingsSection()
                .settingsSectionHeaderHidden()
        case .about:
            AboutListSection(showsAbout: true) { toast.show($0, systemImage: $1) }
        case .troubleshooting:
            AboutListSection(showsAbout: false) { toast.show($0, systemImage: $1) }
        case .shortcuts, .claude, .updates, .models, .summaryInstructions:
            EmptyView()
        }
    }
}

/// Settings → General (board S-iPhone-General): Appearance, Copy when a recording finishes, Hide filler words, the
/// copy footnote; "Tags": Tag icons and its footnote. The rows are the shared ones (`AppearanceSettingsRow`, …) in their
/// redesigned look.
struct GeneralSettingsSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                AppearanceSettingsRow()
                AutoCopySettingsRow()
                FillerWordsSettingsRow()
            }
            SettingsListFootnote(TranscriptsSettingsSection.footnote)
            SectionHeading(SettingsPagesModel.tagsHeading, style: .list)
                .padding(.top, 10)
            ListCard {
                TagIconsSettingsRow()
            }
            SettingsListFootnote(SettingsPagesModel.tagIconsFootnote(platform: .current))
        }
    }
}

/// Settings → About (board S-iPhone-About): Version "0.8.0 (412)" and Acknowledgements, the privacy line (cut with
/// "More"); "Troubleshooting": Copy voice matching log and Copy sync log; "All audio is processed on this device."
/// `showsAbout` false shows the troubleshooting part alone (the `settings:troubleshooting` route).
struct AboutListSection: View {
    let showsAbout: Bool
    let showToast: (String, String) -> Void
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            if showsAbout {
                ListCard {
                    SettingsListRow("Version", value: AboutSettingsSection.versionText)
                        .accessibilityIdentifier(AX.Settings.versionRow)
                    Button { router.path.append(.attributions) } label: {
                        SettingsListRow("Acknowledgements", accessory: .chevron)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.Settings.acknowledgementsRow)
                }
                SettingsListFootnote(SettingsPagesModel.split(env.copy.privacyDetail, sentences: 1),
                                     id: AX.Settings.privacyDetail)
                SectionHeading(SettingsPagesModel.troubleshootingHeading, style: .list)
                    .padding(.top, 10)
            }
            ListCard {
                CopyMatchLogRow(showToast: showToast)
                if env.sync != nil { CopySyncLogRow(showToast: showToast) }
            }
            SettingsListFootnote(SettingsOverview.deviceState, id: AX.Settings.footer)
        }
    }
}
