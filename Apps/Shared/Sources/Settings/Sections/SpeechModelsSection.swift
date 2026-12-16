import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Recording's "Speech models" (redesign of 2026-12-16, board S-iPhone-Recording; `settings-redesign.md`
/// "As built (tranche 2.10)"): the heading, "Parakeet TDT v3" / "Speech" and "Speaker separation", each with
/// "Included · Ready" ("Getting ready · 60%", "Couldn't load" in amber with Try Again), then the footnote. A row pushes
/// the existing Speech models screen (`Route.modelSettings`; the first row keeps `AX.Settings.modelRow`). The Mac's
/// Recording pane keeps its one-line `ModelSettingsRow` with Details….
struct SpeechModelsSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var isRetrying = false

    var body: some View {
        let state = Self.state(env.models)
        let value = SettingsPagesModel.speechModelState(state)
        let problem = state == .failed
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            SectionHeading(SettingsPagesModel.speechModelsHeading, style: .list)
            ListCard {
                Button { router.path.append(.modelSettings) } label: {
                    SettingsListRow(SettingsPagesModel.speechModelTitle, subtitle: SettingsPagesModel.speechModelRole,
                                    value: value, accessory: .chevron,
                                    valueColour: problem ? DS.Colour.warningText : DS.Colour.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Settings.modelRow)
                Button { router.path.append(.modelSettings) } label: {
                    SettingsListRow(SettingsPagesModel.separationTitle, value: value, accessory: .chevron,
                                    valueColour: problem ? DS.Colour.warningText : DS.Colour.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Settings2.separationRow)
                if problem {
                    Button {
                        guard !isRetrying else { return }
                        isRetrying = true
                        Task {
                            await env.models.retry()
                            isRetrying = false
                        }
                    } label: {
                        SettingsListAction(title: SettingsPagesModel.tryAgain,
                                           role: isRetrying ? .disabled : .accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRetrying)
                    .accessibilityIdentifier(AX.Settings2.speechModelsTryAgain)
                }
            }
            SettingsListFootnote(SettingsPagesModel.speechModelsFootnote(platform: .current),
                                 id: AX.Settings2.speechModelsFootnote)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings2.speechModels)
    }

    /// The models' state as the overview reads it (`SettingsOverview.Input(env:…)`): ready, else failed when the
    /// manager has a failure, else getting ready with the setup's percent.
    static func state(_ models: ModelManager) -> SettingsOverview.SpeechModelsState {
        if models.isReady { return .ready }
        if models.failureText != nil { return .failed }
        let fraction = models.setupSnapshot(at: models.uptime()).fraction
        return .gettingReady(percent: Int((fraction * 100).rounded(.down)))
    }
}
