import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The main window's one record control (round 2, D6): floating on glass at the bottom centre of the list column, the
/// place Voice Memos uses and the iPhone Library's dock has. Idle it is the app's record key at window size with an
/// attached chevron; while recording, the live strip with its stop button takes the same place.
///
/// Placed by `MacRootView` in a `safeAreaBar(edge: .bottom)` over the list column (recordings and voices), so the
/// list's content is inset and its last row is never hidden behind it.
struct MacRecordDock: View {
    let onRecord: () -> Void
    let onPick: (CaptureSources) -> Void
    let onImport: () -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if env.recorder.isActive {
                MacLiveStripDock()
                    .transition(.blurReplace)
            } else {
                MacRecordControl(onRecord: onRecord, onPick: onPick, onImport: onImport)
                    .transition(.blurReplace)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.3), value: env.recorder.isActive)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
}

/// The record key and its chevron (D6). A click on the key records with this Mac's source through
/// `MacRecordingStarter`; the chevron (`mac.toolbar.record.menu`) or a right-click on the key opens the menu: pick
/// another source (remembered, then recorded with), import audio, or turn on always-on listening. Without Mac audio
/// there is no chevron and the menu has no sources (a right-click still offers Import and Always-On).
///
/// Drawn by SwiftUI (`RecordKey`), so it stays in colour in an inactive window, which is exactly when a call is
/// recorded. The key and the chevron share one glass container, so they read as one attached control.
struct MacRecordControl: View {
    let onRecord: () -> Void
    let onPick: (CaptureSources) -> Void
    let onImport: () -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacSelection.self) private var selection

    /// The key's ring, about 52 pt (the window-size key is 58).
    static let keyScale: CGFloat = 0.9
    static let chevronSide: CGFloat = 28
    static let chevronGap: CGFloat = 4

    var body: some View {
        let source = env.recordingSource
        let blocked = starter.isBlockedByDictation
        let help = blocked ? RecordingSourceCopy.recordDisabledWhileDictating : RecordingSourceCopy.recordHelp(source)
        // The key itself sits on the column's centre line; the chevron hangs off its trailing side, balanced by an
        // empty slot of the same width on the other side, so the control reads as centred however wide the column is.
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: Self.chevronGap) {
                if env.macAudioAvailable {
                    Color.clear.frame(width: Self.chevronSide, height: Self.chevronSide).accessibilityHidden(true)
                }
                key(blocked: blocked)
                    .help(help)
                    .accessibilityValue(env.macAudioAvailable ? RecordingSourceCopy.title(source) : "")
                    .accessibilityIdentifier(env.macAudioAvailable ? AX.Mac.toolbarRecordSourceMenu : AX.Mac.toolbarRecord)
                if env.macAudioAvailable {
                    chevron
                        .disabled(blocked)
                }
            }
        }
    }

    private func key(blocked: Bool) -> some View {
        let full = RecordKeyGeometry.window.hit
        let mode: RecordKey.Mode = starter.isStarting ? .starting : (blocked ? .disabled : .idle)
        return RecordKey(mode: mode, size: .window, levels: nil, label: "Start recording", action: onRecord)
            .longPressMenu { menuContent }
            .scaleEffect(Self.keyScale)
            .frame(width: full * Self.keyScale, height: full * Self.keyScale)
    }

    /// The menu on a click, for people who never right-click: a small glass disc attached to the key.
    private var chevron: some View {
        Menu {
            menuContent
        } label: {
            Image(systemName: "chevron.up")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(DS.Colour.secondary)
                .frame(width: Self.chevronSide, height: Self.chevronSide)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .glassEffect(.regular.interactive(), in: .circle)
        .help(RecordingSourceCopy.recordFromTitle)
        .accessibilityLabel(RecordingSourceCopy.recordFromTitle)
        .accessibilityIdentifier(AX.Mac.toolbarRecordMenu)
    }

    @ViewBuilder private var menuContent: some View {
        if env.macAudioAvailable {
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
        }
        Button("Import Audio…", action: onImport)
            .keyboardShortcut("o")
        if AlwaysOnMenuItem.isOffered(env) {
            Button(AlwaysOnMenuItem.title) { AlwaysOnMenuItem.choose(env: env, selection: selection) }
        }
    }
}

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
