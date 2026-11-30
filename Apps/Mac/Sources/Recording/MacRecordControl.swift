import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The toolbar's one record control (redesign §3.5.1): a click records with this Mac's source through
/// `MacRecordingStarter`; its menu picks another source (remembered, then recorded with), imports audio, or turns on
/// always-on listening. The label is a still image, the record key drawn small plus the source's glyph, rendered once
/// per source and appearance (`RecordKeyGlyph`): never a live canvas in a menu label. Without Mac audio it is a plain
/// button with the key alone.
struct MacRecordControl: View {
    let onRecord: () -> Void
    let onPick: (CaptureSources) -> Void
    let onImport: () -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacSelection.self) private var selection
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let source = env.recordingSource
        let blocked = starter.isBlockedByDictation
        let help = blocked ? RecordingSourceCopy.recordDisabledWhileDictating : RecordingSourceCopy.recordHelp(source)
        Group {
            if env.macAudioAvailable {
                Menu {
                    Section(RecordingSourceCopy.recordFromTitle) {
                        ForEach(RecordSourceOrder.all, id: \.self) { option in
                            Toggle(isOn: Binding(get: { env.settings.recordingSource == option },
                                                 set: { if $0 { onPick(option) } })) {
                                Label(RecordingSourceCopy.title(option), systemImage: RecordingSourceCopy.symbol(option))
                            }
                            .accessibilityIdentifier(AX.Mac.toolbarRecordSource(option.rawValue))
                        }
                    }
                    .disabled(env.recorder.isActive)
                    Divider()
                    Button("Import Audio…", action: onImport)
                        .keyboardShortcut("o")
                    if AlwaysOnMenuItem.isOffered(env) {
                        Button(AlwaysOnMenuItem.title) { AlwaysOnMenuItem.choose(env: env, selection: selection) }
                    }
                } label: {
                    label(symbol: RecordingSourceCopy.symbol(source))
                } primaryAction: {
                    onRecord()
                }
                .menuStyle(.button)
                .accessibilityIdentifier(AX.Mac.toolbarRecordSourceMenu)
            } else {
                Button(action: onRecord) { label(symbol: nil) }
                    .accessibilityIdentifier(AX.Mac.toolbarRecord)
            }
        }
        .disabled(blocked)
        .help(help)
        .accessibilityLabel("Start recording")
        .accessibilityValue(env.macAudioAvailable ? RecordingSourceCopy.title(source) : "")
    }

    private func label(symbol: String?) -> some View {
        // `colorScheme` is read so an appearance change draws the image again (it is cached per appearance).
        let _ = colorScheme
        return Label {
            Text(RecordingSourceCopy.recordTitle)
        } icon: {
            Image(nsImage: RecordKeyGlyph.image(source: symbol, scale: displayScale))
        }
    }
}

/// While recording, the toolbar's live strip (redesign §3.5.2): bars, elapsed time and a stop button. A click on the
/// strip brings the Recording window to the front.
struct MacToolbarLiveStrip: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacWindowOpener.self) private var opener

    var body: some View {
        let recorder = env.recorder
        let isPaused: Bool = if case .paused = recorder.state { true } else { false }
        LiveStrip(size: .toolbar, isPaused: isPaused,
                  elapsed: DisplayFormat.duration(recorder.elapsed),
                  spokenElapsed: DisplayFormat.spokenDuration(recorder.elapsed),
                  levels: recorder,
                  onShow: {
                      router.presentRecording()
                      opener.open("recording")
                  },
                  onStop: { Task { await starter.stop() } },
                  stopAccessibilityID: AX.Mac.toolbarStop)
            .accessibilityIdentifier(AX.Mac.toolbarRecordingPill)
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
