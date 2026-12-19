import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The window's top bar (glass build of 2026-12-19, boards Main, M-RecordMenu, M-Search): the ONE Record capsule with
/// its menu (while recording, "Stop · 12:04") and the search field, floating over the top strip of the content
/// (`MacHomeMetrics.topBarHeight`; the list columns leave that strip free through `MacHomeHeader`). On Recordings its
/// trailing `MacHomeMetrics.toolbarReserve` stays free for the transcript's toolbar groups, which the transcript draws
/// in the same strip; on People it keeps to the list's width, over the list's own strip. While the sidebar is hidden
/// its Show Sidebar button leads.
struct MacTopBar: View {
    @Environment(AppEnvironment.self) private var env
    @State private var home = MacHomeState.shared
    /// The content's width (the bar spans it).
    @State private var width: CGFloat = 1048

    /// The sidebar shows beside the bar (`MacHomeLayout.fit`: wanted, and the window has room for it).
    private let sidebarShown: Bool

    init(sidebarShown: Bool = true) {
        self.sidebarShown = sidebarShown
    }

    var body: some View {
        // No sidebar beside the bar (hidden by choice, or the window is too narrow): the bar keeps the window's edge.
        let sidebarHidden = !sidebarShown
        let onPeople = home.pane == .people
        HStack(spacing: 10) {
            // Show Sidebar only where it was hidden by choice; a narrow window brings it back by itself when widened.
            if env.settings.macSidebarHidden {
                GlassToolbarGroup {
                    GlassToolbarButton(systemImage: "sidebar.left", help: "Show Sidebar",
                                       id: AX.MacShell.sidebarToggle) {
                        // After the click, as Hide Sidebar does (`MacHomeSidebar`): this button goes too.
                        Task { env.settings.macSidebarHidden = false }
                    }
                }
            }
            MacTopBarRecord()
            Group {
                if onPeople {
                    MacPeopleSearchField()
                } else {
                    MacTopBarSearch()
                }
            }
            .frame(minWidth: 120, maxWidth: MacHomeMetrics.searchMaxWidth)
            if !onPeople {
                Spacer(minLength: MacHomeMetrics.toolbarReserve)
            }
        }
        // With no sidebar the window's own buttons sit at the bar's start.
        .padding(.leading, sidebarHidden ? GlassWindowChrome.buttonsWidth : 4)
        .padding(.trailing, 12)
        // People: over the list only, so nothing floats on the person's pane beside it.
        .frame(width: onPeople ? max(MacHomeMetrics.listMinWidth, MacListDivider.width(env: env, available: width)) : nil,
               alignment: .leading)
        .frame(height: MacHomeMetrics.topBarHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacShell.topBar)
    }
}

/// The top bar's record control: the red capsule "Record" with its menu (`MacRecordMenuItems`), or "Stop · 12:04"
/// while a recording runs. Disabled while a dictation runs or a start is under way.
private struct MacTopBarRecord: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacRecordingStarter.self) private var starter

    var body: some View {
        if env.recorder.isActive {
            MacTopBarStop()
        } else {
            let source = env.recordingSource
            let blocked = starter.isBlockedByDictation
            RecordCapsule(title: RecordMenuModel.buttonTitle,
                          isEnabled: !blocked && !starter.isStarting,
                          buttonID: AX.MacHome.recordControl,
                          menuID: AX.MacHome.source,
                          menuValue: RecordingSourceCopy.title(source),
                          menuLabel: "Record From",
                          action: { starter.start(origin: .recordControl) },
                          menu: { MacRecordMenuItems() })
                .help(blocked ? RecordingSourceCopy.recordDisabledWhileDictating : RecordingSourceCopy.recordHelp(source))
        }
    }
}

/// "Stop · 12:04": a view of its own, so only the capsule redraws as the time ticks.
private struct MacTopBarStop: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacRecordingStarter.self) private var starter

    var body: some View {
        let recorder = env.recorder
        let stopping: Bool = if case .stopping = recorder.state { true } else { false }
        RecordCapsule(title: RecordMenuModel.stopTitle(elapsed: DisplayFormat.duration(recorder.elapsed)),
                      systemImage: "stop.fill",
                      isEnabled: !stopping,
                      buttonID: AX.Mac.toolbarStop,
                      action: { Task { await starter.stop() } })
            .help("Stop Recording (⌘.)")
    }
}
