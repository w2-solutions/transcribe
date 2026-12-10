import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries (`summaries-ui.md` "Decisions: Settings → Summaries"): "Summarise recordings automatically",
/// the Model row and the footnote. The iPhone's root shows it after Transcripts; the Mac has it as its own tab. The
/// Model row names the first model in the list that is ready on this device (`ModelRanking.firstReadyOwn`), else what
/// Apple's model says. The model list's own card comes with milestone 5 (`model-providers.md`). Turning the switch off
/// never deletes a summary. The switch is disabled on a device that cannot run Apple's model (the "Sync audio"
/// precedent), with the ineligible footnote.
struct SummariesSettingsSection: View {
    @Environment(AppEnvironment.self) private var env

    private let copy = SummaryCopy()

    var body: some View {
        if let providers = env.providers {
            section(providers)
        }
    }

    private func section(_ providers: LanguageProviders) -> some View {
        @Bindable var settings = env.settings
        // Observed, so the Model row and the switch follow Apple Intelligence being turned on or getting ready, and the
        // list changing.
        _ = providers.availabilityRevision
        _ = env.ranking?.effective
        let availability = providers.onDevice.availability()
        let ineligible = availability == .unavailable(.deviceNotEligible)
        return VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(SummaryCopy.settingsTitle)
            SettingsCard {
                ToggleRow(systemImage: "text.append", tint: .accent, title: SummaryCopy.autoSwitch,
                          isOn: $settings.autoSummaries, isEnabled: !ineligible)
                    .accessibilityIdentifier(AX.Summaries.auto)
                ValueRow(systemImage: "cpu", tint: .neutral, title: SummaryCopy.modelRow,
                         value: modelValue(availability), accessory: .none)
                    .accessibilityIdentifier(AX.Summaries.model)
            }
            SettingsFootnote(ineligible ? copy.ineligibleFootnote : copy.footnote)
                .accessibilityIdentifier(AX.Summaries.footnote)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.section)
    }

    /// The first ready model of this device in the list: Apple's model reads as before ("Apple Intelligence"), a model
    /// server's by its name. With none ready, what Apple's model says ("Turn on Apple Intelligence", "Getting ready").
    private func modelValue(_ availability: LanguageAvailability) -> String {
        if let ref = env.ranking?.firstReadyOwn(), let name = ref.key.model { return name }
        return copy.modelValue(availability)
    }
}
