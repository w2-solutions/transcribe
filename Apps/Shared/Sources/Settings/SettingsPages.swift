import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

#if os(iOS)
// The iPhone's Settings pages (`Route.settingsPage`) are `SettingsRedesignPageView` (`SettingsPhonePages.swift`,
// `settings-redesign.md`). The old pages (`SettingsPageView`, under the old root `SettingsView`) were removed at the swap
// (2026-12-16, tranche 3.1).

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
