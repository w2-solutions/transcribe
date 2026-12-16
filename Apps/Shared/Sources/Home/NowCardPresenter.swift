import Observation
import SwiftUI
import TranscribeKit

/// What the Now card shares with the rest of home (tranche 2.2, `home-timeline.md` "As built (tranche 2.2)").
///
/// - `alwaysOnPanelOpen`: the iPhone's always-on panel sheet is up. Home presents it (`HomeSheets`, outside its List, so
///   a new identity for the Now card's row never closes it), and home's toast host
///   (`homeAlwaysOnToast()`) stays quiet while it is, since the panel shows its own toast. On the Mac the popover's
///   state is `MacSelection.alwaysOnPanelOpen` (which `MacRootView`'s toast host already reads); there this flag is only
///   a request the card hands on to it.
/// - `openAlwaysOnPanel()`: for home's ⋯ menu ("Always-On Listening…" while always-on is on).
@MainActor @Observable
final class NowCardPresenter {
    static let shared = NowCardPresenter()

    var alwaysOnPanelOpen = false

    func openAlwaysOnPanel() { alwaysOnPanelOpen = true }
}

extension EnvironmentValues {
    /// An import runs on home (the ⋯ menu's "Import Audio File…"): the Now card shows "Importing audio…". Set by the
    /// view that runs the import (HomeView on the iPhone; the Mac's root runs its imports without one).
    @Entry var homeIsImporting: Bool = false
}

extension View {
    /// Always-on's toast on the new home (iPhone): after a save from the Now card's pills, Stop and save, or a Keep going
    /// part, with Open and Delete, at the top of the screen as the old Library showed it; quiet while the panel is open,
    /// which shows its own. Open shows the saved recording's transcript. On the Mac this does nothing: `MacRootView`
    /// already hosts the toast for the whole window.
    func homeAlwaysOnToast() -> some View { modifier(HomeAlwaysOnToast()) }
}

private struct HomeAlwaysOnToast: ViewModifier {
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        #if os(iOS)
        content.alwaysOnToast(isSuppressed: NowCardPresenter.shared.alwaysOnPanelOpen, onOpen: { id in
            router.showTranscript(id, replacingPath: true)
        })
        #else
        content
        #endif
    }
}
