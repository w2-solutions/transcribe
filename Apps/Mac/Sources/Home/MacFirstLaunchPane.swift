import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import TranscribeMCPHost
import UniformTypeIdentifiers

/// The first-launch pane (glass build of 2026-12-19, board M-FirstLaunch), in the detail pane while there is nothing
/// to select and after Help → Get Started: the promise, the three steps (Record, Stop, Name a voice once), the Record
/// button with the source menu, the shortcut and Import…, then "When you want more" (`SettingsCapabilities
/// .firstLaunch`): Mac audio, dictation, always-on, and sync, sharing and AI app access, each with its state and one
/// button. A plain white pane (`paneSurface`); audio files dropped on it are imported.
///
/// "Allow Mac Audio…" answers the one-time Mac audio explainer exactly as Continue on its sheet does (decision 2:
/// `macAudioExplained = true`; macOS still asks once at the first recording). Every other button opens its Settings
/// pane.
struct MacFirstLaunchPane: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(ClaudeAccess.self) private var claude
    @Environment(AppUpdater.self) private var updater
    @Environment(ShortcutSettings.self) private var shortcutSettings
    @Environment(ShortcutPermissions.self) private var permissions
    @Environment(\.openSettings) private var openSettings
    @Query(Self.oneRecording) private var anyRecording: [Recording]
    @State private var isDropTargeted = false
    @State private var importError: String?
    @FocusState private var paneFocused: Bool

    private static var oneRecording: FetchDescriptor<Recording> {
        var d = FetchDescriptor<Recording>()
        d.fetchLimit = 1
        return d
    }

    init() {}

    var body: some View {
        let input = MacSettingsOverviewRows.input(env: env, claude: claude, updater: updater,
                                                  shortcuts: shortcutSettings, permissions: permissions)
        let rows = SettingsCapabilities.firstLaunch(input)
        ScrollView {
            VStack(spacing: 20) {
                headline
                // An empty library while the speech models get ready or failed to load: the full setup card.
                if anyRecording.isEmpty, ModelsCard.isShown(env.models) {
                    ModelsCard()
                }
                steps
                recordBox(recordKey: input.recordKey)
                capabilities(rows)
                footer
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .focused($paneFocused)
        .focusEffectDisabled()
        // With no list beside it (an empty library) the window opened with the keyboard in the search field, ringed in
        // the accent over a pane whose one action is Record: the pane takes it just after, as the list does when there
        // is one (`MacTimelineColumn`).
        .task {
            guard anyRecording.isEmpty, env.sharedWithMe?.hasSenders != true else { return }
            try? await Task.sleep(for: .milliseconds(100))
            if !Task.isCancelled { paneFocused = true }
        }
        .paneSurface(radius: MacHomeMetrics.paneRadius)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: MacHomeMetrics.paneRadius, style: .continuous)
                    .strokeBorder(DS.Colour.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let audio = urls.filter(Self.isAudio)
            guard !audio.isEmpty else { return false }
            Task { await runImport(audio) }
            return true
        } isTargeted: { isDropTargeted = $0 }
        .alert("Couldn't import", isPresented: Binding(get: { importError != nil },
                                                      set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    // MARK: Parts

    private var headline: some View {
        VStack(spacing: 6) {
            Text("Record a conversation. See who said what.")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(DS.Colour.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(AX.MacShell.firstLaunch)
            Text(anyRecording.isEmpty
                 ? "Everything is transcribed on this Mac. You have no recordings yet, so start with one."
                 : "Everything is transcribed on this Mac.")
                .font(.system(size: 14))
                .foregroundStyle(DS.Colour.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var steps: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { stepCards }
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) { stepCards }
        }
    }

    @ViewBuilder private var stepCards: some View {
        step(1, "Record", "A conversation in the room, or a call on this Mac. Words appear as you talk.")
        step(2, "Stop", "Transcribe works out who said what. Each voice gets its own colour.")
        step(3, "Name a voice once",
             "From then on that person is recognised automatically in new recordings.")
    }

    private func step(_ number: Int, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(number)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(DS.Colour.ground)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(DS.Colour.ink))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
            }
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        // The ideal width is what `ViewThatFits` measures: without one it took the sentence on one line and never
        // chose the row of three.
        .frame(minWidth: 180, idealWidth: 210, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Colour.neutralFill))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number): \(title). \(text)")
    }

    /// The Record button with its source menu, then the shortcut and Import….
    private func recordBox(recordKey: String?) -> some View {
        let source = env.recordingSource
        let blocked = starter.isBlockedByDictation
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                // The same key as the top bar's, so the first thing pressed is the one to look for afterwards.
                RecordKey(mode: blocked || env.recorder.isActive ? .disabled : starter.isStarting ? .starting : .idle,
                          size: .compact, levels: nil, label: RecordMenuModel.buttonTitle,
                          buttonAccessibilityID: AX.MacHome.newRecording) { starter.start(origin: .recordControl) }
                    .help(blocked ? RecordingSourceCopy.recordDisabledWhileDictating
                                  : RecordingSourceCopy.recordHelp(source))
                if env.macAudioAvailable {
                    Menu {
                        MacRecordMenuItems()
                    } label: {
                        ScopeToken("\(RecordingSourceCopy.recordFromTitle)  \(RecordingSourceCopy.title(source))",
                                   isOn: false)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(blocked || env.recorder.isActive)
                    .accessibilityLabel(RecordingSourceCopy.recordFromTitle)
                    .accessibilityValue(RecordingSourceCopy.title(source))
                    .accessibilityIdentifier(AX.MacShell.firstLaunchSource)
                }
            }
            HStack(spacing: 5) {
                if let recordKey, !recordKey.isEmpty {
                    Text("or press")
                    KeyCap(recordKey)
                    Text("from any app · or drop an audio file here ·")
                } else {
                    Text("or drop an audio file here ·")
                }
                Button("Import…") { selection.importRequested = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.Colour.accentText)
                    .accessibilityLabel("Import Audio…")
                    .accessibilityIdentifier(AX.MacShell.firstLaunchImport)
            }
            .font(.system(size: 12))
            .foregroundStyle(DS.Colour.secondary)
        }
        .padding(.vertical, 22)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(DS.Colour.divider, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .allowsHitTesting(false)
        }
    }

    private func capabilities(_ rows: [SettingsCapabilityRow]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            InspectorSectionHeading(SettingsCapabilities.firstLaunchHeading)
                .padding(.horizontal, 12)
            ListCard {
                ForEach(rows) { row in
                    CapabilityRow(systemImage: Self.symbol(row.capability), tint: Self.tint(row.capability),
                                  title: row.title, detail: row.detail.isEmpty ? nil : row.detail,
                                  state: row.state, tone: Self.tone(row.tone), keyCap: row.keyCap,
                                  id: AX.MacShell.capability(row.capability.rawValue)) {
                        Button(row.actionTitle) { perform(row) }
                            .buttonStyle(PillButtonStyle(row.isPrimary ? .primary : .neutral))
                            .accessibilityIdentifier(AX.MacShell.capabilityAction(row.capability.rawValue))
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Label(placeLine, systemImage: "lock")
                .labelStyle(.titleAndIcon)
            Spacer(minLength: 8)
            Text("Find this again in Help → Get Started")
        }
        .font(.system(size: 12))
        .foregroundStyle(DS.Colour.secondary)
        .padding(.horizontal, 12)
    }

    /// Where the recordings are, as the sidebar's place line says it.
    private var placeLine: String {
        let status: SyncStatus = env.sync.map { env.settings.syncEnabled ? $0.status : .off } ?? .off
        return MacHomeFooter.text(status: status, copy: env.copy)
    }

    // MARK: Actions

    /// A row's one button: its Settings pane, or for "Allow Mac Audio…" (no pane) the explainer's answer.
    private func perform(_ row: SettingsCapabilityRow) {
        if let pane = row.pane {
            navigator.show(pane)
            openSettings()
        } else if row.capability == .calls {
            // Counts as explained exactly like Continue on the sheet (decision 2).
            env.settings.macAudioExplained = true
        }
    }

    private func runImport(_ urls: [URL]) async {
        var lastID: UUID?
        for url in urls {
            do { lastID = try await importAudio(from: url, env: env) } catch {
                importError = LibraryErrors.message(for: error)
            }
        }
        if let lastID { selection.showLibraryRecording(lastID) }
    }

    private static func isAudio(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .audio) || type.conforms(to: .movie)
    }

    // MARK: Look

    private static func symbol(_ capability: SettingsCapability) -> String {
        switch capability {
        case .record: "mic"
        case .calls: "speaker.wave.2"
        case .dictate: "keyboard"
        case .alwaysOn: "clock"
        case .summaries: "text.alignleft"
        case .aiApps: "sparkle"
        case .syncShare: "icloud"
        }
    }

    private static func tint(_ capability: SettingsCapability) -> Color {
        switch capability {
        case .record, .calls: DS.Colour.accent
        case .dictate, .summaries, .aiApps: SpeakerPalette.colour(slot: 2).dot
        case .alwaysOn: DS.Colour.ink
        case .syncShare: DS.Colour.statusOn
        }
    }

    private static func tone(_ tone: CapabilityTone) -> StatusTone {
        switch tone {
        case .on: .on
        case .off: .off
        case .problem: .problem
        }
    }
}
