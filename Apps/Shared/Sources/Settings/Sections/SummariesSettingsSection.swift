import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries (`summaries-ui.md` "Decisions: Settings → Summaries"): "Summarise recordings automatically",
/// the Model row and the footnote. The iPhone's root shows it after Transcripts; the Mac has it as its own tab, where
/// `-showModelProviders` turns the Model row into the hidden provider picker: a model server on this Mac, with its
/// address, model name and live status (`model-providers.md`), or the hosted-model stub, whose fields never connect
/// anywhere. Turning the switch off never deletes a summary. The switch is disabled on a device that cannot run
/// Apple's model (the "Sync audio" precedent), with the ineligible footnote.
struct SummariesSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    /// What is being typed in the server's fields. A local server's are saved (and looked at) when the field is
    /// submitted or left, not on every keystroke; the hosted stub's are kept in memory only and never used.
    @State private var serverAddress = ""
    @State private var modelName = ""
    @FocusState private var focusedField: LocalField?

    private enum LocalField { case address, model }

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
                if kind == .localServer {
                    localServerFields(availability: availability)
                } else if kind == .remoteAPI {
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

    /// A model server on this Mac: its address, the model's name as the server lists it, the live status and what the
    /// loopback check can promise. The fields are saved when submitted or left; `LanguageProviders` then makes the
    /// provider again, which looks at the server.
    @ViewBuilder
    private func localServerFields(availability: LanguageAvailability) -> some View {
        fieldRow(SummaryCopy.localServerField, id: AX.Summaries.serverAddress) {
            TextField(SummaryCopy.localServerField, text: $serverAddress, prompt: Text(verbatim: "http://localhost:11434"))
                .focused($focusedField, equals: .address)
                .onSubmit(saveLocalServer)
        }
        fieldRow(SummaryCopy.modelNameField, id: AX.Summaries.modelName) {
            TextField(SummaryCopy.modelNameField, text: $modelName, prompt: Text(verbatim: "qwen3:14b"))
                .focused($focusedField, equals: .model)
                .onSubmit(saveLocalServer)
        }
        ValueRow(systemImage: "server.rack", tint: .neutral, title: SummaryCopy.localStatusRow, value: localStatus(availability), accessory: .none)
            .accessibilityIdentifier(AX.Summaries.localStatus)
        Text(SummaryCopy.localServerNote)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .accessibilityIdentifier(AX.Summaries.localNote)
            .onAppear {
                serverAddress = env.settings.localModelURL
                modelName = env.settings.localModelName
            }
            .onChange(of: focusedField) { saveLocalServer() }
            .onDisappear(perform: saveLocalServer)
    }

    /// An address and a name that still read "not set up" were not accepted: the address is not on this Mac.
    private func localStatus(_ availability: LanguageAvailability) -> String {
        let typedBoth = !env.settings.localModelURL.isEmpty && !env.settings.localModelName.isEmpty
        if availability == .unavailable(.notSetUp), typedBoth { return SummaryCopy.localAddressInvalid }
        return SummaryCopy.localStatus(availability)
    }

    private func saveLocalServer() {
        let address = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        if env.settings.localModelURL != address { env.settings.localModelURL = address }
        if env.settings.localModelName != model { env.settings.localModelName = model }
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
