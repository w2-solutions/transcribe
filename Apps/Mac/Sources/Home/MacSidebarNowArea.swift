import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The sidebar's pinned Now area (glass build of 2026-12-19, board Main; `MacSidebarNow`): under "Now", the running
/// recording's line, the Now card (`NowCardView()`, which left the timeline column), "Always-on · Off" with Turn On
/// while always-on is offered and the card is not about it, and the place line ("On this Mac · iCloud on", a button
/// to Settings → iCloud, amber while sync is paused). A plain card inside the glass sidebar, as wide as the sidebar's
/// rows.
struct MacSidebarNowArea: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacSelection.self) private var selection
    @Environment(AppUpdater.self) private var updater
    @Environment(MacShortcuts.self) private var shortcuts
    @Environment(\.homeIsImporting) private var isImporting
    /// One recording at most: only whether the library is empty matters (as the Now card's own read).
    @Query private var anyRecording: [Recording]

    init() {
        var descriptor = FetchDescriptor<Recording>()
        descriptor.fetchLimit = 1
        _anyRecording = Query(descriptor)
    }

    var body: some View {
        let app = NowCard.Input.AppState(libraryIsEmpty: anyRecording.isEmpty,
                                         recordingScreenShown: router.isRecordingPresented,
                                         isImporting: isImporting, macAudioAvailable: env.macAudioAvailable,
                                         updateVersion: updater.pendingVersion,
                                         shortcutsNeedPermission: shortcuts.showsPermissionNote)
        let card = NowCard.resolve(.current(env, app: app))
        let status: SyncStatus = env.sync.map { env.settings.syncEnabled ? $0.status : .off } ?? .off
        let now = MacSidebarNow.make(card: card, alwaysOnOffered: AlwaysOnMenuItem.isOffered(env),
                                     placeLine: MacHomeFooter.text(status: status, copy: env.copy),
                                     placeIsProblem: status.isPaused)
        let recording = env.recorder.isActive
        VStack(alignment: .leading, spacing: 8) {
            InspectorSectionHeading(MacSidebarNow.heading)
            if recording {
                MacSidebarRecordingLine()
            }
            // While a recording runs its line above says so; the card then shows only when it has more to say (a
            // notice under the recording).
            if now.showsCard, !(recording && Self.isOnlyTheRecording(card)) {
                NowCardView()
            }
            if let offer = now.alwaysOnOffer {
                HStack(spacing: 6) {
                    Image(systemName: "circle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityHidden(true)
                    Text(offer)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 2)
                    Button(MacSidebarNow.turnOn) { AlwaysOnMenuItem.choose(env: env, selection: selection) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colour.accentText)
                        .help(AlwaysOnMenuItem.title)
                        .accessibilityLabel("Turn on always-on listening")
                        .accessibilityIdentifier(AX.MacShell.nowAlwaysOnTurnOn)
                }
            }
            MacHomeFooter(text: now.placeLine, isProblem: now.placeIsProblem)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Colour.glassUnderlay))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacShell.now)
    }

    /// The card would show the recording and nothing else.
    private static func isOnlyTheRecording(_ card: NowCard) -> Bool {
        guard case .recording? = card.main else { return false }
        return card.notice == nil
    }
}

/// The running recording in the Now area: a red dot, "Recording" or "Recording paused", the elapsed time. A click
/// shows the recording where it lives: the main window's detail pane, or the recording window after Pop Out or a start
/// from the shortcut, the menu bar item or a call prompt. A view of its own, so only this line redraws as the time
/// ticks.
private struct MacSidebarRecordingLine: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacSelection.self) private var selection
    @Environment(MacWindowOpener.self) private var opener
    @State private var home = MacHomeState.shared

    var body: some View {
        let recorder = env.recorder
        let isPaused: Bool = if case .paused = recorder.state { true } else { false }
        Button {
            if home.recordingPlacement == .pane {
                home.show(.recordings)
                selection.showsLiveRecording = true
            } else {
                router.presentRecording()
                opener.open("recording")
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(DS.Colour.record)
                    .frame(width: 8, height: 8)
                    .opacity(isPaused ? 0.45 : 1)
                    .accessibilityHidden(true)
                Text(isPaused ? "Recording paused" : "Recording")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(DisplayFormat.duration(recorder.elapsed))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(DS.Colour.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(DS.Colour.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show the recording")
        .accessibilityLabel("\(isPaused ? "Recording paused" : "Recording"), \(DisplayFormat.spokenDuration(recorder.elapsed))")
        .accessibilityHint("Shows the recording")
        .accessibilityIdentifier(AX.Mac.toolbarRecordingPill)
    }
}

/// The place line at the foot of the Now area ("On this Mac · iCloud on"; `SyncCopy.footer`), a button to
/// Settings → iCloud. Amber while sync is paused.
struct MacHomeFooter: View {
    let text: String
    let isProblem: Bool

    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(\.openSettings) private var openSettings

    /// The line's words, in the Mac's wording.
    @MainActor static func text(status: SyncStatus, copy: DeviceCopy) -> String {
        SyncCopy.footer(status, copy: DeviceCopy(platform: .mac, syncOn: copy.syncOn,
                                                 cloudCopyKept: copy.cloudCopyKept, claudeOn: copy.claudeOn))
    }

    var body: some View {
        Button {
            navigator.tab = .icloud
            openSettings()
        } label: {
            Text(text)
                .font(DS.Typo.caption)
                .foregroundStyle(isProblem ? DS.Colour.warningText : DS.Colour.secondary)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("iCloud settings")
        .accessibilityHint("Opens Settings, iCloud")
        .accessibilityIdentifier(AX.MacHome.footer)
    }
}
