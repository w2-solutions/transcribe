import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries → Claude (`claude-summaries.md`), on both apps: the user's Claude API key (add, change,
/// remove; kept in the iCloud Keychain), the model for tags and spaces on this device, and what Claude rows send. The
/// Claude models themselves are added from Add Model and live in the model list. The parent observes
/// `LanguageProviders.availabilityRevision`, which moves with every change of the key, so this view is redrawn then.
struct ClaudeSettingsBlock: View {
    let hosted: any HostedModelSource
    let model: ModelListPresentation
    @Binding var editingKey: Bool

    @Environment(AppEnvironment.self) private var env
    @State private var confirmingRemove = false

    var body: some View {
        let key = model.claudeKey
        let hasKey = key?.hasKey == true
        VStack(alignment: .leading, spacing: 8) {
            ListCard {
                Menu {
                    Button(hasKey ? SummaryCopy.claudeChangeKey : SummaryCopy.claudeAddKey) { editingKey = true }
                        .accessibilityIdentifier(AX.Summaries.claudeKeyChange)
                    if hasKey {
                        Button(SummaryCopy.claudeRemoveKey, role: .destructive) { confirmingRemove = true }
                            .accessibilityIdentifier(AX.Summaries.claudeKeyRemove)
                    }
                } label: {
                    SettingsListRow(SummaryCopy.claudeKeyTitle, value: key?.status ?? SummaryCopy.claudeKeyNone,
                                    accessory: .menu,
                                    valueColour: key?.state == .rejected || key?.state == .outOfCredit
                                        ? DS.Colour.warningText : DS.Colour.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Summaries.claudeKey)
                .accessibilityValue(key?.status ?? SummaryCopy.claudeKeyNone)

                Menu {
                    smallJobsOption(AppSettings.smallJobsAuto, title: SummaryCopy.smallJobsAuto)
                    smallJobsOption(AppSettings.smallJobsSame, title: SummaryCopy.smallJobsSame)
                    if hasKey {
                        Divider()
                        ForEach(hosted.offered) { option in
                            smallJobsOption(option.model, title: option.displayName)
                        }
                    }
                } label: {
                    SettingsListRow(SummaryCopy.smallJobsTitle,
                                    value: SummaryCopy.smallJobsValue(env.settings.smallJobsModel, hasKey: hasKey),
                                    accessory: .menu)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Summaries.smallJobsModel)
            }
            ListFootnote(SummaryCopy.smallJobsFootnote)
            if let note = model.claudeNote {
                ListFootnote(note, id: AX.Summaries.claudeNote)
            }
        }
        .confirmationDialog(SummaryCopy.claudeRemoveKey, isPresented: $confirmingRemove) {
            Button(SummaryCopy.claudeRemoveKey, role: .destructive) { hosted.removeKey() }
        } message: {
            Text(SummaryCopy.claudeRemoveKeyMessage)
        }
        .task { hosted.refresh() }
    }

    private func smallJobsOption(_ value: String, title: String) -> some View {
        Button {
            env.settings.smallJobsModel = value
        } label: {
            if env.settings.smallJobsModel == value {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
        .accessibilityIdentifier(AX.Summaries.smallJobsOption(value.isEmpty ? "auto" : value))
    }
}

/// The key sheet: paste a key, which is checked with Anthropic (its model list) before it is kept. The key is shown
/// only as dots and never logged.
struct ClaudeKeySheet: View {
    let hosted: any HostedModelSource
    let onClose: () -> Void

    @State private var key = ""
    @State private var error: HostedKeyError?
    @State private var saving = false

    var body: some View {
        #if os(macOS)
        content
            .padding(20)
            .frame(width: 460)
        #else
        NavigationStack {
            content
                .padding(DS.Space.screenInset)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle(SummaryCopy.claudeKeySheetTitle)
                .inlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(SummaryCopy.cancel, action: onClose)
                            .accessibilityIdentifier(AX.Summaries.claudeKeyCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        saveButton
                    }
                }
        }
        .presentationDetents([.medium, .large])
        #endif
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            #if os(macOS)
            Text(SummaryCopy.claudeKeySheetTitle)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            #endif
            Text(SummaryCopy.claudeKeyExplanation)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField(SummaryCopy.claudeKeyTitle, text: $key, prompt: Text(verbatim: SummaryCopy.claudeKeyField))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .onSubmit(save)
                .onChange(of: key) { error = nil }
                .disabled(saving)
                .accessibilityIdentifier(AX.Summaries.claudeKeyField)
            if saving {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(SummaryCopy.claudeKeyChecking).font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                }
            }
            if let error {
                Text(SummaryCopy.claudeKeyError(error))
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Summaries.claudeKeyError)
            }
            #if os(macOS)
            HStack {
                Spacer()
                Button(SummaryCopy.cancel, action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(AX.Summaries.claudeKeyCancel)
                saveButton
                    .keyboardShortcut(.defaultAction)
            }
            #endif
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.claudeKeySheet)
    }

    private var saveButton: some View {
        Button(SummaryCopy.claudeKeySave, action: save)
            .disabled(saving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier(AX.Summaries.claudeKeySave)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let typed = key
        Task { @MainActor in
            do throws(HostedKeyError) {
                try await hosted.saveKey(typed)
                saving = false
                onClose()
            } catch {
                self.error = error
                saving = false
            }
        }
    }
}
