import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries → Models on the iPhone (`model-providers.md` §8 "iPhone"): the one list across devices as a
/// `List`, top first, each row as on the Mac ("1  qwen3:14b", "on MacBook Pro · Ready · seen 2 minutes ago"). Edit
/// (top right) shows the reorder handles, and a drag moves a row in one edit; a swipe removes a row; the long-press
/// menu has the row's moves and Remove. Add Model (top right) brings back a removed row. Under the list, its notes
/// (no note about model servers: the iPhone has none), then Waiting ("Wait for a model higher up") and its footnote.
///
/// Everything shown comes from `ModelRanking.presentation`, the same as the Mac's card; this page only lays it out.
/// While the list loads from iCloud (D3a) nothing can be moved, removed or added, and the notes say so.
struct ModelListPage: View {
    @Environment(AppEnvironment.self) private var env
    @State private var listFull = false

    private let copy = SummaryCopy()

    var body: some View {
        if let providers = env.providers, let ranking = env.ranking {
            page(providers, ranking)
                .followsModelList(ranking)
        }
    }

    private func page(_ providers: LanguageProviders, _ ranking: ModelRanking) -> some View {
        // Observed, so the rows follow a model or Apple Intelligence becoming ready and the list changing.
        _ = providers.availabilityRevision
        _ = env.summaries?.revision
        return TimelineView(.periodic(from: .now, by: 60)) { _ in
            // Each minute, so "seen 2 minutes ago" keeps up.
            let model = ranking.presentation(opener: nil)
            let actions = ModelListCard.Actions.make(ranking: ranking, summaries: env.summaries, addServer: nil) {
                note($0)
            }
            ScrollViewReader { scroll in
            List {
                Section {
                    if let empty = model.emptyText {
                        Text(empty)
                            .font(DS.Typo.meta)
                            .foregroundStyle(DS.Colour.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(AX.Summaries.emptyList)
                    }
                    ForEach(model.rows) { row in
                        ModelListRow(row: row, actions: actions, showsMenu: false)
                            .listRowInsets(EdgeInsets())
                            .moveDisabled(!model.canEdit)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if row.canRemove {
                                    Button(SummaryCopy.removeSwipe, role: .destructive) { actions.remove(row.ref) }
                                        .accessibilityIdentifier(AX.Summaries.removeSwipe(row.index))
                                }
                            }
                    }
                    .onMove { source, destination in
                        guard let (i, place) = ModelListPresentation.moveTarget(from: source, to: destination,
                                                                                count: model.rows.count)
                        else { return }
                        note(ranking.move(model.rows[i].ref, to: place))
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 0) {
                        ModelListNotes(model: model, listFull: listFull)
                    }
                    .plainListRow()
                }

                Section {
                    VStack(alignment: .leading, spacing: 0) {
                        SettingsSectionHeader(SummaryCopy.waitingHeader)
                        WaitCard(ranking: ranking, onResult: { note($0) }, onFocus: { focused in
                            // The list brings the field to just above the keyboard, which is where the keyboard's
                            // Done floats: once the keyboard is up, bring the whole row (its footnote too) into view,
                            // so the field sits clear above Done.
                            guard focused else { return }
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(450))
                                withAnimation { scroll.scrollTo(Self.waitRowID, anchor: .bottom) }
                            }
                        })
                    }
                    .plainListRow()
                    .id(Self.waitRowID)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        AddModelMenuItems(model: model, actions: actions)
                    } label: {
                        Label(copy.addModel, systemImage: "plus")
                    }
                    .disabled(!model.canEdit)
                    .accessibilityIdentifier(AX.Summaries.addModel)
                    ModelListEditButton(canStart: model.canEdit && model.rows.count >= 2)
                }
            }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.modelsPage)
        .navigationTitle(SummaryCopy.modelsRow)
        .inlineNavigationTitle()
        .screenBackground()
    }

    private static let waitRowID = "wait"

    private func note(_ result: ModelRanking.EditResult) {
        listFull = ModelListCard.Actions.showsListFull(after: result, was: listFull)
    }
}

/// Edit (top right): disabled while there is nothing to reorder or the list can't be edited yet, but never while the
/// list is in Edit, so Done always ends it (a row removed by a swipe, or on another device, can leave fewer than two).
private struct ModelListEditButton: View {
    let canStart: Bool
    @Environment(\.editMode) private var editMode

    var body: some View {
        EditButton()
            .disabled(!canStart && editMode?.wrappedValue.isEditing != true)
            .accessibilityIdentifier(AX.Summaries.editList)
    }
}

private extension View {
    /// A row of the page that is not part of the list's card: no background, no separator, no inset of its own (the
    /// notes and the Waiting card set their own).
    func plainListRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
