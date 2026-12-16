import AppKit
import SwiftUI
import TranscribeDesign
import TranscribeKit

/// Settings → Shortcuts (Mac only): the three global shortcuts, each with its recorder field and, when it cannot work,
/// why (in red); Reset to Defaults; the dictation word list (`DictationWordsSettings`); the permissions dictation and
/// the event tap need (Accessibility, Input Monitoring only when macOS asks for it, and the clipboard), each with its
/// button; a note for keyboards without a usable fn key; and what the shortcuts and dictation do with what you type and
/// say.
///
/// Seeing it hides the Now card's permission notice for good (`introSeen`). While it is on screen, permissions are read
/// again every 2 s, so a grant made in System Settings shows here without a relaunch where macOS allows it. "On screen"
/// is scroll visibility inside the Shortcuts pane (`MacSettingsSidebarWindow`), which is on screen only while its pane
/// is selected. Whatever asks for Shortcuts selects the pane (`MacSettingsNavigator`). (The tabbed `MacSettingsWindow`
/// and the sidebar's note went at the swap, 2026-12-16.)
///
/// In the sidebar window's Shortcuts pane (`inPane`, board S-Mac-Shortcuts) the dictation word list moves to the
/// Dictation pane, the privacy note keeps its first two sentences with "More" for the dictation part
/// (`dictationPrivacy`, which the Dictation pane shows too), and the fn-key help opens from "No fn key, or one macOS
/// can’t see?".
///
/// Layout (board S-Mac-Shortcuts, as the redesign's other panes): the shortcuts and Reset to Defaults in one
/// `ListCard`, each title with its subtitle under it; "Permissions" with Accessibility (why, under its title; the state
/// at the right), the paste guide, Input Monitoring and Clipboard ("Keep my clipboard…" as a pill); the privacy
/// footnote with "More"; the fn-key help as a link.
struct ShortcutsSettingsSection: View {
    @Environment(ShortcutSettings.self) private var settings
    @Environment(ShortcutCenter.self) private var center
    @Environment(ShortcutPermissions.self) private var permissions
    @State private var problem: String?
    @State private var problemExpiry: Task<Void, Never>?
    @State private var isOnScreen = false
    @State private var keyboardHelpShown = false
    let inPane: Bool

    init(inPane: Bool = false) {
        self.inPane = inPane
    }

    static let problemLifetime: Duration = .seconds(6)
    /// How much of the section must be in the window to count as seen (it can be taller than the window).
    static let visibleThreshold = 0.25

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    row(action)
                }
                resetRow
            }
            if let problem {
                note(problem, id: AX.Shortcuts.problem, colour: DS.Colour.destructive)
            }
            if !inPane {
                DictationWordsSettings()
            }
            if showsPermissions {
                permissionsBlock
            }
            if inPane {
                MoreText(Self.privacyLead, more: Self.dictationPrivacy, id: AX.Shortcuts.privacy)
                keyboardHelp
            } else {
                note(ShortcutCopy.keyboardNote, id: AX.Shortcuts.keyboardNote)
                note(ShortcutCopy.privacy, id: AX.Shortcuts.privacy)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Shortcuts.section)
        .onScrollVisibilityChange(threshold: Self.visibleThreshold) { visible in
            isOnScreen = visible
            if visible, !settings.introSeen { settings.introSeen = true }
        }
        .task(id: isOnScreen) {
            guard isOnScreen else { return }
            await center.refreshWhileVisible()
        }
    }

    /// Reset to Defaults: a grey pill at the card's right, disabled while every shortcut is its default.
    private var resetRow: some View {
        let isDefault = settings.bindings == .defaults
        return HStack(spacing: SettingsListMetrics.spacing) {
            Spacer(minLength: 0)
            Button(ShortcutCopy.resetToDefaults) { resetToDefaults() }
                .buttonStyle(SettingsPillButtonStyle())
                .disabled(isDefault)
                .opacity(isDefault ? 0.5 : 1)
                .accessibilityIdentifier(AX.Shortcuts.reset)
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    // MARK: Pane notes

    /// The first two sentences of `ShortcutCopy.privacy`: the Shortcuts pane's footnote before "More".
    static let privacyLead = "Shortcuts work while Transcribe is open, even behind other apps. Transcribe watches only for these key combinations; it never records, stores or sends anything else you type."
    /// The rest of `ShortcutCopy.privacy`, about dictation: "More" in the Shortcuts pane, and the Dictation pane's
    /// "How dictation pastes, and what stays on this Mac".
    static let dictationPrivacy = "Dictation stays on this Mac: it is transcribed here, its audio is deleted straight away, and it is never added to your recordings or synced (only the dictation word list syncs, when Sync with iCloud is on). The text goes only to the app you are typing in, through the clipboard, which Transcribe puts back afterwards when macOS allows it."
    static let keyboardHelpTitle = "No fn key, or one macOS can’t see?"

    /// "No fn key, or one macOS can’t see?": a link that shows the existing help under it.
    private var keyboardHelp: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { keyboardHelpShown.toggle() } label: {
                Text(Self.keyboardHelpTitle).font(.system(size: 12)).foregroundStyle(DS.Colour.accentText)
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

    // MARK: Rows

    /// A shortcut: its title with what it does under it (and, in red, why it can't work), the recorder field at the
    /// right.
    private func row(_ action: ShortcutAction) -> some View {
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
            ShortcutRecorderField(action: action) { show($0) }
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    // MARK: Permissions

    /// Only when something here needs one: a dictation shortcut (pasting needs Accessibility), or an fn shortcut that
    /// goes through the event tap.
    private var showsPermissions: Bool {
        let bindings = settings.bindings
        if bindings.dictateHold != nil || bindings.dictateToggle != nil { return true }
        return ShortcutRouting.usesEventTap(bindings)
    }

    private var needsInputMonitoring: Bool { center.status.values.contains(.needsInputMonitoring) }

    /// "Permissions" and its card (board S-Mac-Shortcuts): Accessibility with why it is needed under it and its state at
    /// the right, the guided setup for pasting under it, Input Monitoring only when macOS asks for it, and Clipboard
    /// with what it changes under it and "Keep my clipboard…" while Transcribe can't read the clipboard.
    private var permissionsBlock: some View {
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
            }
        }
    }

    static let permissionsHeading = "Permissions"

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

    /// A line under a card (the refused shortcut's reason in red, and the tab's notes): 12 pt, inset 4, as the
    /// redesign's footnotes.
    private func note(_ text: String, id: String, colour: Color = DS.Colour.secondary) -> some View {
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
