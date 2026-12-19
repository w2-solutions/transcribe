import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Always-on (both platforms; boards S-iPhone-AlwaysOn and S-Mac-AlwaysOn): one card with the "Always-on
/// listening" switch (off by default, per device, never synced) and, while it is on, the status line under it; on the
/// Mac a card with "Keep sound for" (1 hour, 1 day, 7 days; issue #109); while the buffer holds sound (on, or off with
/// its sound kept) a card with "Holding 14 h · 520 MB · oldest yesterday 9:05 am", Save… and Delete All; then the
/// footnotes: what it does (off) or what it is doing (on), what happens to sound kept after Off, why it can't run here,
/// and on the iPhone that notifications are off. The page's title names it, so the section has no heading of its own.
///
/// The first time it is turned on (`settings.alwaysOnConsentShown` false) the consent sheet opens instead, and the
/// switch stays off unless the user chooses Turn On there. Turning it off asks first while the buffer holds unsaved
/// sound and Keep going is off (`AlwaysOnTurnOffQuestion`: Keep Until It Expires, Delete Now, Cancel); otherwise it is
/// instant (`AlwaysOnController.disable`), except that audio Keep going holds is saved first; its toast shows on the
/// Settings screen. The switch is disabled where this copy must not change the shared setting (`mayChangeSetting`: a
/// Debug build without always-on, or while another copy owns the buffer), and the footnote says why.
///
/// Raising "Keep sound for" above an hour shows the window consent sheet first (`AlwaysOnWindowConsentSheet`, Not Now
/// the default); lowering it applies at once. Save… opens the always-on panel as a sheet; Delete All confirms first.
struct AlwaysOnSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var isShowingConsent = false
    /// The held sound the turn-off question names, while it is asked.
    @State private var offQuestion: TimeInterval?
    /// A longer window waiting for its consent sheet.
    @State private var pendingWindow: AlwaysOnWindow?
    @State private var isShowingPanel = false
    @State private var isConfirmingDeleteAll = false
    @State private var isTurningOff = false

    var body: some View {
        let alwaysOn = env.alwaysOn
        let on = env.settings.alwaysOn
        let window = alwaysOn.window
        let keptWhileOff = !on && alwaysOn.keepsSoundWhileOff
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                SettingsListToggle(title: AlwaysOnCopy.settingsToggle,
                                   isOn: Binding(get: { on }, set: { setOn($0) }),
                                   isEnabled: !alwaysOn.isSaving && !isTurningOff && alwaysOn.mayChangeSetting)
                    .accessibilityIdentifier(AX.AlwaysOn.settingsToggle)
                if on { statusRow(alwaysOn) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.AlwaysOn.settingsSection)
            ListFootnote(AlwaysOnCopy.settingsFootnote(on: on, keepGoing: alwaysOn.keepGoingFrom != nil,
                                                      platform: alwaysOn.platform, window: window),
                         id: AX.AlwaysOn.settingsFootnote)
            if let unavailable = alwaysOn.unavailableFootnote(whileOff: true) {
                ListFootnote(unavailable, id: AX.AlwaysOn.settingsUnavailable)
            }
            if on, alwaysOn.platform != .mac, alwaysOn.notificationsDenied {
                ListFootnote(AlwaysOnCopy.notificationsDenied, id: AX.AlwaysOn.settingsNotificationsOff)
            }
            if alwaysOn.platform == .mac {
                windowCard(alwaysOn)
                ListFootnote(AlwaysOnCopy.windowFootnote, id: AX.AlwaysOn.settingsWindowFootnote)
            }
            if (on && alwaysOn.allowsSaving) || keptWhileOff,
               let held = AlwaysOnCopy.held(alwaysOn.summary, now: Date()) {
                heldCard(alwaysOn, held: held)
                if keptWhileOff {
                    ListFootnote(AlwaysOnCopy.keptWhileOffFootnote(window: window), id: AX.AlwaysOn.settingsKeptFootnote)
                }
            }
        }
        .onAppear { env.alwaysOn.refreshBuffer() }
        .sheet(isPresented: $isShowingConsent) { AlwaysOnConsentSheet() }
        .sheet(item: $pendingWindow) { w in
            AlwaysOnWindowConsentSheet(window: w) { env.alwaysOn.setWindow(w) }
        }
        .sheet(isPresented: $isShowingPanel) {
            #if os(macOS)
            // The panel has a Close only on the iPhone (the Mac's is a popover, which Esc and a click outside close);
            // as a sheet here it gets a Done.
            VStack(spacing: 0) {
                AlwaysOnPanel(onOpen: { router.showTranscript($0, replacingPath: true) })
                HStack {
                    Spacer()
                    Button("Done") { isShowingPanel = false }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier(AX.AlwaysOn.panelClose)
                }
                .padding([.horizontal, .bottom], 16)
            }
            #else
            AlwaysOnPanel(onOpen: { router.showTranscript($0, replacingPath: true) })
            #endif
        }
        .alwaysOnTurnOffQuestion($offQuestion, window: window) { choice in turnOff(choice) }
        .confirmationDialog(AlwaysOnCopy.deleteAllTitle, isPresented: $isConfirmingDeleteAll, titleVisibility: .visible) {
            Button(AlwaysOnCopy.deleteAll, role: .destructive) { Task { await env.alwaysOn.deleteAll() } }
                .accessibilityIdentifier(AX.AlwaysOn.deleteAllConfirm)
            Button(AlwaysOnCopy.offCancel, role: .cancel) {}
                .accessibilityIdentifier(AX.AlwaysOn.deleteAllCancel)
        } message: {
            Text(AlwaysOnCopy.deleteAllMessage(heldSeconds: env.alwaysOn.summary.audioSeconds,
                                               platform: env.alwaysOn.platform))
        }
    }

    /// "Listening · last 48 min" (or paused, with its note) under the switch, in the same card.
    private func statusRow(_ alwaysOn: AlwaysOnController) -> some View {
        SettingsListStatus(text: alwaysOn.statusText, systemImage: alwaysOn.statusSymbol,
                           tint: alwaysOn.status == .listening ? DS.Colour.accentText : DS.Colour.secondary,
                           note: alwaysOn.statusNote)
            .accessibilityIdentifier(AX.AlwaysOn.settingsStatus)
    }

    /// Mac: "Keep sound for" with its menu (1 hour, 1 day, 7 days). Per Mac, never synced. Disabled where this copy may
    /// not change always-on's settings, and while a save is written.
    private func windowCard(_ alwaysOn: AlwaysOnController) -> some View {
        let current = alwaysOn.window
        let enabled = alwaysOn.mayChangeSetting && !alwaysOn.isSaving
        return ListCard {
            Menu {
                ForEach(AlwaysOnWindow.allCases, id: \.self) { w in
                    Button {
                        choose(w)
                    } label: {
                        if w == current {
                            Label(AlwaysOnCopy.windowOption(w), systemImage: "checkmark")
                        } else {
                            Text(AlwaysOnCopy.windowOption(w))
                        }
                    }
                    .accessibilityIdentifier(AX.AlwaysOn.settingsWindowOption(w.rawValue))
                }
            } label: {
                SettingsListRow(AlwaysOnCopy.windowTitle, value: AlwaysOnCopy.windowOption(current), accessory: .menu)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.5)
            // The label is a drawn row, which the Mac exposes with no words: say them outright (as Copy when a
            // recording finishes does).
            .accessibilityLabel(AlwaysOnCopy.windowTitle)
            .accessibilityValue(AlwaysOnCopy.windowOption(current))
            .accessibilityIdentifier(AX.AlwaysOn.settingsWindow)
        }
    }

    /// "Holding 14 h · 520 MB · oldest yesterday 9:05 am", then Save… (the panel) and Delete All. Delete All is left
    /// out while Keep going is on: turning Keep going off saves what it kept.
    private func heldCard(_ alwaysOn: AlwaysOnController, held: String) -> some View {
        let busy = alwaysOn.isSaving || isTurningOff
        return ListCard {
            SettingsListStatus(text: held, systemImage: "waveform", tint: DS.Colour.secondary)
                .accessibilityIdentifier(AX.AlwaysOn.settingsHeld)
            Button { isShowingPanel = true } label: {
                SettingsListAction(title: AlwaysOnCopy.saveKept, role: busy ? .disabled : .accent)
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityIdentifier(AX.AlwaysOn.settingsSaveKept)
            if alwaysOn.keepGoingFrom == nil {
                Button { isConfirmingDeleteAll = true } label: {
                    SettingsListAction(title: AlwaysOnCopy.deleteAll, role: busy ? .disabled : .destructive)
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityIdentifier(AX.AlwaysOn.settingsDeleteAll)
            }
        }
    }

    // MARK: Actions

    private func setOn(_ new: Bool) {
        guard new != env.settings.alwaysOn, env.alwaysOn.mayChangeSetting else { return }
        if new {
            if env.settings.alwaysOnConsentShown {
                Task { await env.alwaysOn.enable() }
            } else {
                isShowingConsent = true
            }
        } else if let held = env.alwaysOn.turnOffQuestionSeconds() {
            offQuestion = held
        } else {
            turnOff(.delete)
        }
    }

    private func turnOff(_ choice: AlwaysOnOffChoice) {
        guard !isTurningOff else { return }
        isTurningOff = true
        Task {
            defer { isTurningOff = false }
            await env.alwaysOn.disable(keepBuffer: choice.keepsBuffer)
        }
    }

    /// A longer window asks first; a shorter one (or the same) applies at once.
    private func choose(_ w: AlwaysOnWindow) {
        guard w != env.alwaysOn.window else { return }
        if w.seconds > env.alwaysOn.window.seconds {
            pendingWindow = w
        } else {
            env.alwaysOn.setWindow(w)
        }
    }
}

extension AlwaysOnWindow: @retroactive Identifiable {
    public var id: String { rawValue }
}
