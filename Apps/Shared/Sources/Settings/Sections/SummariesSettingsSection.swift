import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries (`summaries-ui.md` "Decisions: Settings → Summaries"): "Summarise recordings automatically",
/// the Model row and the footnote. The iPhone's root shows it after Transcripts; the Mac has it as its own tab, where
/// `-showModelProviders` turns the Model row into the hidden provider picker with the stub fields (which never connect
/// anywhere). Turning the switch off never deletes a summary. The switch is disabled on a device that cannot run
/// Apple's model (the "Sync audio" precedent), with the ineligible footnote.
struct SummariesSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    /// The stub fields: kept in memory only, never used to connect.
    @State private var serverAddress = ""
    @State private var modelName = ""

    private let copy = SummaryCopy()

    var body: some View {
        if let providers = env.providers {
            section(providers)
        }
    }

    private func section(_ providers: LanguageProviders) -> some View {
        @Bindable var settings = env.settings
        // Observed, so the Model row and the switch follow Apple Intelligence being turned on or getting ready.
        _ = providers.availabilityRevision
        let kind = providers.chosenKind
        let availability = providers.current.availability()
        let ineligible = availability == .unavailable(.deviceNotEligible)
        return VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(SummaryCopy.settingsTitle)
            SettingsCard {
                ToggleRow(systemImage: "text.append", tint: .accent, title: SummaryCopy.autoSwitch,
                          isOn: $settings.autoSummaries, isEnabled: !ineligible)
                    .accessibilityIdentifier(AX.Summaries.auto)
                if providers.showsChoice {
                    providerPicker(kind: kind, availability: availability)
                } else {
                    ValueRow(systemImage: "cpu", tint: .neutral, title: SummaryCopy.modelRow,
                             value: copy.modelValue(availability), accessory: .none)
                        .accessibilityIdentifier(AX.Summaries.model)
                }
                if kind == .localServer || kind == .remoteAPI {
                    stubFields(providers, kind: kind)
                }
            }
            SettingsFootnote(ineligible ? copy.ineligibleFootnote : copy.footnote)
                .accessibilityIdentifier(AX.Summaries.footnote)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.section)
    }

    /// The Mac's hidden picker (`-showModelProviders`): Apple's model, a local model server or a hosted model. The fake
    /// is never offered; it reads as Apple's.
    private func providerPicker(kind: LanguageProviderKind, availability: LanguageAvailability) -> some View {
        let shown: LanguageProviderKind = kind == .fake ? .apple : kind
        let value = shown == .apple ? copy.modelValue(availability) : SummaryCopy.providerOption(shown)
        return Menu {
            ForEach([LanguageProviderKind.apple, .localServer, .remoteAPI], id: \.self) { option in
                Button {
                    env.settings.languageProvider = option
                } label: {
                    if option == shown {
                        Label(SummaryCopy.providerOption(option), systemImage: "checkmark")
                    } else {
                        Text(SummaryCopy.providerOption(option))
                    }
                }
                .accessibilityIdentifier(AX.Summaries.providerOption(option.rawValue))
            }
        } label: {
            ValueRow(systemImage: "cpu", tint: .neutral, title: SummaryCopy.modelRow, value: value, accessory: .menu)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Summaries.provider)
    }

    /// A stub's fields and its fixed status. Nothing here connects anywhere; the API key stays in memory
    /// (`LanguageProviders.remoteAPIKey`) until Transcribe quits.
    @ViewBuilder
    private func stubFields(_ providers: LanguageProviders, kind: LanguageProviderKind) -> some View {
        @Bindable var providers = providers
        fieldRow(SummaryCopy.localServerField, id: AX.Summaries.serverAddress) {
            TextField(SummaryCopy.localServerField, text: $serverAddress, prompt: Text(verbatim: "http://localhost:11434"))
        }
        fieldRow(SummaryCopy.modelNameField, id: AX.Summaries.modelName) {
            TextField(SummaryCopy.modelNameField, text: $modelName)
        }
        if kind == .remoteAPI {
            fieldRow(SummaryCopy.apiKeyField, id: AX.Summaries.apiKey) {
                SecureField(SummaryCopy.apiKeyField, text: $providers.remoteAPIKey, prompt: Text(SummaryCopy.apiKeyNote))
            }
        }
        Text(SummaryCopy.stubStatus)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .accessibilityIdentifier(AX.Summaries.stubStatus)
    }

    private func fieldRow(_ title: String, id: String, @ViewBuilder field: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(title).font(DS.Typo.rowTitle).foregroundStyle(DS.Colour.ink)
            Spacer(minLength: 8)
            field()
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .autocorrectionDisabled()
                .frame(maxWidth: 260)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
    }
}
