import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Summaries → Models on the iPhone (`model-providers-ui.md` "iPhone"): the one list across devices as a
/// `List`, top first, each row as on the Mac (its rank badge, "qwen3:14b", "on MacBook Pro · Ready · seen 2 minutes
/// ago"). The reorder handles show all the time while there is something to reorder (the list stays in edit mode, with
/// no delete controls), and a drag moves a row in one edit. Each row's ⋯ menu, and its long-press menu, have Move to
/// top, Move up, Move down and Remove from list (a List in edit mode has no swipe actions). Add Model (top right)
/// brings back a removed row. Under the list, its notes (no note about model servers: the iPhone has none), then "When
/// a model isn't ready" and its footnote.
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
                        ModelListRow(row: row, actions: actions)
                            .listRowInsets(EdgeInsets())
                            .moveDisabled(!model.canReorder)
                            .deleteDisabled(true)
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
            // Always in edit mode, so the reorder handles show without an Edit button; no row can be deleted here
            // (Remove is in each row's menu), so no delete control shows.
            .environment(\.editMode, .constant(.active))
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

private extension View {
    /// A row of the page that is not part of the list's card: no background, no separator, no inset of its own (the
    /// notes and the wait card set their own).
    func plainListRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
