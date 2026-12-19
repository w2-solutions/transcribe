import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries & Models on the Mac (boards S-Mac-Summaries and S-Mac-Models of the glass build, 2026-12-19;
/// `settings-glass.md`, `model-providers-ui.md`): the two old panes as the two halves of one, chosen with the
/// segmented control in the pane's header (`MacSummariesSegmentControl`, drawn by the window beside the title).
///
/// - Summaries: the switches, the model summaries use and the summary instructions (`SummariesSettingsSection`); its
///   "Models…" row switches to the other half.
/// - Models: the providers, the model list, the wait and the model for tags and spaces (`ModelsSettingsSection`).
///
/// Which half shows is `MacSettingsNavigator.summariesSegment`: `navigator.show(.models)` and the Models launch route
/// open the Models half, everything else leaves it where it was.
struct MacSettingsSummariesPane: View {
    @Environment(MacSettingsNavigator.self) private var navigator
    /// Settings → Models → Add Model… → "Add a Server Address…".
    let onAddServer: () -> Void

    var body: some View {
        switch navigator.summariesSegment {
        case .summaries:
            SummariesSettingsSection(onOpenModels: { navigator.summariesSegment = .models })
                .settingsSectionHeaderHidden()
        case .models:
            ModelsSettingsSection(onAddServer: onAddServer)
        }
    }
}

/// Summaries | Models, at the trailing end of the pane's header.
struct MacSummariesSegmentControl: View {
    @Environment(MacSettingsNavigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        CompactSegmentedControl(SummaryCopy.settingsTitle, options: SummariesSegment.allCases,
                                selection: $navigator.summariesSegment, title: { $0.title }, size: .regular,
                                id: AX.MacSettings.summariesSegment,
                                optionID: { AX.MacSettings.summariesSegmentOption($0.rawValue) },
                                valueText: { $0.rawValue })
    }
}
