import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries & Models on the iPhone (board P-Set-Summaries, glass build of 2026-12-19;
/// `model-providers-ui.md` "Glass build"). Top to bottom: "Summarise recordings automatically", "Suggest tags" and
/// "Suggest a space" with their note (`auto-tags.md`); "Made by" (with "All your devices"): the model list's rows,
/// read-only (rank, model, where and state), then the "Models" row, which opens the Models page (order, Add Model,
/// the Claude API key, waiting) and still names the first ready model as its value (`AX.Summaries.uses`); one card
/// with "Summary instructions" (Default or Custom, opening its page); the footnote cut after its first sentence, with
/// More. Turning the switch off never deletes a summary; the switch is disabled on an iPhone that cannot run Apple's
/// model.
struct SummariesPhonePage: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router

    var body: some View {
        if let providers = env.providers, let ranking = env.ranking {
            page(providers, ranking)
                .followsModelList(ranking)
        }
    }

    private func page(_ providers: LanguageProviders, _ ranking: ModelRanking) -> some View {
        @Bindable var settings = env.settings
        // Observed, so "Uses" follows a model or Apple Intelligence becoming ready and the list changing.
        _ = providers.availabilityRevision
        _ = env.summaries?.revision
        let ineligible = providers.onDevice.availability() == .unavailable(.deviceNotEligible)
        let model = ranking.presentation(opener: nil)
        return ScrollView {
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                ListCard {
                    SettingsListToggle(title: SummaryCopy.autoSwitch, isOn: $settings.autoSummaries,
                                       isEnabled: !ineligible)
                        .accessibilityIdentifier(AX.Summaries.auto)
                    SettingsListToggle(title: SummaryCopy.suggestTagsSwitch, isOn: $settings.suggestTags)
                        .accessibilityIdentifier(AX.Summaries.suggestTags)
                    SettingsListToggle(title: SummaryCopy.suggestSpace, isOn: $settings.suggestSpace)
                        .accessibilityIdentifier(AX.Summaries.suggestSpace)
                }
                SettingsListFootnote(SummaryCopy.suggestTagsNote, id: AX.Summaries.suggestTagsNote)
                SectionHeading(Self.madeByHeading,
                               trailing: SettingsPagesModel.modelsScope(syncOn: ranking.listsOtherDevices,
                                                                        platform: .current),
                               style: .list)
                    .padding(.top, 10)
                ListCard {
                    ForEach(model.rows) { row in
                        madeByRow(row)
                    }
                    Button {
                        router.path.append(.settingsPage(.models))
                    } label: {
                        SettingsListRow(SummaryCopy.modelsRow, subtitle: Self.modelsRowDetail,
                                        value: model.rows.isEmpty ? model.firstReady : nil, accessory: .chevron,
                                        titleColour: DS.Colour.accentText)
                            .accessibilityValue(model.firstReady)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.Summaries.uses)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AX.PhoneSettings.madeBy)
                // The order is changed on Models, so this note never says "Drag".
                ListFootnote(SummaryCopy().listNote(reorderable: false))
                ListCard {
                    Button {
                        router.path.append(.settingsPage(.summaryInstructions))
                    } label: {
                        SettingsListRow(SummaryCopy.instructionsHeader, value: instructionsValue(ranking),
                                        accessory: .chevron)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.Summaries.instructionsRow)
                }
                .padding(.top, 10)
                SettingsListFootnote(SettingsPagesModel.summariesFootnote(footnote(model, ineligible: ineligible)),
                                     id: AX.Summaries.footnote)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Summaries.section)
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        // As every Settings page (`SettingsListPage`).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.screen)
        .navigationTitle(SummaryCopy.settingsTitle)
        .inlineNavigationTitle()
        .screenBackground()
    }

    static let madeByHeading = "Made by"
    /// Under the Models row: what its page holds.
    static let modelsRowDetail = "Order, Add Model, Claude API key, waiting"

    /// One model of the list, read-only: its rank in a small disc, the model, and where it is and its state under
    /// it. One VoiceOver element: "1. Apple’s on-device model", value the line under it.
    private func madeByRow(_ row: ModelListPresentation.Row) -> some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            Text("\(row.rank)")
                .scaledFont(size: 13, weight: .semibold, relativeTo: .footnote)
                .monospacedDigit()
                .foregroundStyle(row.index == 0 ? DS.Colour.accentText : DS.Colour.secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(row.index == 0 ? DS.Colour.accentFill : DS.Colour.neutralFill))
                .accessibilityHidden(true)
            SettingsListRow(row.model, subtitle: row.subtitle)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.rank). \(row.model)")
        .accessibilityValue(row.subtitle)
        .accessibilityIdentifier(AX.PhoneSettings.madeByRow(row.index))
    }

    private func instructionsValue(_ ranking: ModelRanking) -> String {
        ranking.promptIsCustom ? SummaryCopy.instructionsCustom : SummaryCopy.instructionsDefault
    }

    /// While the visible list holds only Apple's model the footnote is Apple's ("nothing is sent anywhere"); otherwise
    /// the list's.
    private func footnote(_ model: ModelListPresentation, ineligible: Bool) -> String {
        let copy = SummaryCopy()
        guard model.appleOnly else { return SummaryCopy.listFootnote }
        return ineligible ? copy.ineligibleFootnote : copy.footnote
    }
}

/// Settings → Models on the iPhone (2026-12-18, `model-providers-ui.md` "Models and Summaries"), the model list
/// inline. Top to bottom: "Providers" (`ProvidersCard`); the heading "Order" with "All your devices" (or "This iPhone"
/// with sync off) at its right; one card with the list's rows (rank badge, model, "on MacBook Pro · Ready · seen 2
/// minutes ago", the ⋯ menu, the drag handle) and "Add Model" last; the list's notes; "If a preferred model isn't
/// ready" (the wait, `WaitCard`); "Model for tags and spaces" (`SmallJobsCard`, where this build has Claude).
///
/// A row's handle drags it onto another row, which it takes the place of (`ModelListPresentation.dropTarget`); the ⋯
/// menu, the long-press menu and VoiceOver's actions move it too. Everything shown comes from
/// `ModelRanking.presentation`; this page only lays it out and hands each choice to the ranking. While the list loads
/// from iCloud (D3a) nothing can be moved, removed or added, and the notes say so.
struct ModelsPhonePage: View {
    @Environment(AppEnvironment.self) private var env
    @State private var listFull = false
    @State private var editingKey = false

    var body: some View {
        if let providers = env.providers, let ranking = env.ranking {
            page(providers, ranking)
                .followsModelList(ranking)
        }
    }

    private func page(_ providers: LanguageProviders, _ ranking: ModelRanking) -> some View {
        // Observed, so the rows follow a model or Apple Intelligence becoming ready, the list and the key changing.
        _ = providers.availabilityRevision
        _ = env.summaries?.revision
        return ScrollViewReader { scroll in
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    // Each minute, so "seen 2 minutes ago" keeps up.
                    let model = ranking.presentation(opener: nil)
                    VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                        SectionHeading(SummaryCopy.providersHeader, style: .list)
                        ProvidersCard(hosted: providers.hosted, model: model, editingKey: $editingKey)
                        SectionHeading(SummaryCopy.orderHeader,
                                       trailing: SettingsPagesModel.modelsScope(syncOn: ranking.listsOtherDevices,
                                                                                platform: .current),
                                       style: .list)
                        PhoneModelListCard(model: model, actions: actions(ranking))
                        PhoneModelListNotes(model: model, listFull: listFull)
                        WaitCard(ranking: ranking, onResult: { note($0) }, onFocus: { focused in
                            // Once the keyboard is up, bring the whole card (its notes too) into view, so the field
                            // sits clear above the keyboard's Done.
                            guard focused else { return }
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(450))
                                withAnimation { scroll.scrollTo(Self.waitID, anchor: .bottom) }
                            }
                        }, listLook: true)
                        .id(Self.waitID)
                        if let hosted = providers.hosted {
                            SectionHeading(SummaryCopy.smallJobsHeader, style: .list)
                            SmallJobsCard(hosted: hosted, model: model)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(AX.Models.section)
                }
                .padding(.horizontal, DS.Space.screenInset)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        // As every Settings page (`SettingsListPage`).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.screen)
        .sheet(isPresented: $editingKey) {
            if let hosted = providers.hosted {
                ClaudeKeySheet(hosted: hosted) { editingKey = false }
            }
        }
        .navigationTitle(SummaryCopy.modelsTitle)
        .inlineNavigationTitle()
        .screenBackground()
    }

    private static let waitID = "wait"

    private func actions(_ ranking: ModelRanking) -> ModelListCard.Actions {
        .make(ranking: ranking, summaries: env.summaries, addServer: nil,
              addClaudeKey: { editingKey = true }) { note($0) }
    }

    private func note(_ result: ModelRanking.EditResult) {
        listFull = ModelListCard.Actions.showsListFull(after: result, was: listFull)
    }
}

/// The page's model card (board S-iPhone-Summaries): the empty text or the rows, then "Add Model". Each row is the
/// shared `ModelListRow` with the drag handle after its ⋯ menu.
private struct PhoneModelListCard: View {
    let model: ModelListPresentation
    let actions: ModelListCard.Actions

    /// The row a dragged handle is over (drawn with the accent fill).
    @State private var dropTarget: String?
    private let copy = SummaryCopy()

    var body: some View {
        let ids = model.rows.map(\.id)
        VStack(alignment: .leading, spacing: 0) {
            if let empty = model.emptyText {
                Text(empty)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ModelListCard.inset)
                    .padding(.vertical, 12)
                    .accessibilityIdentifier(AX.Summaries.emptyList)
                hairline
            }
            ForEach(model.rows) { row in
                if row.index > 0 { hairline }
                rowView(row, ids: ids)
            }
            if !model.rows.isEmpty { hairline }
            addModel
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(radius: DS.Radius.list)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.models)
    }

    /// The divider between rows, inset as `ListCard`'s are.
    private var hairline: some View {
        Rectangle()
            .fill(DS.Colour.divider)
            .frame(height: 1)
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .accessibilityHidden(true)
    }

    private func rowView(_ row: ModelListPresentation.Row, ids: [String]) -> some View {
        HStack(spacing: 0) {
            ModelListRow(row: row, actions: actions)
            if model.canReorder {
                handle(row)
                    .padding(.trailing, 8)
            }
        }
        .background {
            if dropTarget == row.id {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(DS.Colour.accentFill)
                    .padding(.horizontal, 4)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            dropTarget = nil
            guard model.canReorder, let dragged = items.first,
                  let (i, place) = ModelListPresentation.dropTarget(dragged: dragged, onto: row.index, ids: ids)
            else { return false }
            actions.move(model.rows[i].ref, place)
            return true
        } isTargeted: { targeted in
            if targeted {
                dropTarget = row.id
            } else if dropTarget == row.id {
                dropTarget = nil
            }
        }
    }

    /// The board's two-line handle in a 30 pt box. It drags the row's id; for VoiceOver it is "Drag to reorder" with
    /// the model as its value and Move up and Move down as its actions.
    private func handle(_ row: ModelListPresentation.Row) -> some View {
        Image(systemName: "equal")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(DS.Colour.chevron)
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .draggable(row.id) {
                Text(row.model)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SummaryCopy.dragToReorder)
            .accessibilityValue(row.model)
            .accessibilityIdentifier(AX.Summaries.modelGrip(row.index))
            .accessibilityAction(named: SummaryCopy.moveUpAction) { if row.canMoveUp { actions.moveUp(row.ref) } }
            .accessibilityAction(named: SummaryCopy.moveDownAction) { if row.canMoveDown { actions.moveDown(row.ref) } }
    }

    /// "Add Model": removed rows come back from its menu (on the iPhone only removed rows can be there).
    private var addModel: some View {
        Menu {
            AddModelMenuItems(model: model, actions: actions)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityHidden(true)
                Text(copy.addModel)
                    .modifier(SettingsListTitleFont())
                Spacer(minLength: 0)
            }
            .foregroundStyle(model.canEdit ? DS.Colour.accentText : DS.Colour.secondary)
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .frame(minHeight: SettingsListMetrics.minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canEdit)
        .accessibilityIdentifier(AX.Summaries.addModel)
    }
}

/// The notes under the page's model card, as footnotes are placed under a `ListCard`: "Loading your list from iCloud…"
/// while it can't be edited, the amber "Your model list is full…" after a refused edit, the list note, the removed note
/// and the sync-off note (no server note: the iPhone has no model servers).
private struct PhoneModelListNotes: View {
    let model: ModelListPresentation
    let listFull: Bool

    var body: some View {
        if let loading = model.loadingNote {
            ListFootnote(loading, id: AX.Summaries.listLoading)
        }
        if listFull {
            AmberNote(text: SummaryCopy.listFull, inset: 4)
                .accessibilityIdentifier(AX.Summaries.listFull)
        }
        ListFootnote(model.listNote, id: AX.Summaries.listNote)
        if let removed = model.removedNote {
            ListFootnote(removed, id: AX.Summaries.removedNote)
        }
        if let off = model.syncOffNote {
            ListFootnote(off, id: AX.Summaries.syncOffNote)
        }
    }
}
