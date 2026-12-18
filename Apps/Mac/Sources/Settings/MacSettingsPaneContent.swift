import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// What each pane of the sidebar Settings window holds (boards S-Mac-*; `settings-redesign.md` "Mac"), below the pane's
/// title. Panes keep their controls and ids: they are the existing sections, placed in the boards' order; only the
/// Overview is new (`MacSettingsOverviewPane`). Sharing is drawn by the window itself (it needs its own navigation
/// stack).
struct MacSettingsPaneContent: View {
    let pane: MacSettingsPane
    /// Opens another pane (the Overview's steps and rows).
    let open: (MacSettingsPane) -> Void
    /// Settings → Models → Add Model… → "Add a Server Address…".
    let onAddServer: () -> Void
    /// Shows a toast on the window: text, SF Symbol, id.
    let showToast: (String, String, String) -> Void

    /// Sharing without a share transport in this copy of the app (the tabbed window leaves the tab out).
    static let sharingUnavailable = "Sharing needs iCloud, which this copy of Transcribe can’t use."
    /// General's tag icons footnote: the board's, with "in the sidebar, lists and tag picker" made "in lists, menus and
    /// the tag picker", since the new home has no sidebar.
    static let tagIconsFootnote = "Emoji or Symbols. Symbols draws each tag’s emoji as a matching SF Symbol in lists, menus and the tag picker; the tag’s name keeps its emoji. This Mac only."

    var body: some View {
        switch pane {
        case .overview:
            MacSettingsOverviewPane(open: open)
        case .iCloud:
            SyncSettingsSection()
        case .sharing:
            // Drawn by `MacSettingsSidebarWindow.sharingPane`.
            EmptyView()
        case .claude:
            ClaudeSettingsSection { text, symbol in showToast(text, symbol, AX.Claude.copiedToast) }
                .settingsSectionHeaderHidden()
        case .recording:
            recording
        case .alwaysOn:
            AlwaysOnSettingsSection()
        case .shortcuts:
            ShortcutsSettingsSection(inPane: true)
        case .dictation:
            dictation
        case .models:
            // The providers, the model list, the wait and the model for tags and spaces (`model-providers-ui.md`).
            ModelsSettingsSection(onAddServer: onAddServer)
        case .summaries:
            // The switches, the model summaries use (opening Models) and the summary instructions.
            SummariesSettingsSection(onOpenModels: { open(.models) }).settingsSectionHeaderHidden()
        case .general:
            general
        case .about:
            MacAboutPane(showToast: { text, symbol in showToast(text, symbol, AX.Settings.copiedToast) })
        }
    }

    /// Default source and language, asking to record calls, speakers, speech models (always-on has its own pane).
    /// Board S-Mac-Recording: each block under its own heading, in the redesign's cards.
    @ViewBuilder private var recording: some View {
        RecordingSourceSection()
        CallPromptSettingsSection()
        SectionHeading(Self.speakersHeading, style: .list)
        SpeakersSettingsSection(includesLanguage: false) { text, symbol in
            showToast(text, symbol, AX.Settings.copiedToast)
        }
        SectionHeading(Self.speechModelsHeading, style: .list)
        ListCard { ModelSettingsRow() }
    }

    static let speakersHeading = "Speakers"
    static let speechModelsHeading = "Speech models"

    /// Learn from my fixes, the word list, and how dictation pastes (moved out of the Shortcuts tab).
    @ViewBuilder private var dictation: some View {
        DictationWordsSettings(inPane: true)
        MacDictationPrivacyLink()
    }

    /// Appearance and the copy rows with their footnote, then Tags: Tag icons with its footnote (board S-Mac-General).
    @ViewBuilder private var general: some View {
        ListCard {
            AppearanceSettingsRow()
            AutoCopySettingsRow()
            FillerWordsSettingsRow()
        }
        SettingsListFootnote(TranscriptsSettingsSection.footnote)
        SectionHeading(SettingsPagesModel.tagsHeading, style: .list)
        ListCard {
            TagIconsSettingsRow()
        }
        SettingsListFootnote(Self.tagIconsFootnote)
    }
}

/// Dictation's "How dictation pastes, and what stays on this Mac": a link that shows the dictation part of the
/// shortcuts' privacy text (`ShortcutsSettingsSection.dictationPrivacy`) under it.
private struct MacDictationPrivacyLink: View {
    @State private var shown = false

    static let title = "How dictation pastes, and what stays on this Mac"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { shown.toggle() } label: {
                Text(Self.title).font(.system(size: 12)).foregroundStyle(DS.Colour.accentText)
            }
            .buttonStyle(.plain)
            .accessibilityValue(shown ? "expanded" : "collapsed")
            .accessibilityIdentifier(AX.MacSettings.dictationPrivacy)
            if shown {
                Text(ShortcutsSettingsSection.dictationPrivacy)
                    .font(.system(size: 12))
                    .lineSpacing(2)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Shortcuts.privacy)
            }
        }
        .padding(.horizontal, 4)
    }
}

/// About (board S-Mac-About): the app's icon, "Transcribe" and the version with the update button, the automatic switch
/// in its card and its note (`UpdatesSettingsSection`), Acknowledgements… as a pill, Troubleshooting (both
/// logs, each with Copy at its right), and the closing line.
/// There is no Updates pane.
private struct MacAboutPane: View {
    let showToast: (String, String) -> Void
    @State private var isShowingAcknowledgements = false

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            UpdatesSettingsSection()
            // Board S-Mac-About: Acknowledgements… is a grey pill alone in its card.
            ListCard {
                HStack(spacing: 0) {
                    Button("Acknowledgements…") { isShowingAcknowledgements = true }
                        .buttonStyle(SettingsPillButtonStyle())
                        .fixedSize()
                        .accessibilityIdentifier(AX.Settings.acknowledgementsRow)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, SettingsListMetrics.verticalPadding)
                .frame(minHeight: SettingsListMetrics.minHeight)
            }
            TroubleshootingSettingsSection(showToast: showToast)
            SettingsFooter()
        }
        .sheet(isPresented: $isShowingAcknowledgements) {
            NavigationStack {
                AttributionsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { isShowingAcknowledgements = false } }
                    }
            }
            .frame(minWidth: 520, minHeight: 480)
        }
    }
}
