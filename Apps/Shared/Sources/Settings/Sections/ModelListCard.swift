import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The model list's card in Settings → Summaries (`model-providers.md` §8): one row per entry of the one list across
/// devices ("1  qwen3:14b", "on MacBook Pro · Ready · seen 2 minutes ago"), each with its dots menu (Move to Top, Move
/// Up, Move Down, Remove from List, and for a model server's row on this Mac whose app is installed, "Open {App} When
/// Needed"), the same items in a context menu and as VoiceOver actions, and "Open {App}" while that server is not
/// running. The last row is Add Model…: removed rows, models found but not added, installed server apps with no rows,
/// and on the Mac "Add a Server Address…".
///
/// It shows `ModelListPresentation` and hands every choice to `Actions`: no rule about the list lives here (which items
/// can be chosen, the wording, the order are all the presentation's). While the list can't be edited (D3a) every menu
/// is disabled.
struct ModelListCard: View {
    /// What the card's choices do. An edit returns what `ModelRanking` answered, so the section can say when the list is
    /// full.
    struct Actions {
        var moveToTop: (RowRef) -> Void
        var moveUp: (RowRef) -> Void
        var moveDown: (RowRef) -> Void
        var remove: (RowRef) -> Void
        var add: (RowRef) -> Void
        var openApp: (ServerKind) -> Void
        var setOpensWhenNeeded: (ServerKind, Bool) -> Void
        /// "Add a Server Address…" (the Mac's sheet); nil where it is not offered.
        var addServer: (() -> Void)?
    }

    let model: ModelListPresentation
    let actions: Actions

    private let copy = SummaryCopy()

    var body: some View {
        SettingsCard {
            if let empty = model.emptyText {
                Text(empty)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Self.inset)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier(AX.Summaries.emptyList)
            }
            ForEach(model.rows) { row in
                ModelListRow(row: row, actions: actions)
            }
            addMenu
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.models)
        .macStateProbe(AX.Summaries.order, value: model.order)
    }

    #if os(macOS)
    static let inset: CGFloat = 12
    #else
    static let inset: CGFloat = 16
    #endif

    // MARK: Add Model

    private var addMenu: some View {
        Menu {
            AddModelMenuItems(model: model, actions: actions)
        } label: {
            ValueRow(systemImage: "plus", tint: .accent, title: copy.addModel, value: nil, accessory: .menu)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .disabled(!model.canEdit)
        .accessibilityIdentifier(AX.Summaries.addModel)
    }
}

/// The items of Add Model (the Mac's last row of the card, the iPhone's toolbar menu on its Models page): removed
/// rows, models found but not added, installed server apps with no rows, and "Add a Server Address…" where it is
/// offered; with none of these, one disabled item. Which items there are is the presentation's (on the iPhone only
/// removed rows can be there).
struct AddModelMenuItems: View {
    let model: ModelListPresentation
    let actions: ModelListCard.Actions

    var body: some View {
        let picks = model.removed + model.found + model.apps
        ForEach(Array(model.removed.enumerated()), id: \.element.id) { i, option in
            addButton(option, index: i)
        }
        if !model.found.isEmpty {
            Section(model.foundTitle) {
                ForEach(Array(model.found.enumerated()), id: \.element.id) { i, option in
                    addButton(option, index: model.removed.count + i)
                }
            }
        }
        ForEach(Array(model.apps.enumerated()), id: \.element.id) { i, option in
            addButton(option, index: model.removed.count + model.found.count + i)
        }
        if let server = model.addServer, let addServer = actions.addServer {
            if !picks.isEmpty { Divider() }
            Button(server.title, action: addServer)
                .accessibilityIdentifier(AX.Summaries.addServer)
        }
        if let nothing = model.addNothing {
            Button(nothing) {}
                .disabled(true)
                .accessibilityIdentifier(AX.Summaries.addNothing)
        }
    }

    private func addButton(_ option: ModelListPresentation.AddOption, index: Int) -> some View {
        Button(option.title) {
            switch option {
            case .removed(let ref, _), .found(let ref, _): actions.add(ref)
            case .openApp(let kind, _): actions.openApp(kind)
            case .addServer: actions.addServer?()
            }
        }
        .accessibilityIdentifier(AX.Summaries.addModelOption(index))
    }
}

/// One row of the list: its title and subtitle, "Open {App}" while its server is not running, and its dots menu (the
/// Mac's card; the iPhone's Models page moves rows by dragging in Edit and removes them by swiping, so it shows no dots,
/// and keeps the same items in the row's context menu).
struct ModelListRow: View {
    let row: ModelListPresentation.Row
    let actions: ModelListCard.Actions
    var showsMenu = true

    private let copy = SummaryCopy()

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(DS.Typo.rowTitle)
                    .tracking(-0.2)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(row.subtitle)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityValue(row.status)
            // On the Mac a combined element with no role has no value, and may have no frame to right-click
            // (`summaries-ui-tests.md` F2): as static text its label is the title and subtitle, its value the status.
            .staticTextOnMac()
            .accessibilityIdentifier(AX.Summaries.modelRow(row.index))
            .accessibilityAction(named: SummaryCopy.moveUpAction) { if row.canMoveUp { actions.moveUp(row.ref) } }
            .accessibilityAction(named: SummaryCopy.moveDownAction) { if row.canMoveDown { actions.moveDown(row.ref) } }
            if let app = row.openApp {
                Button(SummaryCopy.openApp(app.name)) { actions.openApp(app.kind) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(DS.Colour.accentText)
                    .accessibilityIdentifier(AX.Summaries.openServerApp(row.index))
            }
            if showsMenu {
                dotsMenu
            }
        }
        .padding(.leading, ModelListCard.inset)
        .padding(.trailing, ModelListCard.inset)
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .contextMenu { items }
    }

    private var dotsMenu: some View {
        Menu {
            items
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(DS.Colour.secondary)
                .frame(minWidth: 24, minHeight: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(SummaryCopy.rowOptions)
        .accessibilityIdentifier(AX.Summaries.modelMenu(row.index))
    }

    /// The row's items: the moves, Remove, and the server app's "Open {App} When Needed" with its checkmark. Each is
    /// disabled where the presentation says it can't be chosen.
    @ViewBuilder private var items: some View {
        Button(copy.moveToTop) { actions.moveToTop(row.ref) }
            .disabled(!row.canMoveToTop)
            .accessibilityIdentifier(AX.Summaries.moveTop(row.index))
        Button(copy.moveUp) { actions.moveUp(row.ref) }
            .disabled(!row.canMoveUp)
            .accessibilityIdentifier(AX.Summaries.moveUp(row.index))
        Button(copy.moveDown) { actions.moveDown(row.ref) }
            .disabled(!row.canMoveDown)
            .accessibilityIdentifier(AX.Summaries.moveDown(row.index))
        Divider()
        Button(copy.removeFromList, role: .destructive) { actions.remove(row.ref) }
            .disabled(!row.canRemove)
            .accessibilityIdentifier(AX.Summaries.remove(row.index))
        if let app = row.openWhenNeeded {
            Divider()
            Toggle(copy.openWhenNeeded(app.name), isOn: Binding(
                get: { app.opensWhenNeeded },
                set: { actions.setOpensWhenNeeded(app.kind, $0) }))
                .accessibilityIdentifier(AX.Summaries.openWhenNeeded(row.index))
        }
    }
}
