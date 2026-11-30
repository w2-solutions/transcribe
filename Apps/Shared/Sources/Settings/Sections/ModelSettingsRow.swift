import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The speech models row: their state ("Ready", setup progress) and, on a tap, Speech models (`ModelSettingsView`).
struct ModelSettingsRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router

    var body: some View {
        Button { router.path.append(.modelSettings) } label: {
            ValueRow(systemImage: "waveform", tint: .neutral, title: "Model", value: env.models.settingsValue)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.modelRow)
    }
}
