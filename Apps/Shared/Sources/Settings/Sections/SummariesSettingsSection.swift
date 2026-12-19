import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries & Models → Summaries on the Mac (`summaries-ui.md` "Decisions: Settings → Summaries"; board
/// S-Mac-Summaries, glass build of 2026-12-19, `model-providers-ui.md` "Glass build"), top to bottom: one card with
/// "Summarise recordings automatically", "Suggest tags" and "Suggest a space", each with a line under it, and "Made
/// by" (the first ready model, with "Models…" opening the model list); their note; "Summary instructions": "What to
/// put in a summary", Default or Custom with Edit… (`SummaryInstructionsSheet`); the footnote. The iPhone's page is
/// `SummariesPhonePage`.
///
/// Turning the switch off never deletes a summary. The switch is disabled on a device that cannot run Apple's model
/// (the "Sync audio" precedent). While the list holds only Apple's model the footnote is Apple's ("nothing is sent
/// anywhere"); otherwise the list's.
struct SummariesSettingsSection: View {
    /// Opens Settings → Models (the "Uses" row). Nil: the row shows no action.
    var onOpenModels: (() -> Void)? = nil

    @Environment(AppEnvironment.self) private var env
    @Environment(\.settingsSectionHeaderHidden) private var headerHidden
    @State private var editingInstructions = false

    private let copy = SummaryCopy()

    var body: some View {
        if let providers = env.providers, let ranking = env.ranking {
            section(providers, ranking)
                .followsModelList(ranking)
        }
    }

    private func section(_ providers: LanguageProviders, _ ranking: ModelRanking) -> some View {
        @Bindable var settings = env.settings
        // Observed, so "Uses" follows a model becoming ready and the list changing.
        _ = providers.availabilityRevision
        _ = env.summaries?.revision
        let ineligible = providers.onDevice.availability() == .unavailable(.deviceNotEligible)
        return TimelineView(.periodic(from: .now, by: 60)) { _ in
            let model = ranking.presentation(opener: env.summaries?.opener)
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                // Board S-Mac-Summaries: the pane (or page) is titled "Summaries & Models", so the section's own
                // heading says what this card is about; hidden where the caller asks (`settingsSectionHeaderHidden`).
                if !headerHidden {
                    SectionHeading(Self.afterEachHeading, style: .list)
                }
                ListCard {
                    SettingsListToggle(title: SummaryCopy.autoSwitch, isOn: $settings.autoSummaries,
                                       isEnabled: !ineligible, subtitle: Self.autoDetail)
                        .accessibilityIdentifier(AX.Summaries.auto)
                    SettingsListToggle(title: SummaryCopy.suggestTagsSwitch, isOn: $settings.suggestTags,
                                       subtitle: Self.suggestTagsDetail)
                        .accessibilityIdentifier(AX.Summaries.suggestTags)
                    SettingsListToggle(title: SummaryCopy.suggestSpace, isOn: $settings.suggestSpace,
                                       subtitle: Self.suggestSpaceDetail)
                        .accessibilityIdentifier(AX.Summaries.suggestSpace)
                    #if os(macOS)
                    madeByRow(model)
                    #endif
                }
                ListFootnote(SummaryCopy.suggestTagsNote, id: AX.Summaries.suggestTagsNote)
                #if os(macOS)
                instructions(ranking)
                #endif
                ListFootnote(footnote(model, ineligible: ineligible), id: AX.Summaries.footnote)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.section)
        #if os(macOS)
        .sheet(isPresented: $editingInstructions) {
            SummaryInstructionsSheet(ranking: ranking) { editingInstructions = false }
        }
        #endif
    }

    private func instructionsValue(_ ranking: ModelRanking) -> String {
        ranking.promptIsCustom ? SummaryCopy.instructionsCustom : SummaryCopy.instructionsDefault
    }

    private func footnote(_ model: ModelListPresentation, ineligible: Bool) -> String {
        guard model.appleOnly else { return SummaryCopy.listFootnote }
        return ineligible ? copy.ineligibleFootnote : copy.footnote
    }

    // MARK: Board S-Mac-Summaries (glass build of 2026-12-19)

    static let afterEachHeading = "After each recording"
    static let autoDetail = "A title, an overview, key points, decisions and action items."
    static let suggestTagsDetail = "Adds up to 2 of your tags that fit, if the recording has none."
    static let suggestSpaceDetail = "When no rule files a new recording, files it in the space that fits its summary. You can always move it."
    static let madeByHeading = "Made by"
    static let madeByDetail = "The first model in your list that’s ready."

    #if os(macOS)
    /// "Made by": the model summaries use now, with "Models…" at its right (opening the model list).
    private func madeByRow(_ model: ModelListPresentation) -> some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            SettingsListRow(Self.madeByHeading, subtitle: Self.madeByDetail, value: model.firstReady)
            if let onOpenModels {
                Button(SummaryCopy.modelsTitle + "…", action: onOpenModels)
                    .buttonStyle(SettingsPillButtonStyle())
                    .accessibilityIdentifier(AX.Summaries.usesOpen)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.uses)
    }

    /// "Summary instructions" with "All your devices": "What to put in a summary", Default or Custom, with Edit….
    @ViewBuilder
    private func instructions(_ ranking: ModelRanking) -> some View {
        ModelsHeading(title: SummaryCopy.instructionsHeader, showsScope: true)
        ListCard {
            HStack(spacing: SettingsListMetrics.spacing) {
                SettingsListRow(SummaryCopy.instructionsRow, value: instructionsValue(ranking))
                    .accessibilityIdentifier(AX.Summaries.instructionsRow)
                Button(copy.editInstructions) { editingInstructions = true }
                    .buttonStyle(SettingsPillButtonStyle())
                    .accessibilityIdentifier(AX.Summaries.instructionsEdit)
            }
        }
    }
    #endif
}

/// Settings → Models on the Mac (2026-12-18, Liam: model selection apart from summaries; `model-providers-ui.md`
/// "Models and Summaries"), top to bottom: "Providers" (`ProvidersCard`: Apple Intelligence, Anthropic with the key,
/// model servers on this Mac); "Order" with "All your devices", the one list across devices (`ModelListCard`) and its
/// notes; "When a model isn't ready" (`WaitCard`); "Model for tags and spaces" (`SmallJobsCard`, where this build has
/// Claude).
///
/// Everything shown comes from `ModelRanking.presentation`; this view only lays it out and hands each choice to the
/// ranking or the summary jobs.
struct ModelsSettingsSection: View {
    /// "Add a Server Address…" (the Mac's sheet, presented by its Settings window). Nil: not offered.
    var onAddServer: (() -> Void)? = nil

    @Environment(AppEnvironment.self) private var env
    @State private var listFull = false
    @State private var editingKey = false

    var body: some View {
        if let providers = env.providers, let ranking = env.ranking {
            section(providers, ranking)
                .followsModelList(ranking)
        }
    }

    private func section(_ providers: LanguageProviders, _ ranking: ModelRanking) -> some View {
        // Observed, so the rows follow a model or Apple Intelligence becoming ready, the list changing, a server
        // app's answer or opening, and the key changing.
        _ = providers.availabilityRevision
        _ = env.summaries?.revision
        return TimelineView(.periodic(from: .now, by: 60)) { _ in
            // Each minute, so "seen 2 minutes ago" keeps up.
            let model = ranking.presentation(opener: env.summaries?.opener)
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                ModelsHeading(title: SummaryCopy.providersHeader)
                ProvidersCard(hosted: providers.hosted, model: model, editingKey: $editingKey)
                ModelsHeading(title: SummaryCopy.orderHeader, showsScope: true)
                ModelListCard(model: model, actions: actions(ranking))
                ModelListNotes(model: model, listFull: listFull)
                ModelsHeading(title: SummaryCopy.waitingHeader)
                WaitCard(ranking: ranking) { note($0) }
                if let hosted = providers.hosted {
                    ModelsHeading(title: SummaryCopy.smallJobsHeader)
                    SmallJobsCard(hosted: hosted, model: model)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Models.section)
        .sheet(isPresented: $editingKey) {
            if let hosted = providers.hosted {
                ClaudeKeySheet(hosted: hosted) { editingKey = false }
            }
        }
    }

    private func actions(_ ranking: ModelRanking) -> ModelListCard.Actions {
        .make(ranking: ranking, summaries: env.summaries, addServer: onAddServer,
              addClaudeKey: { editingKey = true }) { note($0) }
    }

    private func note(_ result: ModelRanking.EditResult) {
        listFull = ModelListCard.Actions.showsListFull(after: result, was: listFull)
    }
}

/// A heading in the board's case (S-Mac-Summaries), with "All your devices" (or "This Mac" with sync off) at the right
/// of the ones that hold synced choices. It adds no space of its own: the page's 10 pt spacing sets it from the card
/// above and the card under it, as on every other pane.
private struct ModelsHeading: View {
    let title: String
    var showsScope = false

    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let syncOn = env.sync != nil && env.settings.syncEnabled
        SectionHeading(title,
                       trailing: showsScope ? SettingsPagesModel.modelsScope(syncOn: syncOn, platform: .current) : nil,
                       style: .list)
    }
}

extension ModelListCard.Actions {
    /// Every choice of the list goes to the ranking (the list) or the summary jobs (a server's app); what an edit
    /// answered goes to `onResult`.
    @MainActor
    static func make(ranking: ModelRanking, summaries: SummaryJobs?, addServer: (() -> Void)?,
                     addClaudeKey: (() -> Void)? = nil,
                     onResult: @escaping (ModelRanking.EditResult) -> Void) -> ModelListCard.Actions {
        ModelListCard.Actions(
            moveToTop: { onResult(ranking.moveToTop($0)) },
            moveUp: { onResult(ranking.moveUp($0)) },
            moveDown: { onResult(ranking.moveDown($0)) },
            move: { onResult(ranking.move($0, to: $1)) },
            remove: { onResult(ranking.remove($0)) },
            add: { onResult(ranking.add($0)) },
            openApp: { summaries?.openServerApp($0) },
            setOpensWhenNeeded: { summaries?.setOpensWhenNeeded($0, $1) },
            addServer: addServer,
            addClaude: { onResult(ranking.addClaude(model: $0)) },
            addClaudeKey: addClaudeKey)
    }

    /// "Your model list is full. Remove a model first." shows after a refused edit, until the next one is saved.
    static func showsListFull(after result: ModelRanking.EditResult, was shown: Bool) -> Bool {
        switch result {
        case .saved: false
        case .listFull: true
        case .notNow: shown
        }
    }
}

/// The notes under the model list, top to bottom: "Loading your list from iCloud…" while it can't be edited, the amber
/// "Your model list is full…" after a refused edit, the list note (what the order means and how to change it), the
/// removed note, the sync-off note and, on the Mac, what a model server receives (the presentation leaves that one out
/// on the iPhone). Drawn as the redesign's footnotes (`ListFootnote`: 12 pt, inset 4), as under every other card.
struct ModelListNotes: View {
    let model: ModelListPresentation
    let listFull: Bool

    var body: some View {
        if let loading = model.loadingNote {
            ListFootnote(loading, id: AX.Summaries.listLoading)
        }
        if listFull {
            AmberNote(text: SummaryCopy.listFull, inset: 4).accessibilityIdentifier(AX.Summaries.listFull)
        }
        ListFootnote(model.listNote, id: AX.Summaries.listNote)
        if let removed = model.removedNote {
            ListFootnote(removed, id: AX.Summaries.removedNote)
        }
        if let off = model.syncOffNote {
            ListFootnote(off, id: AX.Summaries.syncOffNote)
        }
        if let server = model.serverNote {
            ListFootnote(server, id: AX.Summaries.serverNote)
        }
    }
}

extension View {
    /// Keeps the model list current while it shows: its sync state is not observable, so it is read again when the
    /// view appears and when sync is turned on or off or changes state.
    func followsModelList(_ ranking: ModelRanking) -> some View {
        modifier(FollowsModelList(ranking: ranking))
    }
}

private struct FollowsModelList: ViewModifier {
    let ranking: ModelRanking
    @Environment(AppEnvironment.self) private var env

    func body(content: Content) -> some View {
        content
            .task { ranking.refresh() }
            .onChange(of: env.settings.syncEnabled) { ranking.refresh() }
            .onChange(of: env.sync?.status) { ranking.refresh() }
    }
}
