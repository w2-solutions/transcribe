import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The speech models row: their state ("Ready", "Getting ready…"). iPhone (redesign §2.6): a tap pushes Speech
/// models (`ModelSettingsView`). Mac (§3.7): one line, "Parakeet TDT v3 · Ready", whose Details… opens that screen in
/// a sheet.
struct ModelSettingsRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    #if os(macOS)
    @State private var isShowingDetails = false
    #endif

    /// "Ready" once the models are loaded, else the manager's own value ("Getting ready…", "Not ready").
    static func value(_ models: ModelManager) -> String { models.isReady ? "Ready" : models.settingsValue }

    var body: some View {
        #if os(macOS)
        // Board S-Mac-Recording: the title, the state at the right, then Details….
        HStack(spacing: SettingsListMetrics.spacing) {
            SettingsListRow("Speech models", value: "Parakeet TDT v3 · \(Self.value(env.models))")
            Button("Details…") { isShowingDetails = true }
                .buttonStyle(SettingsPillButtonStyle())
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.modelRow)
        .sheet(isPresented: $isShowingDetails) {
            NavigationStack {
                ModelSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { isShowingDetails = false } }
                    }
            }
            .frame(minWidth: 460, minHeight: 420)
        }
        #else
        Button { router.path.append(.modelSettings) } label: {
            ValueRow(systemImage: "waveform", tint: .neutral, title: "Speech models", value: Self.value(env.models))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.modelRow)
        #endif
    }
}
