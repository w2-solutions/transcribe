import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The old main window's record controls (`MacRecordDock`, `MacRecordControl`, `MacRecordCapsule`,
// `MacHomeRecordDock`, `MacRecordMenuContent`) went with the old root at the swap (2026-12-16); the home draws its own
// record key and menu (`MacTimelineColumn`).

/// While recording, in the record key's place (D6): the live strip (bars, elapsed time, a chevron; a click brings the
/// Recording window to the front) and a stop button beside it, in one glass container.
struct MacLiveStripDock: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacWindowOpener.self) private var opener
    @State private var stopHovered = false

    var body: some View {
        let recorder = env.recorder
        let isPaused: Bool = if case .paused = recorder.state { true } else { false }
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                LiveStrip(size: .dock, isPaused: isPaused,
                          elapsed: DisplayFormat.duration(recorder.elapsed),
                          spokenElapsed: DisplayFormat.spokenDuration(recorder.elapsed),
                          levels: recorder,
                          onShow: {
                              router.presentRecording()
                              opener.open("recording")
                          },
                          onStop: nil)
                    .help("Show the recording")
                    .accessibilityIdentifier(AX.Mac.toolbarRecordingPill)
                Button { Task { await starter.stop() } } label: {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(DS.Colour.record)
                        .frame(width: 16, height: 16)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(DS.Colour.neutralFill.opacity(stopHovered ? 1 : 0.6)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .onHover { stopHovered = $0 }
                .help("Stop Recording (⌘.)")
                .accessibilityLabel("Stop recording")
                .accessibilityIdentifier(AX.Mac.toolbarStop)
            }
        }
    }
}

/// "Always-On Listening…" in the record control's menu and the menu bar item: offered only while always-on is off and
/// can be turned on here. The first time it opens the consent sheet in the main window; afterwards it turns always-on
/// on.
@MainActor enum AlwaysOnMenuItem {
    static let title = "Always-On Listening…"

    static func isOffered(_ env: AppEnvironment) -> Bool {
        !env.settings.alwaysOn && env.alwaysOn.mayChangeSetting && env.alwaysOn.unavailableFootnote(whileOff: true) == nil
    }

    static func choose(env: AppEnvironment, selection: MacSelection) {
        guard isOffered(env) else { return }
        if env.settings.alwaysOnConsentShown {
            Task { await env.alwaysOn.enable() }
        } else {
            selection.alwaysOnConsentRequested = true
        }
    }
}
