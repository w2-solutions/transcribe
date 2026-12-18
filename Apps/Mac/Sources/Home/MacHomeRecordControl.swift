import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The sidebar's record control: the record key beside "New Recording" and the source ("Mic and Mac audio ▾", the
/// record menu: the sources, Import Audio…, Always-On Listening…; `mac-audio.md`) in one glass capsule; while recording
/// the live strip and stop button (`MacLiveStripDock`) take its place. The home's only record control.
struct MacHomeRecordControl: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if env.recorder.isActive {
                MacLiveStripDock().transition(.blurReplace)
            } else {
                control.transition(.blurReplace)
            }
        }
        // As tall as the capsule while the lower strip shows, so the list below does not move when recording starts.
        .frame(minHeight: 72)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.3), value: env.recorder.isActive)
    }

    /// The source in the capsule's width; the menu and VoiceOver say it in full (`RecordingSourceCopy.title`).
    private static func shortTitle(_ source: CaptureSources) -> String {
        source == .both ? "Mic and Mac audio" : RecordingSourceCopy.title(source)
    }

    private var control: some View {
        let source = env.recordingSource
        let blocked = starter.isBlockedByDictation
        let mode: RecordKey.Mode = starter.isStarting ? .starting : (blocked ? .disabled : .idle)
        return GlassEffectContainer(spacing: 6) {
            HStack(spacing: 10) {
                RecordKey(mode: mode, size: .window, levels: nil, label: "Start recording",
                          action: { starter.start(origin: .recordControl) })
                    .longPressMenu { menuContent }
                    .help(blocked ? RecordingSourceCopy.recordDisabledWhileDictating : RecordingSourceCopy.recordHelp(source))
                    // The source it records from, as the capsule's words say it (`MacCallPromptRedesignTests`).
                    .accessibilityValue(RecordingSourceCopy.title(source))
                    .accessibilityIdentifier(AX.MacHome.recordControl)
                VStack(alignment: .leading, spacing: 1) {
                    Button { starter.start(origin: .recordControl) } label: {
                        Text("New Recording")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(DS.Colour.ink)
                    }
                    .buttonStyle(.plain)
                    .disabled(blocked)
                    .accessibilityIdentifier(AX.MacHome.newRecording)
                    if env.macAudioAvailable {
                        // The record menu, as the key's right-click: the sources, Import Audio…, Always-On.
                        Menu { menuContent } label: {
                            HStack(spacing: 3) {
                                Text(Self.shortTitle(source))
                                    .font(.system(size: 12))
                                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                            }
                            .foregroundStyle(DS.Colour.secondary)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .tint(DS.Colour.ink)
                        .disabled(blocked)
                        .help(RecordingSourceCopy.recordFromTitle)
                        .accessibilityLabel(RecordingSourceCopy.recordFromTitle)
                        .accessibilityValue(RecordingSourceCopy.title(source))
                        .accessibilityIdentifier(AX.MacHome.source)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(4)
            .frame(maxWidth: .infinity)
            .glassEffect(.regular, in: .capsule)
        }
    }

    /// The sources, each choosing this Mac's setting and recording with it (as File → Record From).
    @ViewBuilder private var sourceItems: some View {
        let current = env.settings.recordingSource
        Section(RecordingSourceCopy.recordFromTitle) {
            ForEach(RecordSourceOrder.all, id: \.self) { option in
                Toggle(isOn: Binding(get: { current == option },
                                     // Any choice records, the current (checked) source too: a toggle's set
                                     // gets false for the checked one, which recorded nothing (G4).
                                     set: { _ in starter.record(from: option, origin: .recordControl) })) {
                    Label(RecordingSourceCopy.title(option), systemImage: RecordingSourceCopy.symbol(option))
                }
                .accessibilityIdentifier(AX.Mac.toolbarRecordSource(option.rawValue))
            }
        }
        .disabled(env.recorder.isActive)
    }

    /// The record menu (the key's right-click and the source words): the sources, Import, Always-On (as the old
    /// record control's).
    @ViewBuilder private var menuContent: some View {
        if env.macAudioAvailable {
            sourceItems
            Divider()
        }
        Button("Import Audio…") { selection.importRequested = true }
        if AlwaysOnMenuItem.isOffered(env) {
            Button(AlwaysOnMenuItem.title) { AlwaysOnMenuItem.choose(env: env, selection: selection) }
        }
    }
}

/// The privacy footer at the foot of the sidebar, a button to Settings → iCloud (`SyncCopy.footer`).
struct MacHomeFooter: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let status = env.sync.map { env.settings.syncEnabled ? $0.status : .off } ?? .off
        let copy = env.copy
        let text = SyncCopy.footer(status, copy: DeviceCopy(platform: .mac, syncOn: copy.syncOn,
                                                            cloudCopyKept: copy.cloudCopyKept, claudeOn: copy.claudeOn))
        return Button {
            navigator.tab = .icloud
            openSettings()
        } label: {
            Text(text)
                .font(DS.Typo.caption)
                .foregroundStyle(status.isPaused ? DS.Colour.warningText : DS.Colour.secondary)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .frame(minHeight: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("iCloud settings")
        .accessibilityHint("Opens Settings, iCloud")
        .accessibilityIdentifier(AX.MacHome.footer)
    }
}
