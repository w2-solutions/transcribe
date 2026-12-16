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
/// can't see?".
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
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(ShortcutCopy.sectionTitle)
            SettingsCard {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    row(action)
                }
                Button { resetToDefaults() } label: {
                    ValueRow(systemImage: "arrow.counterclockwise", tint: .neutral, title: ShortcutCopy.resetToDefaults,
                             value: nil, accessory: .none)
                }
                .buttonStyle(.plain)
                .disabled(settings.bindings == .defaults)
                .accessibilityIdentifier(AX.Shortcuts.reset)
            }
            if let problem {
                note(problem, id: AX.Shortcuts.problem, colour: DS.Colour.destructive)
            }
            if !inPane {
                DictationWordsSettings()
            }
            if showsPermissions {
                permissionsCard
            }
            if inPane {
                MoreText(Self.privacyLead, more: Self.dictationPrivacy, id: AX.Shortcuts.privacy)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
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

    // MARK: Pane notes

    /// The first two sentences of `ShortcutCopy.privacy`: the Shortcuts pane's footnote before "More".
    static let privacyLead = "Shortcuts work while Transcribe is open, even behind other apps. Transcribe watches only for these key combinations; it never records, stores or sends anything else you type."
    /// The rest of `ShortcutCopy.privacy`, about dictation: "More" in the Shortcuts pane, and the Dictation pane's
    /// "How dictation pastes, and what stays on this Mac".
    static let dictationPrivacy = "Dictation stays on this Mac: it is transcribed here, its audio is deleted straight away, and it is never added to your recordings or synced (only the dictation word list syncs, when Sync with iCloud is on). The text goes only to the app you are typing in, through the clipboard, which Transcribe puts back afterwards when macOS allows it."
    static let keyboardHelpTitle = "No fn key, or one macOS can’t see?"

    /// "No fn key, or one macOS can't see?": a link that shows the existing help under it.
    private var keyboardHelp: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { keyboardHelpShown.toggle() } label: {
                Text(Self.keyboardHelpTitle).font(DS.Typo.meta).foregroundStyle(DS.Colour.accentText)
            }
            .buttonStyle(.plain)
            .accessibilityValue(keyboardHelpShown ? "expanded" : "collapsed")
            .accessibilityIdentifier(AX.MacSettings.keyboardHelp)
            if keyboardHelpShown {
                Text(ShortcutCopy.keyboardNote)
                    .font(DS.Typo.meta)
                    .lineSpacing(2)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Shortcuts.keyboardNote)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    // MARK: Rows

    private func row(_ action: ShortcutAction) -> some View {
        HStack(spacing: 12) {
            IconTile(systemImage: ShortcutCopy.symbol(action), tint: action == .toggleRecording ? .neutral : .accent)
            VStack(alignment: .leading, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ShortcutCopy.title(action))
                        .font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink)
                    Text(ShortcutCopy.subtitle(action))
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                if let status = center.status[action], let message = ShortcutCopy.statusMessage(status) {
                    Text(message)
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AX.Shortcuts.status(action.rawValue))
                }
            }
            Spacer(minLength: 8)
            ShortcutRecorderField(action: action) { show($0) }
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
        .frame(minHeight: DS.Size.settingsRow)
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

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Permissions").font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            SettingsCard {
                accessibilityRow
                // The guided setup (steps, live status, Relaunch); once allowed, a one-line "Pasting is on".
                PasteSetupGuide()
                if needsInputMonitoring {
                    permissionRow(systemImage: "keyboard", title: ShortcutCopy.inputMonitoringTitle,
                                  allowed: permissions.listenAllowed, id: AX.Shortcuts.inputMonitoring) {
                        permissions.requestListen()
                    }
                }
                if !permissions.clipboardReadable {
                    HStack(spacing: 12) {
                        IconTile(systemImage: "doc.on.clipboard", tint: .neutral)
                        Text(ShortcutCopy.clipboardTitle).font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink)
                        Spacer(minLength: 8)
                        Button(ShortcutCopy.keepClipboard) { permissions.askToReadClipboard() }
                            .controlSize(.small)
                            .accessibilityIdentifier(AX.Shortcuts.clipboard)
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 14)
                    .frame(minHeight: DS.Size.settingsRow)
                }
            }
            note(ShortcutCopy.accessibilityNote(eventTapInUse: ShortcutRouting.usesEventTap(settings.bindings)),
                 id: AX.Shortcuts.note)
            if !permissions.clipboardReadable {
                note(ShortcutCopy.clipboardNote, id: AX.Shortcuts.clipboardNote)
            }
        }
    }

    /// Accessibility's state only: the guide under it does the asking.
    private var accessibilityRow: some View {
        let allowed = permissions.postEventAllowed
        let value = allowed ? ShortcutCopy.allowed : ShortcutCopy.notAllowed
        return HStack(spacing: 12) {
            IconTile(systemImage: "accessibility", tint: allowed ? .accent : .neutral)
            Text(ShortcutCopy.accessibilityTitle).font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink)
            Spacer(minLength: 8)
            Label(value, systemImage: allowed ? "checkmark" : "xmark")
                .font(.callout).foregroundStyle(DS.Colour.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ShortcutCopy.accessibilityTitle)
        .accessibilityValue(value)
        .accessibilityIdentifier(AX.Shortcuts.accessibility)
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .frame(minHeight: DS.Size.settingsRow)
    }

    /// "Allowed" once macOS says so, else an Allow… button.
    private func permissionRow(systemImage: String, title: String, allowed: Bool, id: String,
                               request: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            IconTile(systemImage: systemImage, tint: allowed ? .accent : .neutral)
            Text(title).font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink)
            Spacer(minLength: 8)
            if allowed {
                Label(ShortcutCopy.allowed, systemImage: "checkmark")
                    .font(.callout).foregroundStyle(DS.Colour.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title)
                    .accessibilityValue(ShortcutCopy.allowed)
                    .accessibilityIdentifier(id)
            } else {
                Button(ShortcutCopy.allow, action: request)
                    .controlSize(.small)
                    .accessibilityLabel("Allow \(title)")
                    .accessibilityIdentifier(id)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .frame(minHeight: DS.Size.settingsRow)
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

    private func note(_ text: String, id: String, colour: Color = DS.Colour.secondary) -> some View {
        Text(text)
            .font(DS.Typo.meta)
            .lineSpacing(2)
            .foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .accessibilityIdentifier(id)
    }
}
