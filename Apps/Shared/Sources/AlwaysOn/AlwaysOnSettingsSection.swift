import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Always-on (both platforms; boards S-iPhone-AlwaysOn and S-Mac-AlwaysOn): one card with the "Always-on
/// listening" switch (off by default, per device, never synced) and, while it is on, the status line under it; then
/// the footnotes: what it does (off) or what it is doing (on), why it can't run here, and on the iPhone that
/// notifications are off. The page's title names it, so the section has no heading of its own.
///
/// The first time it is turned on (`settings.alwaysOnConsentShown` false) the consent sheet opens instead, and the
/// switch stays off unless the user chooses Turn On there. Turning it off is instant (`AlwaysOnController.disable`),
/// except that audio Keep going holds is saved first; its toast shows on the Settings screen. The switch is disabled
/// where this copy must not change the shared setting (`mayChangeSetting`: a Debug build without always-on, or while
/// another copy owns the buffer), and the footnote says why.
struct AlwaysOnSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var isShowingConsent = false

    var body: some View {
        let alwaysOn = env.alwaysOn
        let on = env.settings.alwaysOn
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                SettingsListToggle(title: AlwaysOnCopy.settingsToggle,
                                   isOn: Binding(get: { on }, set: { setOn($0) }),
                                   isEnabled: !alwaysOn.isSaving && alwaysOn.mayChangeSetting)
                    .accessibilityIdentifier(AX.AlwaysOn.settingsToggle)
                if on { statusRow(alwaysOn) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.AlwaysOn.settingsSection)
            ListFootnote(AlwaysOnCopy.settingsFootnote(on: on, keepGoing: alwaysOn.keepGoingFrom != nil,
                                                      platform: alwaysOn.platform),
                         id: AX.AlwaysOn.settingsFootnote)
            if let unavailable = alwaysOn.unavailableFootnote(whileOff: true) {
                ListFootnote(unavailable, id: AX.AlwaysOn.settingsUnavailable)
            }
            if on, alwaysOn.platform != .mac, alwaysOn.notificationsDenied {
                ListFootnote(AlwaysOnCopy.notificationsDenied, id: AX.AlwaysOn.settingsNotificationsOff)
            }
        }
        .onAppear { if on { env.alwaysOn.refreshBuffer() } }
        .sheet(isPresented: $isShowingConsent) { AlwaysOnConsentSheet() }
    }

    /// "Listening · last 48 min" (or paused, with its note) under the switch, in the same card.
    private func statusRow(_ alwaysOn: AlwaysOnController) -> some View {
        SettingsListStatus(text: alwaysOn.statusText, systemImage: alwaysOn.statusSymbol,
                           tint: alwaysOn.status == .listening ? DS.Colour.accentText : DS.Colour.secondary,
                           note: alwaysOn.statusNote)
            .accessibilityIdentifier(AX.AlwaysOn.settingsStatus)
    }

    private func setOn(_ new: Bool) {
        guard new != env.settings.alwaysOn, env.alwaysOn.mayChangeSetting else { return }
        if new {
            if env.settings.alwaysOnConsentShown {
                Task { await env.alwaysOn.enable() }
            } else {
                isShowingConsent = true
            }
        } else {
            Task { await env.alwaysOn.disable() }
        }
    }
}
