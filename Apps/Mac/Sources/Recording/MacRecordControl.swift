import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The toolbar's one record control (redesign §3.5.1): the record key itself, prominent, with "Record" beside it, in a
/// capsule the size of the live strip that replaces it while recording. A click records with this Mac's source
/// through `MacRecordingStarter`; touch and hold (or the chevron) opens its menu: pick another source (remembered,
/// then recorded with), import audio, or turn on always-on listening. Without Mac audio it is a plain button with no
/// menu.
///
/// It is a custom toolbar view drawn by SwiftUI (`RecordKeyMark`), never a toolbar image: AppKit greyed the image
/// label whenever another app was in front, which is exactly when a call is recorded.
struct MacRecordControl: View {
    let onRecord: () -> Void
    let onPick: (CaptureSources) -> Void
    let onImport: () -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacSelection.self) private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let source = env.recordingSource
        let blocked = starter.isBlockedByDictation
        let help = blocked ? RecordingSourceCopy.recordDisabledWhileDictating : RecordingSourceCopy.recordHelp(source)
        HStack(spacing: 0) {
            if env.macAudioAvailable {
                Menu {
                    menuContent
                } label: {
                    face
                } primaryAction: {
                    onRecord()
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(help)
                .accessibilityLabel("Start recording")
                .accessibilityValue(RecordingSourceCopy.title(source))
                .accessibilityIdentifier(AX.Mac.toolbarRecordSourceMenu)
                // The same menu on a click, for people who never touch and hold.
                Menu {
                    menuContent
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(width: 22, height: 30)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(RecordingSourceCopy.recordFromTitle)
                .accessibilityLabel(RecordingSourceCopy.recordFromTitle)
                .accessibilityIdentifier(AX.Mac.toolbarRecordMenu)
            } else {
                Button(action: onRecord) { face }
                    .buttonStyle(.plain)
                    .help(help)
                    .accessibilityLabel("Start recording")
                    .accessibilityIdentifier(AX.Mac.toolbarRecord)
            }
        }
        .padding(.trailing, env.macAudioAvailable ? 4 : 10)
        .frame(height: 30)
        .background {
            Capsule(style: .continuous)
                .fill(DS.Colour.neutralFill.opacity(isHovered ? 1 : 0.6))
        }
        .glassEffect(.regular.interactive(), in: .capsule)
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .disabled(blocked)
    }

    /// The key and "Record": the app's record key at 24 pt, in colour whatever the window's state.
    private var face: some View {
        HStack(spacing: 7) {
            RecordKeyMark(diameter: 24)
            Text(RecordingSourceCopy.recordTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
        }
        .padding(.leading, 3)
        .padding(.trailing, 4)
        .frame(height: 30)
        .contentShape(Capsule())
    }

    @ViewBuilder private var menuContent: some View {
        let current = env.settings.recordingSource
        Section(RecordingSourceCopy.recordFromTitle) {
            ForEach(RecordSourceOrder.all, id: \.self) { option in
                Toggle(isOn: Binding(get: { current == option }, set: { if $0 { onPick(option) } })) {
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
