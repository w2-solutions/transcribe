import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Always-on (both platforms, after the Speakers footnote): the "Always-on listening" switch (off by
/// default, per device, never synced), the status line while it is on, and the footnotes: what it does (off) or what
/// it is doing (on), why it can't run here, and on the iPhone that notifications are off.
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
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(AlwaysOnCopy.settingsHeader).padding(.top, 14).padding(.bottom, 6)
            SettingsCard {
                ToggleRow(systemImage: "ear", tint: .accent, title: AlwaysOnCopy.settingsToggle,
                          isOn: Binding(get: { on }, set: { setOn($0) }),
                          isEnabled: !alwaysOn.isSaving && alwaysOn.mayChangeSetting)
                    .accessibilityIdentifier(AX.AlwaysOn.settingsToggle)
                if on { statusRow(alwaysOn) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.AlwaysOn.settingsSection)
            footnote(AlwaysOnCopy.settingsFootnote(on: on, keepGoing: alwaysOn.keepGoingFrom != nil,
                                                  platform: alwaysOn.platform),
                     id: AX.AlwaysOn.settingsFootnote)
            if let unavailable = alwaysOn.unavailableFootnote(whileOff: true) {
                footnote(unavailable, id: AX.AlwaysOn.settingsUnavailable)
            }
            if on, alwaysOn.platform != .mac, alwaysOn.notificationsDenied {
                footnote(AlwaysOnCopy.notificationsDenied, id: AX.AlwaysOn.settingsNotificationsOff)
            }
        }
        .onAppear { if on { env.alwaysOn.refreshBuffer() } }
        .sheet(isPresented: $isShowingConsent) { AlwaysOnConsentSheet() }
    }

    private func statusRow(_ alwaysOn: AlwaysOnController) -> some View {
        let line = alwaysOn.statusText
        let note = alwaysOn.statusNote
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: alwaysOn.statusSymbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(alwaysOn.status == .listening ? DS.Colour.accentText : DS.Colour.secondary)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(line)
                    .font(.callout)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(note)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .frame(minHeight: DS.Size.settingsRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([line, note].compactMap { $0 }.joined(separator: ". "))
        .accessibilityValue(line)
        .accessibilityIdentifier(AX.AlwaysOn.settingsStatus)
    }

    private func footnote(_ text: String, id: String) -> some View {
        Text(text)
            .font(DS.Typo.meta)
            .lineSpacing(2)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .accessibilityIdentifier(id)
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
