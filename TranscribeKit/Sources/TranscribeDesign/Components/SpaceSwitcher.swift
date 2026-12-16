import CoreTransferable
import SwiftUI

/// The space switcher (redesign of 2026-12-16, `spaces.md` "The space switcher"; boards Main, A2-Mac, P-iPhone-People,
/// P-Mac-People): one row of names scrolling sideways, "All" first, then the spaces in order, then on Recordings a "+"
/// (label "New Space"). It is the screen's title: no large title sits above it.
///
/// - `.title` (default): iPhone 28 pt bold, tracking -0.3, 16 apart; Mac 19 pt bold, 14 apart. The selected name is ink
///   with a 3 pt ink underline 2 below it; the rest `chevron` grey (#5E6875, 5:1 on the ground). The "+" is a 34 pt
///   (Mac 25) `neutralFill` circle. When names run past the edge, the last fifth fades out (the row scrolls).
/// - `.compact`: 17 pt (Mac 14) semibold, for a bar that floats over content (`isFloating`, Liquid Glass: the one
///   floating use). Content screens keep the plain `.title` row.
///
/// Each name is a button with the Selected trait on the chosen one, at least 44 pt high on the iPhone. Touch and hold
/// (iPhone) or right-click (Mac) a space for `itemMenu`'s actions (Open Space, Rename…, Manage Spaces…, Delete
/// Space…). The app's `SpaceSwitcherView` feeds it, keeps the choice and passes the accessibility ids
/// (`AX.Spaces.switcherAll`, `switcherItem(slug)`, `switcherNew`).
public struct SpaceSwitcher: View {
    public struct Item: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public init(id: UUID, name: String) { self.id = id; self.name = name }
    }

    /// One action in a space's menu.
    public struct MenuItem: Identifiable {
        public var id: String { title }
        public var title: String
        public var systemImage: String?
        public var isDestructive: Bool
        public var action: () -> Void
        public init(_ title: String, systemImage: String? = nil, isDestructive: Bool = false,
                    action: @escaping () -> Void) {
            self.title = title; self.systemImage = systemImage; self.isDestructive = isDestructive; self.action = action
        }
    }

    /// What a space's name accepts when something is dropped on it (the Mac home: a recording row, filed into that
    /// space by hand). The name is highlighted while a drag is over it. All and "+" accept nothing.
    @MainActor public struct ItemDrop {
        let apply: @MainActor (Item, AnyView, @escaping (Bool) -> Void) -> AnyView

        /// - Parameter perform: the space dropped on and the dropped values; true when it took them.
        public init<T: Transferable>(for type: T.Type, perform: @escaping @MainActor (Item, [T]) -> Bool) {
            apply = { item, content, targeted in
                AnyView(content.dropDestination(for: T.self) { values, _ in
                    // Drops are delivered on the main thread.
                    MainActor.assumeIsolated { perform(item, values) }
                } isTargeted: { targeted($0) })
            }
        }
    }

    public typealias Size = SpaceSwitcherSize

    let items: [Item]
    let selection: UUID?
    let showsNewButton: Bool
    let onSelect: (UUID?) -> Void
    let onNew: () -> Void
    let allTitle: String
    let size: Size
    let isFloating: Bool
    let allID: String?
    let itemID: ((Item) -> String)?
    let newID: String?
    let itemMenu: ((Item) -> [MenuItem])?
    let itemDrop: ItemDrop?

    @State private var fadesTrailingEdge = false
    /// The space a drag is over, highlighted.
    @State private var dropTarget: UUID?
    private let a11y = DesignAccessibility()

    /// `selection` nil is All. `onSelect(nil)` chooses All.
    /// - Parameters:
    ///   - allTitle: the first name ("All").
    ///   - size: `.title` on screens; `.compact` in a floating bar.
    ///   - isFloating: draws the row in a Liquid Glass capsule, for a bar that floats over content.
    ///   - allID, itemID, newID: accessibility ids for All, each space and "+".
    ///   - itemMenu: the actions of a space's context menu; nil for none.
    ///   - itemDrop: what a space's name accepts when dropped on; nil for nothing.
    public init(items: [Item], selection: UUID?, showsNewButton: Bool = false, onSelect: @escaping (UUID?) -> Void,
                onNew: @escaping () -> Void = {}, allTitle: String = "All", size: Size = .title,
                isFloating: Bool = false, allID: String? = nil, itemID: ((Item) -> String)? = nil,
                newID: String? = nil, itemMenu: ((Item) -> [MenuItem])? = nil, itemDrop: ItemDrop? = nil) {
        self.items = items; self.selection = selection; self.showsNewButton = showsNewButton
        self.onSelect = onSelect; self.onNew = onNew; self.allTitle = allTitle; self.size = size
        self.isFloating = isFloating; self.allID = allID; self.itemID = itemID; self.newID = newID
        self.itemMenu = itemMenu; self.itemDrop = itemDrop
    }

    /// The scroll target of a selection: "all" for All, else the space's id.
    static func scrollKey(_ selection: UUID?) -> String { selection?.uuidString ?? "all" }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .center, spacing: size.spacing) {
                    name(allTitle, isSelected: selection == nil, id: allID) { onSelect(nil) }
                        .id(Self.scrollKey(nil))
                    ForEach(items) { item in
                        droppable(item, name(item.name, isSelected: selection == item.id, id: itemID?(item)) {
                            onSelect(item.id)
                        })
                        .modifier(SpaceMenu(entries: itemMenu?(item) ?? []))
                        .id(Self.scrollKey(item.id))
                    }
                    if showsNewButton {
                        newButton
                    }
                }
                .padding(.horizontal, isFloating ? 14 : 0)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.x + geometry.containerSize.width < geometry.contentSize.width - 1
            } action: { _, fades in
                fadesTrailingEdge = fades
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black, location: fadesTrailingEdge ? 0.8 : 1),
                                       .init(color: fadesTrailingEdge ? .clear : .black, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .onAppear { proxy.scrollTo(Self.scrollKey(selection), anchor: .center) }
            .onChange(of: selection) { _, new in
                withAnimation(a11y.reduceMotion ? nil : .snappy) { proxy.scrollTo(Self.scrollKey(new), anchor: .center) }
            }
        }
        .padding(.vertical, isFloating ? 4 : 0)
        .modifier(FloatingGlass(isFloating: isFloating))
    }

    private func name(_ title: String, isSelected: Bool, id: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .modifier(SwitcherFont(size: size))
                    .tracking(size == .title ? -0.3 : 0)
                    .foregroundStyle(isSelected ? DS.Colour.ink : DS.Colour.chevron)
                    .lineLimit(1)
                    .fixedSize()
                Rectangle()
                    .fill(isSelected ? DS.Colour.ink : Color.clear)
                    .frame(height: size.underline)
            }
            .frame(minHeight: DS.Space.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .modifier(OptionalAccessibilityID(id: id))
    }

    /// A space's name with `itemDrop` on it, in a 12 % accent fill while a drag is over it.
    @ViewBuilder private func droppable<Content: View>(_ item: Item, _ content: Content) -> some View {
        if let itemDrop {
            let id = item.id
            itemDrop.apply(item, AnyView(content), { over in
                if over { dropTarget = id } else if dropTarget == id { dropTarget = nil }
            })
            .background {
                if dropTarget == id {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(DS.Colour.accentFill)
                        .padding(.horizontal, -6)
                }
            }
        } else {
            content
        }
    }

    private var newButton: some View {
        Button(action: onNew) {
            Image(systemName: "plus")
                .font(.system(size: size.plusGlyph, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: size.plusDiameter, height: size.plusDiameter)
                .background { Circle().fill(DS.Colour.neutralFill) }
                .contentShape(Circle().inset(by: -max(0, (DS.Space.hit - size.plusDiameter) / 2)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New Space")
        .modifier(OptionalAccessibilityID(id: newID))
    }
}

/// `SpaceSwitcher.Size`.
public enum SpaceSwitcherSize: Sendable, Equatable {
    /// The screen's title row.
    case title
    /// A floating bar.
    case compact

    #if os(macOS)
    var fontSize: CGFloat { self == .title ? 19 : 14 }
    var spacing: CGFloat { self == .title ? 14 : 12 }
    var plusDiameter: CGFloat { self == .title ? 25 : 20 }
    var plusGlyph: CGFloat { self == .title ? 13 : 11 }
    #else
    var fontSize: CGFloat { self == .title ? 28 : 17 }
    var spacing: CGFloat { self == .title ? 16 : 14 }
    var plusDiameter: CGFloat { self == .title ? 34 : 28 }
    var plusGlyph: CGFloat { self == .title ? 18 : 14 }
    #endif
    var underline: CGFloat { self == .title ? 3 : 2 }
    var weight: Font.Weight { self == .title ? .bold : .semibold }
}

private struct SwitcherFont: ViewModifier {
    let size: SpaceSwitcherSize
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: size.fontSize, weight: size.weight))
        #else
        content.scaledFont(size: size.fontSize, weight: size.weight, relativeTo: size == .title ? .title : .headline)
        #endif
    }
}

/// A space's context menu, only when it has entries.
private struct SpaceMenu: ViewModifier {
    let entries: [SpaceSwitcher.MenuItem]

    func body(content: Content) -> some View {
        if entries.isEmpty {
            content
        } else {
            content.contextMenu {
                ForEach(entries) { entry in
                    Button(role: entry.isDestructive ? .destructive : nil, action: entry.action) {
                        if let image = entry.systemImage {
                            Label(entry.title, systemImage: image)
                        } else {
                            Text(entry.title)
                        }
                    }
                }
            }
        }
    }
}

private struct FloatingGlass: ViewModifier {
    let isFloating: Bool
    func body(content: Content) -> some View {
        if isFloating {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content
        }
    }
}

#Preview("Space switcher") {
    @Previewable @State var selection: UUID? = nil
    let items = ["Work", "Personal", "Footy club", "Renovation"].map { SpaceSwitcher.Item(id: UUID(), name: $0) }
    VStack(alignment: .leading, spacing: 24) {
        HStack(spacing: 8) {
            SpaceSwitcher(items: items, selection: selection, showsNewButton: true, onSelect: { selection = $0 },
                          itemMenu: { _ in [.init("Open Space") {}, .init("Delete Space…", isDestructive: true) {}] })
            GlassCircleButton(systemImage: "ellipsis", accessibilityLabel: "More") {}
        }
        SpaceSwitcher(items: items, selection: items.first?.id, onSelect: { _ in }, size: .compact, isFloating: true)
    }
    .padding(16)
    .screenBackground()
}
