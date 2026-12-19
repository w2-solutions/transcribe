import AppKit
import SwiftUI
import TranscribeDesign
import TranscribeKit

/// The Mac's shortcut settings since the glass build (2026-12-19; `settings-glass.md`). The old Shortcuts pane is
/// gone from the sidebar; its controls live in three places, each with the id it had:
///
/// - `ShortcutsSettingsSection`: General → "Keyboard shortcuts" (board S-Mac-General). The three changeable shortcuts
///   in one table with Reset to Defaults in the heading, then the app's own fixed menu keys, the privacy note with
///   "More" and the fn-key help. It keeps `AX.Shortcuts.section`.
/// - `ShortcutRowsCard`: a card of recorder rows for some of the actions (Recording → "Shortcut", Dictation →
///   "Shortcuts"), with a refused shortcut's reason under it.
/// - `DictationShortcutsAndPermissions`: Dictation's "Shortcuts" card and the "Permissions" block (Accessibility with
///   the paste guide, Input Monitoring only when macOS asks for it, Clipboard). Seeing it hides the Now card's
///   permission notice for good (`introSeen`), and while it is on screen permissions are read again every 2 s, as the
///   Shortcuts pane did.
///
/// One pane shows at a time, so a recorder's id is never on screen twice.
struct ShortcutsSettingsSection: View {
    @Environment(ShortcutSettings.self) private var settings
    @Environment(ShortcutCenter.self) private var center
    @State private var problem: String?
    @State private var problemExpiry: Task<Void, Never>?
    @State private var isOnScreen = false
    @State private var keyboardHelpShown = false
    /// Kept for the call sites: the section is only ever drawn in a pane now.
    let inPane: Bool

    init(inPane: Bool = false) {
        self.inPane = inPane
    }

    static let problemLifetime: Duration = .seconds(6)
    /// How much of the section must be in the window to count as seen (it can be taller than the window).
    static let visibleThreshold = 0.25

    static let heading = "Keyboard shortcuts"
    static let anyAppCaption = "From any app · click a shortcut to change it, or clear it to turn it off"
    static let fixedCaption = "In Transcribe · fixed"

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            // The pill is laid out 20 pt high (it draws its own 28), so this heading sits from the footnote above and
            // the card under it nearly as every other heading does, and the pill ends 6 pt above the card (the board).
            SectionHeading(Self.heading, style: .list) { resetButton.frame(height: 20) }
            ListCard {
                caption(Self.anyAppCaption)
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    ShortcutRow(action: action) { show($0) }
                }
                caption(Self.fixedCaption)
                FixedShortcutsList()
            }
            if let problem {
                ShortcutNote(text: problem, id: AX.Shortcuts.problem, colour: DS.Colour.destructive)
            }
            MoreText(Self.privacyLead, more: Self.dictationPrivacy, id: AX.Shortcuts.privacy)
            keyboardHelp
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Shortcuts.section)
        .onScrollVisibilityChange(threshold: Self.visibleThreshold) { visible in
            isOnScreen = visible
        }
        .task(id: isOnScreen) {
            guard isOnScreen else { return }
            await center.refreshWhileVisible()
        }
    }

    /// Reset to Defaults: a grey pill at the heading's right, disabled while every shortcut is its default.
    private var resetButton: some View {
        let isDefault = settings.bindings == .defaults
        return Button(ShortcutCopy.resetToDefaults) { resetToDefaults() }
            .buttonStyle(SettingsPillButtonStyle())
            .disabled(isDefault)
            .opacity(isDefault ? 0.5 : 1)
            .accessibilityIdentifier(AX.Shortcuts.reset)
    }

    /// A quiet line inside the table ("From any app · …", "In Transcribe · fixed").
    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 7)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Pane notes

    /// The first two sentences of `ShortcutCopy.privacy`: the table's footnote before "More".
    static let privacyLead = "Shortcuts work while Transcribe is open, even behind other apps. Transcribe watches only for these key combinations; it never records, stores or sends anything else you type."
    /// The rest of `ShortcutCopy.privacy`, about dictation: "More" under the table, and the Dictation pane's
    /// "How dictation pastes, and what stays on this Mac".
    static let dictationPrivacy = "Dictation stays on this Mac: it is transcribed here, its audio is deleted straight away, and it is never added to your recordings or synced (only the dictation word list syncs, when Sync with iCloud is on). The text goes only to the app you are typing in, through the clipboard, which Transcribe puts back afterwards when macOS allows it."
    static let keyboardHelpTitle = "No fn key, or one macOS can’t see?"

    /// "No fn key, or one macOS can’t see?": a link that shows the existing help under it.
    private var keyboardHelp: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { keyboardHelpShown.toggle() } label: {
                Text(Self.keyboardHelpTitle).font(.system(size: 12)).foregroundStyle(DS.Colour.accentText)
                    // A 28 pt click target round the one line, without moving anything.
                    .padding(.vertical, 6).contentShape(Rectangle()).padding(.vertical, -6)
            }
            .buttonStyle(.plain)
            .accessibilityValue(keyboardHelpShown ? "expanded" : "collapsed")
            .accessibilityIdentifier(AX.MacSettings.keyboardHelp)
            if keyboardHelpShown {
                Text(ShortcutCopy.keyboardNote)
                    .font(.system(size: 12))
                    .lineSpacing(2)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Shortcuts.keyboardNote)
            }
        }
        .padding(.horizontal, 4)
    }

    // MARK: Actions

    private func resetToDefaults() {
        settings.resetToDefaults()
        shortcutsLog.info("Shortcuts reset to defaults")
        show(nil)
    }

    /// A refused shortcut's reason, cleared by the next good edit or after 6 s.
    private func show(_ newProblem: ShortcutProblem?) {
        problemExpiry?.cancel()
        problem = newProblem.map(ShortcutCopy.problemMessage)
        guard problem != nil else { return }
        problemExpiry = Task {
            try? await Task.sleep(for: Self.problemLifetime)
            guard !Task.isCancelled else { return }
            problem = nil
        }
    }
}

// MARK: - A shortcut's row

/// A shortcut: its title with what it does under it (and, in red, why it can't work), the recorder field at the
/// right. A row of a `ListCard`.
struct ShortcutRow: View {
    @Environment(ShortcutCenter.self) private var center
    let action: ShortcutAction
    /// The last recording's verdict: a problem to show, or nil after a good one.
    let onResult: (ShortcutProblem?) -> Void

    var body: some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            VStack(alignment: .leading, spacing: 1) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(ShortcutCopy.title(action))
                        .modifier(SettingsListTitleFont()).foregroundStyle(DS.Colour.ink)
                    Text(ShortcutCopy.subtitle(action))
                        .modifier(SettingsListSubtitleFont()).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                if let status = center.status[action], let message = ShortcutCopy.statusMessage(status) {
                    Text(message)
                        .modifier(SettingsListSubtitleFont()).foregroundStyle(DS.Colour.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AX.Shortcuts.status(action.rawValue))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ShortcutRecorderField(action: action) { onResult($0) }
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }
}

/// A line under a card (a refused shortcut's reason in red): 12 pt, inset 4, as the redesign's footnotes.
struct ShortcutNote: View {
    let text: String
    let id: String
    var colour: Color = DS.Colour.secondary

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .lineSpacing(2)
            .foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .accessibilityIdentifier(id)
    }
}

/// A card of shortcut rows for `actions`, with a refused shortcut's reason under it for 6 s (Recording → "Shortcut",
/// Dictation → "Shortcuts"). `id` names the group.
struct ShortcutRowsCard: View {
    let actions: [ShortcutAction]
    let id: String
    @State private var problem: String?
    @State private var problemExpiry: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                ForEach(actions, id: \.self) { action in
                    ShortcutRow(action: action) { show($0) }
                }
            }
            if let problem {
                ShortcutNote(text: problem, id: AX.Shortcuts.problem, colour: DS.Colour.destructive)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    private func show(_ newProblem: ShortcutProblem?) {
        problemExpiry?.cancel()
        problem = newProblem.map(ShortcutCopy.problemMessage)
        guard problem != nil else { return }
        problemExpiry = Task {
            try? await Task.sleep(for: ShortcutsSettingsSection.problemLifetime)
            guard !Task.isCancelled else { return }
            problem = nil
        }
    }
}

// MARK: - The app's own menu keys

/// "In Transcribe · fixed": the keys of the app's own menu commands, in two columns (board S-Mac-General). They are
/// the menus' keys, written out here: change both together (`MacCommands`, `MacHomeCommands`).
struct FixedShortcutsList: View {
    struct Item: Hashable {
        let title: String
        let keys: String
    }

    /// Only commands that exist, with the keys the menus give them (decision 6 of the glass build adds ⇧⌘N, ⌥⌘F and
    /// ⌘J while recording; every other key is as before).
    static let items: [Item] = [
        Item(title: "New Recording", keys: "⌘ N"),
        Item(title: "Stop Recording", keys: "⌘ ."),
        Item(title: "Import Audio…", keys: "⌘ O"),
        Item(title: "Export Transcript…", keys: "⇧ ⌘ E"),
        Item(title: "Search Library", keys: "⌥ ⌘ F"),
        Item(title: "Find in Transcript", keys: "⌘ F"),
        Item(title: "Copy Transcript", keys: "⇧ ⌘ C"),
        Item(title: "Copy Transcript as Text", keys: "⌥ ⇧ ⌘ C"),
        Item(title: "Tags…", keys: "⌘ T"),
        Item(title: "Show or Hide Chat", keys: "⌘ J"),
        Item(title: "Name Next Unnamed Speaker", keys: "⇧ ⌘ N"),
        Item(title: "Sync Now", keys: "⌘ R"),
        Item(title: "Recordings", keys: "⌘ 1"),
        Item(title: "People", keys: "⌘ 2"),
        Item(title: "Play or Pause", keys: "Space"),
        Item(title: "Settings", keys: "⌘ ,"),
    ]

    private static let columns = [GridItem(.flexible(), spacing: 24, alignment: .leading),
                                  GridItem(.flexible(), spacing: 24, alignment: .leading)]

    var body: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 6) {
            ForEach(Array(Self.items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 8) {
                    Text(item.title)
                        .modifier(SettingsListTitleFont())
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    KeyCap(item.keys)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.title)
                .accessibilityValue(item.keys)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier(AX.MacSettings.fixedShortcut(index))
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacSettings.fixedShortcuts)
    }
}

// MARK: - Dictation's shortcuts and permissions

/// Dictation → "Shortcuts" (the two dictation recorders) and "Permissions" (board S-Mac-Dictation). Seeing it sets
/// `introSeen`; while it is on screen, permissions are read again every 2 s, so a grant made in System Settings shows
/// here without a relaunch where macOS allows it.
struct DictationShortcutsAndPermissions: View {
    @Environment(ShortcutSettings.self) private var settings
    @Environment(ShortcutCenter.self) private var center
    @State private var isOnScreen = false

    static let shortcutsHeading = "Shortcuts"

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            SectionHeading(Self.shortcutsHeading, style: .list)
            ShortcutRowsCard(actions: [.dictateHold, .dictateToggle], id: AX.MacSettings.dictationShortcuts)
            ShortcutPermissionsBlock()
        }
        .onScrollVisibilityChange(threshold: ShortcutsSettingsSection.visibleThreshold) { visible in
            isOnScreen = visible
            if visible, !settings.introSeen { settings.introSeen = true }
        }
        .task(id: isOnScreen) {
            guard isOnScreen else { return }
            await center.refreshWhileVisible()
        }
    }
}

/// "Permissions" and its card: Accessibility with why it is needed under it and its state at the right, the guided
/// setup for pasting under it, Input Monitoring only when macOS asks for it, and Clipboard with what it changes under
/// it and "Keep my clipboard…" while Transcribe can't read the clipboard. Drawn only when something needs one: a
/// dictation shortcut (pasting needs Accessibility), or an fn shortcut that goes through the event tap.
struct ShortcutPermissionsBlock: View {
    @Environment(ShortcutSettings.self) private var settings
    @Environment(ShortcutCenter.self) private var center
    @Environment(ShortcutPermissions.self) private var permissions

    static let permissionsHeading = "Permissions"

    private var showsPermissions: Bool {
        let bindings = settings.bindings
        if bindings.dictateHold != nil || bindings.dictateToggle != nil { return true }
        return ShortcutRouting.usesEventTap(bindings)
    }

    private var needsInputMonitoring: Bool { center.status.values.contains(.needsInputMonitoring) }

    var body: some View {
        if showsPermissions {
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                SectionHeading(Self.permissionsHeading, style: .list)
                ListCard {
                    accessibilityRow
                    // The guided setup (steps, live status, Relaunch); once allowed, a one-line "Pasting is on".
                    PasteSetupGuide()
                    if needsInputMonitoring {
                        permissionRow(title: ShortcutCopy.inputMonitoringTitle, allowed: permissions.listenAllowed,
                                      id: AX.Shortcuts.inputMonitoring) {
                            permissions.requestListen()
                        }
                    }
                    if !permissions.clipboardReadable {
                        clipboardRow
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.MacSettings.dictationPermissions)
        }
    }

    private var clipboardRow: some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ShortcutCopy.clipboardTitle)
                    .modifier(SettingsListTitleFont()).foregroundStyle(DS.Colour.ink)
                Text(ShortcutCopy.clipboardNote)
                    .modifier(SettingsListSubtitleFont()).foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Shortcuts.clipboardNote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(ShortcutCopy.keepClipboard) { permissions.askToReadClipboard() }
                .buttonStyle(SettingsPillButtonStyle())
                .fixedSize()
                .accessibilityIdentifier(AX.Shortcuts.clipboard)
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    /// Accessibility's state only: the guide under it does the asking. Why it is needed is the line under the title;
    /// the state at the right is the element VoiceOver and the tests read (label the title, value the state).
    private var accessibilityRow: some View {
        let allowed = permissions.postEventAllowed
        let value = allowed ? ShortcutCopy.allowed : ShortcutCopy.notAllowed
        return HStack(spacing: SettingsListMetrics.spacing) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ShortcutCopy.accessibilityTitle)
                    .modifier(SettingsListTitleFont()).foregroundStyle(DS.Colour.ink)
                    .accessibilityHidden(true)
                Text(ShortcutCopy.accessibilityNote(eventTapInUse: ShortcutRouting.usesEventTap(settings.bindings)))
                    .modifier(SettingsListSubtitleFont()).foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Shortcuts.note)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            stateLabel(value, allowed: allowed)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ShortcutCopy.accessibilityTitle)
                .accessibilityValue(value)
                .accessibilityIdentifier(AX.Shortcuts.accessibility)
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    /// "Allowed" with a tick, or "Not allowed", at a permission row's right.
    private func stateLabel(_ value: String, allowed: Bool) -> some View {
        Label(value, systemImage: allowed ? "checkmark" : "xmark")
            .modifier(SettingsListValueFont())
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize()
    }

    /// "Allowed" once macOS says so, else an Allow… pill.
    @ViewBuilder
    private func permissionRow(title: String, allowed: Bool, id: String,
                               request: @escaping () -> Void) -> some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            Text(title)
                .modifier(SettingsListTitleFont()).foregroundStyle(DS.Colour.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if allowed {
                stateLabel(ShortcutCopy.allowed, allowed: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title)
                    .accessibilityValue(ShortcutCopy.allowed)
                    .accessibilityIdentifier(id)
            } else {
                Button(ShortcutCopy.allow, action: request)
                    .buttonStyle(SettingsPillButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Allow \(title)")
                    .accessibilityIdentifier(id)
            }
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }
}
