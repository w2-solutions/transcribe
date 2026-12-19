import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The window's top bar (glass build of 2026-12-19, boards Main, M-RecordMenu, M-Search): the ONE record key with
/// its menu (while recording, red with the time beside it) and the search field, floating over the top strip of the content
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

/// The top bar's record control, the window's signature (Liam, 2026-12-19: "i liked the record button when it was the
/// main logo icon"): the logo record key with its chevron, "Record From" (`MacRecordMenuItems`, also the key's
/// right-click menu). While a recording runs the same key is red with the live meter in it and stops the recording,
/// and the elapsed time takes the chevron's place. Dimmed while a dictation runs.
private struct MacTopBarRecord: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacRecordingStarter.self) private var starter

    var body: some View {
        let recorder = env.recorder
        let isActive = recorder.isActive
        let mode = mode
        HStack(spacing: 4) {
            RecordKey(mode: mode, size: .toolbar, levels: isActive ? recorder : nil,
                      label: label(mode), buttonAccessibilityID: isActive ? AX.Mac.toolbarStop : AX.MacHome.recordControl) {
                if isActive {
                    Task { await starter.stop() }
                } else {
                    starter.start(origin: .recordControl)
                }
            }
            .longPressMenu { if !isActive { MacRecordMenuItems() } }
            .help(help)
            if isActive {
                MacTopBarElapsed()
            } else {
                sourceMenu
            }
        }
        .fixedSize()
    }

    private var mode: RecordKey.Mode {
        switch env.recorder.state {
        case .starting: .starting
        case .recording: .recording
        case .paused: .paused
        case .stopping: .stopping
        case .idle: starter.isBlockedByDictation ? .disabled : starter.isStarting ? .starting : .idle
        }
    }

    private func label(_ mode: RecordKey.Mode) -> String {
        guard env.recorder.isActive else { return RecordMenuModel.buttonTitle }
        return switch mode {
        case .starting: "Starting recording"
        case .stopping: "Saving recording"
        case .paused: "Stop recording, paused"
        default: "Stop recording"
        }
    }

    private var help: String {
        if env.recorder.isActive { return "Stop Recording (⌘.)" }
        return starter.isBlockedByDictation ? RecordingSourceCopy.recordDisabledWhileDictating
            : RecordingSourceCopy.recordHelp(env.recordingSource)
    }

    private var sourceMenu: some View {
        let blocked = starter.isBlockedByDictation || starter.isStarting
        return Menu {
            MacRecordMenuItems()
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(DS.Colour.secondary)
                .frame(width: 24, height: GlassMetrics.groupHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(blocked)
        .opacity(blocked ? 0.45 : 1)
        .help(RecordingSourceCopy.recordFromTitle)
        .accessibilityLabel(RecordingSourceCopy.recordFromTitle)
        .accessibilityValue(RecordingSourceCopy.title(env.recordingSource))
        .accessibilityIdentifier(AX.MacHome.source)
    }
}

/// "12:04" beside the red key: a view of its own, so only the time redraws as it ticks.
private struct MacTopBarElapsed: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        Text(DisplayFormat.duration(env.recorder.elapsed))
            .font(.system(size: 14, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(DS.Colour.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .accessibilityLabel("Recording time")
            .accessibilityValue(DisplayFormat.duration(env.recorder.elapsed))
    }
}
