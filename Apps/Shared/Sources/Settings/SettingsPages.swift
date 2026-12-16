import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

#if os(iOS)
/// A page pushed from the iPhone's Settings root (redesign §2.6, `Route.settingsPage`):
/// - iCloud: `SyncSettingsSection`, every control, dialog and string as before (Copy sync log moved to
///   Troubleshooting);
/// - Always-on: `AlwaysOnSettingsSection` unchanged (the switch with the consent sheet the first time, the status,
///   the footnotes, the toast after a Keep going save);
/// - Troubleshooting: Copy voice matching log and Copy sync log;
/// - Sharing: `SharingSettingsSection` (people, Add Person…, Shared with me, the footnotes), whose person rows push
///   `Route.sharePerson`;
/// - Models (Summaries): `ModelListPage`, the model list as a `List` (Edit to drag, swipe to remove, Add Model), its
///   notes and Waiting;
/// - Summary instructions (Summaries): `InstructionsPage`, the editor with Save.
/// The last two are pages of their own (a `List`, a text editor), not sections in this page's scroll view.
/// The Mac-only pages (General, Recording, Shortcuts, Claude, Updates, About) are tabs of the Mac's Settings window
/// (`MacSettingsWindow`); here they show the Settings root.
struct SettingsPageView: View {
    let page: SettingsPage
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var toast = SettingsToast()

    var body: some View {
        if env.usesNewHome {
            // The redesign's pages (tranche 2.10, `SettingsRedesignPageView`); the old ones below until the swap.
            SettingsRedesignPageView(page: page)
        } else if page == .models {
            ModelListPage()
        } else if page == .summaryInstructions {
            InstructionsPage()
        } else if let title = Self.title(page) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .padding(.horizontal, DS.Space.screenInset)
                .padding(.bottom, 24)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Settings.screen)
            .navigationTitle(title)
            .inlineNavigationTitle()
            .screenBackground()
            .toast(toast.text, systemImage: toast.icon, id: toast.id)
            .modifier(PageAlwaysOnToast(isOn: page == .alwaysOn))
        } else {
            SettingsView()
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        // Each page is one section under the page's own title: its header would repeat it.
        case .icloud:
            SyncSettingsSection()
                .settingsSectionHeaderHidden()
        case .alwaysOn:
            AlwaysOnSettingsSection()
                .settingsSectionHeaderHidden()
        case .troubleshooting:
            TroubleshootingSettingsSection { toast.show($0, systemImage: $1) }
                .settingsSectionHeaderHidden()
        case .sharing:
            SharingSettingsSection()
                .settingsSectionHeaderHidden()
        default:
            EmptyView()
        }
    }

    /// The page's title, or nil for a page the iPhone does not have.
    static func title(_ page: SettingsPage) -> String? {
        switch page {
        case .icloud: "iCloud"
        case .alwaysOn: "Always-on"
        case .troubleshooting: "Troubleshooting"
        case .sharing: SharingCopy.settingsTitle
        case .models: SummaryCopy.modelsRow
        case .summaryInstructions: SummaryCopy.instructionsTitle
        // Summaries is a section of the root, not a page.
        case .general, .recording, .shortcuts, .claude, .updates, .about, .summaries: nil
        }
    }
}

/// The Always-on page's toast after turning it off saves what Keep going held ("Saved 1 h 14 min", Open, Delete).
struct PageAlwaysOnToast: ViewModifier {
    let isOn: Bool
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        if isOn {
            content.alwaysOnToast(onOpen: { router.showTranscript($0, replacingPath: true) })
        } else {
            content
        }
    }
}
#endif
