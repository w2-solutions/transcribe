import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The iPhone's Settings root (redesign of 2026-12-16; boards S-iPhone-*; `settings-redesign.md`): "Where your
/// recordings are", then one row per area with its state. Shown by the Settings tab of `TabShell` and by
/// `Route.settings`.
///
/// SKELETON (workstream 0.3; tranche 2.10 owns it): today's `SettingsView`, plus in Debug builds (not UI-test runs) the
/// "Use new home" switch (`AppSettings.useNewHome`, `AX.Settings.useNewHome`) that turns the new home on without the
/// `-newHome` launch argument. Release builds show `SettingsView` unchanged. `AX.Settings.root` is for tranche 2.10's
/// new root; it is not set here, because it would replace `SettingsView`'s own `AX.Settings.screen`.
struct SettingsRootView: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        #if DEBUG
        SettingsView()
            .safeAreaInset(edge: .bottom) {
                if !env.config.uiTesting { DebugNewHomeToggle(settings: env.settings) }
            }
        #else
        SettingsView()
        #endif
    }
}

#if DEBUG
/// Debug only: turns the redesign's home on or off (`AppEnvironment.usesNewHome`). The `-newHome` launch argument wins
/// while it is set.
private struct DebugNewHomeToggle: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Toggle("Use new home (Debug)", isOn: $settings.useNewHome)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
            .accessibilityIdentifier(AX.Settings.useNewHome)
    }
}
#endif
