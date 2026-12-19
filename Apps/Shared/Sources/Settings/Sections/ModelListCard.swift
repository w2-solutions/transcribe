import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
#if os(macOS)
import AppKit
#endif

/// The model list's card in Settings → Summaries on the Mac (`model-providers-ui.md`): one row per entry of the one
/// list across devices, each led by its rank badge (1, 2, 3…; the first drawn strongest), then the model and "on
/// MacBook Pro · Ready · seen 2 minutes ago", "Open {App}" while that server is not running, the dots menu (Move to
/// Top, Move Up, Move Down, Remove from List, and for a model server's row on this Mac whose app is installed, "Open
/// {App} When Needed") and, while the list can be reordered, a grip. The same items are in a context menu and the moves
/// are VoiceOver actions: the keyboard and accessibility route. The last row is Add Model…: removed rows, models found
/// but not added, installed server apps with no rows, and "Add a Server Address…".
///
/// Dragging a row reorders the list: the row lifts and follows the pointer within the card, the rows it passes slide
/// out of its way, and dropping it commits one move (`ModelRanking.move(_:to:)`); Esc, or a drop where it started,
/// changes nothing. Where it lands and how far each row is drawn from its place are `ListReorderDrag`'s, from the
/// rows' measured heights. With Reduce Motion nothing springs.
///
/// It shows `ModelListPresentation` and hands every choice to `Actions`: no rule about the list lives here. While the
/// list can't be edited (D3a) every menu is disabled and nothing drags.
struct ModelListCard: View {
    /// What the card's choices do. An edit returns what `ModelRanking` answered, so the section can say when the list is
    /// full.
    struct Actions {
        var moveToTop: (RowRef) -> Void
        var moveUp: (RowRef) -> Void
        var moveDown: (RowRef) -> Void
        /// A drag: the row to its new 0-based place, in one edit.
        var move: (RowRef, Int) -> Void
        var remove: (RowRef) -> Void
        var add: (RowRef) -> Void
        var openApp: (ServerKind) -> Void
        var setOpensWhenNeeded: (ServerKind, Bool) -> Void
        /// "Add a Server Address…" (the Mac's sheet); nil where it is not offered.
        var addServer: (() -> Void)?
        /// Add Model → a Claude model: a row on every device (`ModelRanking.addClaude`).
        var addClaude: ((String) -> Void)? = nil
        /// "Add Your Claude API Key…": the key sheet.
        var addClaudeKey: (() -> Void)? = nil
    }

    let model: ModelListPresentation
    let actions: Actions

    private let copy = SummaryCopy()

    /// The drag under way: where the row would land and each row's offset.
    @State private var drag: ListReorderDrag?
    /// The dragged row's id, and the rows' ids when the drag began (a list that changes under it ends the drag).
    @State private var draggedID: String?
    @State private var dragIDs: [String] = []
    /// Where the gesture dragging a row began, and where a cancelled one began (Esc, the list changing, the app going
    /// to the background): the cancelled gesture's later events are told by their start and ignored, while a new
    /// gesture always starts afresh, even if the cancelled one never ended.
    @State private var dragStart: CGPoint?
    @State private var cancelledStart: CGPoint?
    /// Each row's measured height, by its id.
    @State private var heights: [String: CGFloat] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @State private var escape = EscapeKeyWatch()
    #endif

    var body: some View {
        ModelListSurface {
            if let empty = model.emptyText {
                Text(empty)
                    .modifier(SettingsListSubtitleFont())
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Self.inset)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier(AX.Summaries.emptyList)
            }
            if !model.rows.isEmpty {
                rows
            }
            addMenu
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.models)
        .macStateProbe(AX.Summaries.order, value: model.order)
        // The list changed under a drag (another device's edit, a row removed): the drag ends without a move.
        .onChange(of: model.rows.map(\.id)) { _, ids in
            if draggedID != nil, ids != dragIDs { cancelDrag() }
        }
        .onChange(of: model.canReorder) { _, can in
            if !can { cancelDrag() }
        }
        // A gesture can end without `onEnded` (the window closing, the app going to the background): never leave a row
        // lifted or the Esc watch installed.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { cancelDrag() }
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            cancelDrag()
        }
        #endif
        .onDisappear { cancelDrag() }
    }

    #if os(macOS)
    static let inset: CGFloat = 12
    #else
    static let inset: CGFloat = 16
    #endif

    // MARK: Rows

    private static let space = "settings.summaries.modelList"

    /// The rows as one block of the card, so the card's own dividers stay out of it: each row draws the hairline above
    /// it, at the place it is drawn while a drag lasts.
    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(model.rows) { row in
                let lifted = draggedID == row.id
                let y = offset(of: row)
                ModelListRow(row: row, actions: actions, showsGrip: model.canReorder)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[row.id] = $0 }
                    .background { if lifted { LiftedRowSurface() } }
                    .overlay(alignment: .top) {
                        if showsHairline(row) {
                            Rectangle().fill(DS.Colour.divider).frame(height: 1).padding(.horizontal, Self.inset)
                        }
                    }
                    .scaleEffect(lifted && !reduceMotion ? 1.015 : 1)
                    .offset(y: y)
                    // The dragged row follows the pointer as it moves; the others slide out of its way.
                    .animation(lifted ? nil : rowAnimation, value: y)
                    .zIndex(lifted ? 1 : 0)
                    #if os(macOS)
                    .pointerStyle(lifted ? .grabActive : nil)
                    #endif
                    .gesture(rowDrag(row), isEnabled: model.canReorder)
            }
        }
        .coordinateSpace(.named(Self.space))
    }

    private var rowAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82)
    }

    private func index(of row: ModelListPresentation.Row) -> Int? {
        draggedID == nil ? nil : dragIDs.firstIndex(of: row.id)
    }

    private func offset(of row: ModelListPresentation.Row) -> CGFloat {
        guard let drag, let i = index(of: row) else { return 0 }
        return CGFloat(drag.offset(of: i))
    }

    private func showsHairline(_ row: ModelListPresentation.Row) -> Bool {
        guard draggedID != row.id else { return false }
        if let drag, let i = index(of: row) { return drag.shownPlace(of: i) > 0 }
        return row.index > 0
    }

    // MARK: Dragging

    private func rowDrag(_ row: ModelListPresentation.Row) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if let cancelledStart, value.startLocation == cancelledStart { return }
                if draggedID == nil { begin(row, at: value.startLocation) }
                guard draggedID == row.id, value.startLocation == dragStart, var moved = drag else { return }
                moved.update(translation: Double(value.translation.height))
                drag = moved
            }
            .onEnded { value in end(row, startedAt: value.startLocation) }
    }

    private func begin(_ row: ModelListPresentation.Row, at start: CGPoint) {
        let ids = model.rows.map(\.id)
        guard model.canReorder, let i = ids.firstIndex(of: row.id),
              let started = ListReorderDrag(heights: ids.map { Double(heights[$0] ?? 44) }, dragged: i)
        else { return }
        cancelledStart = nil
        dragStart = start
        dragIDs = ids
        drag = started
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { draggedID = row.id }
        #if os(macOS)
        // Esc is taken only while a drag runs; with none, the watch lets it through and removes itself.
        escape.start { cancelDrag() }
        #endif
    }

    /// The drop: one move when the row landed somewhere else, then every row settles where the list now puts it (the
    /// dropped row from where it was let go).
    private func end(_ row: ModelListPresentation.Row, startedAt start: CGPoint) {
        if start == cancelledStart {
            cancelledStart = nil
            return
        }
        guard draggedID == row.id, start == dragStart else { return }
        let move = drag?.move
        withAnimation(rowAnimation) {
            if let move, model.canEdit { actions.move(row.ref, move.place) }
            drag = nil
            draggedID = nil
        }
        dragStart = nil
        #if os(macOS)
        escape.stop()
        #endif
    }

    /// Esc, the list changing under the drag, the window or app going away: the row goes back to its place and nothing
    /// is saved. Answers whether a drag was running (the Esc watch lets the key through when none was).
    @discardableResult
    private func cancelDrag() -> Bool {
        #if os(macOS)
        escape.stop()
        #endif
        guard draggedID != nil else { return false }
        cancelledStart = dragStart
        dragStart = nil
        withAnimation(rowAnimation) {
            drag = nil
            draggedID = nil
        }
        return true
    }

    // MARK: Add Model

    /// "+ Add Model…" in accent, as the other cards' add rows ("Add Person…"; board S-Mac-Models). The plus sits in
    /// the rank badges' column, so the title starts where the models' names do.
    private var addMenu: some View {
        Menu {
            AddModelMenuItems(model: model, actions: actions)
        } label: {
            HStack(spacing: ModelListRow.spacing) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: ModelRankBadge.columnWidth)
                    .accessibilityHidden(true)
                Text(copy.addModel)
                    .modifier(SettingsListTitleFont())
                Spacer(minLength: 0)
            }
            .foregroundStyle(model.canEdit ? DS.Colour.accentText : DS.Colour.secondary)
            .padding(.horizontal, Self.inset)
            .frame(minHeight: SettingsListMetrics.minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canEdit)
        .accessibilityIdentifier(AX.Summaries.addModel)
    }
}

/// The card's surface: the redesign's plain list card (`surfaceCard`, as `ListCard` draws), with a hairline between
/// its blocks inset as the rows are. Not a `ListCard`, which insets its rows itself: these rows inset themselves, so a
/// lifted row's surface reaches the card's edge.
private struct ModelListSurface<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(subviews) { subview in
                    if subview.id != subviews.first?.id {
                        Rectangle().fill(DS.Colour.divider).frame(height: 1)
                            .padding(.horizontal, ModelListCard.inset)
                            .accessibilityHidden(true)
                    }
                    subview
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }
}

/// The surface under a row while it is dragged: the card's own fill on the ground, with a soft shadow, so it reads as
/// picked up above the others.
private struct LiftedRowSurface: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ZStack {
            shape.fill(DS.Colour.ground)
            shape.fill(DS.Colour.cardFill)
        }
        .overlay { shape.strokeBorder(DS.Colour.divider, lineWidth: 1) }
        .shadow(color: DS.Colour.shadow.opacity(0.18), radius: 10, y: 4)
        .padding(.horizontal, 4)
    }
}

#if os(macOS)
/// Esc while a row is dragged: AppKit delivers the key to a local monitor (the drag is no modal tracking loop). It is
/// installed only for a drag and swallows Esc only when `onEscape` says it cancelled one, so it does not also close
/// the Settings window; when no drag was running it lets the key through and removes itself.
@MainActor
private final class EscapeKeyWatch {
    private var monitor: Any?

    func start(_ onEscape: @escaping @MainActor () -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }   // kVK_Escape
            let cancelled = MainActor.assumeIsolated { onEscape() }
            if !cancelled { MainActor.assumeIsolated { self?.stop() } }
            return cancelled ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
#endif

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
        if !model.claude.isEmpty {
            Section(SummaryCopy.claudeSection) {
                ForEach(model.claude) { option in
                    switch option {
                    case .claude(let id, let title):
                        Button(title) { actions.addClaude?(id) }
                            .accessibilityIdentifier(AX.Summaries.addClaude(id))
                    case .claudeKey(let title):
                        Button(title) { actions.addClaudeKey?() }
                            .accessibilityIdentifier(AX.Summaries.addClaudeKey)
                    default:
                        EmptyView()
                    }
                }
            }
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
            case .claude(let id, _): actions.addClaude?(id)
            case .claudeKey: actions.addClaudeKey?()
            }
        }
        .accessibilityIdentifier(AX.Summaries.addModelOption(index))
    }
}

/// One row of the list, on the Mac's card and the iPhone's Models page: the rank badge, the model and its subtitle,
/// "Open {App}" while its server is not running, the dots menu, and on the Mac the grip while the list can be
/// reordered (the iPhone's `List` draws its own reorder handle). The same items are in the row's context menu.
struct ModelListRow: View {
    let row: ModelListPresentation.Row
    let actions: ModelListCard.Actions
    /// The grip (the Mac's card, while the list can be reordered).
    var showsGrip = false

    private let copy = SummaryCopy()

    /// Between the rank badge, the words and the row's controls.
    static let spacing: CGFloat = 10

    var body: some View {
        HStack(spacing: Self.spacing) {
            ModelRankBadge(rank: row.rank)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.model)
                    .font(DS.Typo.rowTitle)
                    .tracking(-0.2)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(row.subtitle)
                    .modifier(SettingsListSubtitleFont())
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // One element: "1. qwen3:14b, on MacBook Pro · Ready", its value the status. On the Mac a one-element row
            // needs the static text role to publish its value and frame (`summaries-ui-tests.md` F2).
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(row.title), \(row.subtitle)"))
            .accessibilityValue(row.status)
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
            dotsMenu
            if showsGrip {
                grip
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
                #if os(macOS)
                // The Mac row's last control ends on the card's inset, where the other cards' switches and pills end.
                .frame(minWidth: 24, minHeight: 24, alignment: showsGrip ? .center : .trailing)
                #else
                .frame(minWidth: 24, minHeight: 24)
                #endif
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(SummaryCopy.rowOptions(row.model))
        .accessibilityIdentifier(AX.Summaries.modelMenu(row.index))
    }

    /// The grip says the row can be dragged; the drag itself is the whole row's (`ModelListCard`). Hidden from
    /// VoiceOver, which moves rows with the row's actions.
    private var grip: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(DS.Colour.secondary)
            .frame(width: 20, height: 24, alignment: .trailing)
            .contentShape(Rectangle())
            #if os(macOS)
            .pointerStyle(.grabIdle)
            #endif
            .accessibilityHidden(true)
            .accessibilityIdentifier(AX.Summaries.modelGrip(row.index))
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

/// A row's place in the list as a small numbered badge: the first in ink, the strongest; the others quiet. Not read by
/// VoiceOver, which reads the place in the row's label ("1. qwen3:14b").
struct ModelRankBadge: View {
    let rank: Int

    #if os(macOS)
    private static let size: CGFloat = 20
    private static let font = Font.system(size: 11, weight: .semibold)
    #else
    @ScaledMetric(relativeTo: .footnote) private var scaledSize: CGFloat = 26
    private static let font = Font.footnote.weight(.semibold)
    #endif

    /// A one-digit badge's width at the standard text size: the column the rows' words start after.
    #if os(macOS)
    static let columnWidth: CGFloat = 20
    #else
    static let columnWidth: CGFloat = 26
    #endif

    var body: some View {
        let first = rank == 1
        Text(verbatim: "\(rank)")
            .font(Self.font)
            .monospacedDigit()
            .foregroundStyle(first ? DS.Colour.onInk : DS.Colour.secondary)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(minWidth: size, minHeight: size)
            .background(Capsule().fill(first ? DS.Colour.ink : DS.Colour.neutralFill))
            .fixedSize()
            .accessibilityHidden(true)
    }

    private var size: CGFloat {
        #if os(macOS)
        Self.size
        #else
        scaledSize
        #endif
    }
}
