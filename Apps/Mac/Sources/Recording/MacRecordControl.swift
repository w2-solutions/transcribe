import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The main window's one record control (round 2, D6): floating on glass at the bottom centre of the list column, the
/// place Voice Memos uses and the iPhone Library's dock has. Idle it is the app's record key at window size with an
/// attached chevron; while recording, the live strip with its stop button takes the same place.
///
/// Placed by `MacRootView` in a `safeAreaBar(edge: .bottom)` over the list column (recordings and voices), so the
/// list's content is inset and its last row is never hidden behind it. The redesign's home (board A2-Mac) places it
/// through `MacHomeRecordDock` with `style: .capsule`.
struct MacRecordDock: View {
    /// `.key`: the record key with its chevron (round 2, D6; the three-column window). `.capsule`: the key and "New
    /// Recording" with the source in one glass capsule (the redesign's home, board A2-Mac). Both turn into the live
    /// strip while recording.
    enum Style { case key, capsule }

    var style: Style = .key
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
                switch style {
                case .key:
                    MacRecordControl(onRecord: onRecord, onPick: onPick, onImport: onImport)
                        .transition(.blurReplace)
                case .capsule:
                    MacRecordCapsule(onRecord: onRecord, onPick: onPick, onImport: onImport)
                        .transition(.blurReplace)
                }
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.3), value: env.recorder.isActive)
        .frame(maxWidth: .infinity)
        // The capsule's home lays out the room around it (the fade, the privacy footer under it).
        .padding(.top, style == .key ? 8 : 0)
        .padding(.bottom, style == .key ? 16 : 0)
    }
}

/// The record control of the redesign's home (board A2-Mac; `home-timeline.md` "Mac home"), with no arguments, for
/// `MacHomeView`'s Recordings column: every start goes through `MacRecordingStarter` as the three-column window's
/// does (`MacRootView.record`/`pick`), and Import Audio… asks `MacRootView` through `MacSelection.importRequested`, as
/// File → Import Audio… does. The home puts it at the bottom over its fade, with the privacy footer under it.
struct MacHomeRecordDock: View {
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacSelection.self) private var selection

    var body: some View {
        MacRecordDock(style: .capsule,
                      onRecord: { starter.start(origin: .recordControl) },
                      onPick: { source in starter.record(from: source, origin: .recordControl) },
                      onImport: { selection.importRequested = true })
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
        let mode: RecordKey.Mode = starter.isStarting ? .starting : (blocked ? .disabled : .idle)
        // The compact key is drawn at its own size. Shrinking the window key with `scaleEffect` left its glass full
        // size and off centre behind it (the glass container does not follow the transform).
        return RecordKey(mode: mode, size: .compact, levels: nil, label: "Start recording", action: onRecord)
            .longPressMenu { menuContent }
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

    private var menuContent: some View {
        MacRecordMenuContent(onPick: onPick, onImport: onImport)
    }
}

/// The record control's menu, for the key's chevron and right-click and the capsule's source line: with Mac audio the
/// sources under "Record From" (picking one remembers it, then records with it; disabled while recording), then Import
/// Audio… and, when it can be turned on here, Always-On Listening….
struct MacRecordMenuContent: View {
    let onPick: (CaptureSources) -> Void
    let onImport: () -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection

    var body: some View {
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

/// The redesign's record control (board A2-Mac): the record key (`RecordKey`, `.compact`, 58 pt; seven bars, contracts
/// decision 8) and, beside it, "New Recording" over this Mac's source with a chevron ("Microphone and Mac audio"), in
/// one glass capsule (4 pt round the key, 16 pt after the words). A click on the key records with the source; the
/// words open the record menu (`MacRecordMenuContent`: pick a source and record with it, Import Audio…, Always-On
/// Listening…), as does a right-click on the key. Without Mac audio the words read "Microphone" with no chevron and
/// record, as the key does; their right-click and the key's still offer Import and Always-On. Disabled while a
/// dictation runs, as the key-and-chevron control is.
struct MacRecordCapsule: View {
    let onRecord: () -> Void
    let onPick: (CaptureSources) -> Void
    let onImport: () -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(MacRecordingStarter.self) private var starter

    /// The capsule's words.
    static let title = "New Recording"

    var body: some View {
        let source = env.recordingSource
        let blocked = starter.isBlockedByDictation
        let help = blocked ? RecordingSourceCopy.recordDisabledWhileDictating : RecordingSourceCopy.recordHelp(source)
        let mode: RecordKey.Mode = starter.isStarting ? .starting : (blocked ? .disabled : .idle)
        // The words open the menu with Mac audio ("Record From"), else they record as the key does.
        let wordsHelp = blocked || !env.macAudioAvailable ? help : RecordingSourceCopy.recordFromTitle
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                RecordKey(mode: mode, size: .compact, levels: nil, label: "Start recording", action: onRecord)
                    .longPressMenu { MacRecordMenuContent(onPick: onPick, onImport: onImport) }
                    .help(help)
                    .accessibilityValue(RecordingSourceCopy.title(source))
                    .accessibilityIdentifier(AX.MacHome.recordControl)
                words(source: source)
                    .disabled(blocked)
                    .help(wordsHelp)
            }
            .padding(.leading, 4)
            .padding(.trailing, 16)
            .padding(.vertical, 4)
            .glassEffect(.regular, in: .capsule)
        }
    }

    /// "New Recording" over the source: the record menu with Mac audio, else a second way to record.
    @ViewBuilder private func words(source: CaptureSources) -> some View {
        if env.macAudioAvailable {
            Menu {
                MacRecordMenuContent(onPick: onPick, onImport: onImport)
            } label: {
                wordsLabel(source: source, showsChevron: true)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Self.title)
            .accessibilityValue(RecordingSourceCopy.title(source))
            .accessibilityIdentifier(AX.MacHome.source)
        } else {
            Button(action: onRecord) {
                wordsLabel(source: source, showsChevron: false)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .contextMenu { MacRecordMenuContent(onPick: onPick, onImport: onImport) }
            .accessibilityLabel(Self.title)
            .accessibilityValue(RecordingSourceCopy.title(source))
            .accessibilityIdentifier(AX.MacHome.source)
        }
    }

    private func wordsLabel(source: CaptureSources, showsChevron: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Self.title)
                .font(DS.Typo.listTitle)
                .foregroundStyle(DS.Colour.ink)
            HStack(spacing: 3) {
                Text(RecordingSourceCopy.title(source))
                if showsChevron {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .font(DS.Typo.listMeta)
            .foregroundStyle(DS.Colour.secondary)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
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
