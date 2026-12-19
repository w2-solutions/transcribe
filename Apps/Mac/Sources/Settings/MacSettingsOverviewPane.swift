import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import TranscribeMCPHost

/// Settings → Overview on the Mac (board S-Mac-Overview of the glass build, 2026-12-19; `settings-glass.md`):
///
/// - "What Transcribe can do": seven capability rows (`SettingsCapabilities.overview`), each with its state and one
///   button. The button opens the row's pane; Record starts a recording as the Record button does. The one accent
///   button is the first problem's, else Record.
/// - "Where your recordings are": the four steps (This Mac, iCloud, Sharing, AI app access) as tiles in a row, each
///   opening its pane; ids as before (`AX.Settings.whereCard`, `.whereStep(_:)`).
/// - Speech models and Version (`AX.Settings.row(_:)`). The old "Always-on listening" row is the "Keep the last hour"
///   capability now.
///
/// The words are the kit's; this only lays them out. While the speech models get ready it reads their progress again
/// every second.
struct MacSettingsOverviewPane: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(ClaudeAccess.self) private var claude
    @Environment(AppUpdater.self) private var updater
    @Environment(ShortcutSettings.self) private var shortcutSettings
    @Environment(ShortcutPermissions.self) private var permissions
    @Environment(MacRecordingStarter.self) private var starter
    /// Opens a pane in the window's sidebar.
    let open: (MacSettingsPane) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: env.models.isReady ? 3600 : 1)) { _ in
            let input = MacSettingsOverviewRows.input(env: env, claude: claude, updater: updater,
                                                      shortcuts: shortcutSettings, permissions: permissions)
            let rows = SettingsOverview.rows(input)
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                SectionHeading(SettingsCapabilities.heading, style: .list)
                capabilityCard(SettingsCapabilities.overview(input))
                SectionHeading(SettingsOverview.whereTitle, style: .list)
                whereCard(SettingsOverview.whereRows(rows))
                stateCard(SettingsOverview.listRows(rows).filter { $0.area != .alwaysOn })
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacSettings.overview)
    }

    // MARK: What Transcribe can do

    private func capabilityCard(_ rows: [SettingsCapabilityRow]) -> some View {
        let primary = Self.primary(rows)
        return ListCard {
            ForEach(rows) { row in
                CapabilityRow(systemImage: Self.symbol(row.capability), tint: DS.Colour.accent, title: row.title,
                              detail: row.detail.isEmpty ? nil : row.detail, state: row.state,
                              tone: Self.tone(row.tone), keyCap: row.keyCap,
                              id: AX.MacSettings.capability(row.capability.rawValue)) {
                    Button(row.actionTitle) { act(row) }
                        .buttonStyle(PillButtonStyle(row.capability == primary ? .primary : .neutral))
                        .fixedSize()
                        .disabled(row.pane == nil && !canRecord)
                        .accessibilityIdentifier(AX.MacSettings.capabilityAction(row.capability.rawValue))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacSettings.capabilities)
    }

    /// Record is offered while nothing records, starts or dictates.
    private var canRecord: Bool {
        !env.recorder.isActive && !starter.isStarting && !starter.isBlockedByDictation
    }

    /// A row's button: its pane, or (Record) a recording started as the Record button starts one.
    private func act(_ row: SettingsCapabilityRow) {
        if let pane = row.pane {
            open(pane)
        } else if row.capability == .record {
            starter.start(origin: .recordControl)
        }
    }

    /// The one accent button: the first problem's, else the row the kit marks primary (Record).
    static func primary(_ rows: [SettingsCapabilityRow]) -> SettingsCapability? {
        if let problem = rows.first(where: { $0.tone == .problem }) { return problem.capability }
        return rows.first(where: { $0.isPrimary })?.capability
    }

    static func tone(_ tone: CapabilityTone) -> StatusTone {
        switch tone {
        case .on: .on
        case .off: .off
        case .problem: .problem
        }
    }

    static func symbol(_ capability: SettingsCapability) -> String {
        switch capability {
        case .record: "mic"
        case .calls: "phone"
        case .dictate: "text.cursor"
        case .alwaysOn: "clock.arrow.circlepath"
        case .summaries: "text.alignleft"
        case .aiApps: "sparkle"
        case .syncShare: "person.2"
        }
    }

    // MARK: Where your recordings are

    /// The four steps as tiles in a row with an arrow between them (the board); each opens its pane. The tiles are
    /// all as tall as the tallest, and the arrows sit at their middle.
    private func whereCard(_ steps: [SettingsOverviewRow]) -> some View {
        HStack(alignment: .center, spacing: 6) {
            ForEach(steps.indices, id: \.self) { i in
                let row = steps[i]
                if i > 0 {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DS.Colour.tertiary)
                        .accessibilityHidden(true)
                }
                Button { open(SettingsPanes.pane(for: row.area)) } label: { whereTile(row) }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.title)
                    .accessibilityValue(row.state)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier(AX.Settings.whereStep(row.area.rawValue))
            }
        }
        // The row is as tall as its tallest tile, which the others then fill.
        .fixedSize(horizontal: false, vertical: true)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(radius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SettingsOverview.whereTitle)
        .accessibilityIdentifier(AX.Settings.whereCard)
    }

    private func whereTile(_ row: SettingsOverviewRow) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: Self.symbol(row.area))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.Colour.secondary)
                Text(row.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            // A 13 pt line's height, kept when a long title is scaled down, so every tile's state starts level.
            .frame(height: 16)
            Text(row.state)
                .font(.system(size: 12))
                .foregroundStyle(row.isProblem ? DS.Colour.warningText : DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 72, maxHeight: .infinity, alignment: .topLeading)
        .background { shape.fill(DS.Colour.neutralFill) }
        .contentShape(shape)
    }

    // MARK: State rows

    /// Speech models and Version: the state at the right, no chevron (as the board).
    private func stateCard(_ rows: [SettingsOverviewRow]) -> some View {
        ListCard {
            ForEach(rows) { row in
                Button { open(SettingsPanes.pane(for: row.area)) } label: {
                    SettingsStateRow(title: row.title, state: row.state, isProblem: row.isProblem, showsChevron: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.title)
                .accessibilityValue(row.state)
                .accessibilityIdentifier(AX.Settings.row(row.area.rawValue))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacSettings.overviewStates)
    }

    /// The step's symbol (the board's icons).
    static func symbol(_ area: SettingsArea) -> String {
        switch area {
        case .device: "laptopcomputer"
        case .icloud: "icloud"
        case .sharing: "person.2"
        case .claude: "sparkle"
        case .alwaysOn: "ear"
        case .recording: "mic"
        case .models: "cpu"
        case .summaries: "text.alignleft"
        case .general: "gearshape"
        case .about: "info.circle"
        case .speechModels: "waveform"
        }
    }
}

/// The contract's name for the Overview pane (glass build, 2026-12-19).
typealias MacOverviewPane = MacSettingsOverviewPane

/// The Mac's `SettingsOverview` input and rows, read from the app (the bundle's version and build, AI app access, the
/// update reminder, and since the glass build the record and dictate keys and whether pasting still needs its
/// permission). The sidebar's suffixes and the Overview read the same input, so they never disagree.
@MainActor enum MacSettingsOverviewRows {
    static func input(env: AppEnvironment, claude: ClaudeAccess, updater: AppUpdater,
                      shortcuts: ShortcutSettings, permissions: ShortcutPermissions) -> SettingsOverview.Input {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info["CFBundleVersion"] as? String ?? ""
        let bindings = shortcuts.bindings
        let dictates = bindings.dictateHold != nil || bindings.dictateToggle != nil
        return SettingsOverview.Input(
            env: env, appVersion: version, build: build,
            claude: ClaudeSettingsSection.overviewState(isEnabled: claude.isEnabled, status: claude.status),
            claudeWaiting: claude.isEnabled ? claude.pendingRequests.count : 0,
            availableUpdate: updater.pendingVersion,
            recordKey: bindings.toggleRecording?.display,
            dictateKey: bindings.dictateHold?.display,
            pastingNeedsPermission: dictates && !permissions.postEventAllowed)
    }

    static func rows(env: AppEnvironment, claude: ClaudeAccess, updater: AppUpdater) -> [SettingsOverviewRow] {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info["CFBundleVersion"] as? String ?? ""
        let input = SettingsOverview.Input(
            env: env, appVersion: version, build: build,
            claude: ClaudeSettingsSection.overviewState(isEnabled: claude.isEnabled, status: claude.status),
            claudeWaiting: claude.isEnabled ? claude.pendingRequests.count : 0,
            availableUpdate: updater.pendingVersion)
        return SettingsOverview.rows(input)
    }
}
