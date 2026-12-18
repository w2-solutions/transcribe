#if os(macOS)
import SwiftUI

/// The Mac's spaces, as a list down the window's left side (2026-12-18, Liam: "relocate spaces to a better location";
/// `spaces.md` "Space options"): the heading "Spaces", All, every space with its full name, "No space", then "New Space"
/// and "Edit Spaces" in words. It replaces the sideways `SpaceSwitcher` on the Mac, where names ran past the edge.
///
/// A row chooses its space. The chosen row, and any row under the pointer, shows a ⋯ menu (`itemMenu`) in place of its
/// recording count; right-click opens the same menu. A space's row accepts `itemDrop`.
public struct SpaceSidebar: View {
    let items: [SpaceSwitcher.Item]
    let selection: UUID?
    let counts: [UUID: Int]
    let onSelect: (UUID?) -> Void
    let onNew: () -> Void
    let allID: String?
    let itemID: ((SpaceSwitcher.Item) -> String)?
    let newID: String?
    let itemMenu: (SpaceSwitcher.Item) -> [SpaceSwitcher.MenuItem]
    let itemDrop: SpaceSwitcher.ItemDrop?
    let noSpace: SpaceSwitcher.NoSpace?
    let noSpaceCount: Int?
    let edit: SpaceSwitcher.Edit?

    @State private var hovered: String?
    @State private var dropTarget: UUID?

    /// - Parameters:
    ///   - counts, noSpaceCount: recordings per row; none shown where there is no number.
    ///   - noSpace, edit: nil hides the row.
    public init(items: [SpaceSwitcher.Item], selection: UUID?, counts: [UUID: Int] = [:],
                onSelect: @escaping (UUID?) -> Void, onNew: @escaping () -> Void, allID: String? = nil,
                itemID: ((SpaceSwitcher.Item) -> String)? = nil, newID: String? = nil,
                itemMenu: @escaping (SpaceSwitcher.Item) -> [SpaceSwitcher.MenuItem],
                itemDrop: SpaceSwitcher.ItemDrop? = nil, noSpace: SpaceSwitcher.NoSpace? = nil,
                noSpaceCount: Int? = nil, edit: SpaceSwitcher.Edit? = nil) {
        self.items = items; self.selection = selection; self.counts = counts
        self.onSelect = onSelect; self.onNew = onNew; self.allID = allID; self.itemID = itemID; self.newID = newID
        self.itemMenu = itemMenu; self.itemDrop = itemDrop; self.noSpace = noSpace; self.noSpaceCount = noSpaceCount
        self.edit = edit
    }

    private var noSpaceSelected: Bool { noSpace?.isSelected ?? false }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Spaces")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row("All", key: "all", count: nil, isSelected: selection == nil && !noSpaceSelected,
                        id: allID) { onSelect(nil) }
                    ForEach(items) { item in droppable(item, spaceRow(item)) }
                    if let noSpace {
                        row(noSpace.title, key: "none", count: noSpaceCount, isSelected: noSpace.isSelected,
                            id: noSpace.id, action: noSpace.onSelect)
                    }
                    command("New Space", systemImage: "plus", colour: DS.Colour.accent, id: newID, action: onNew)
                        .padding(.top, 6)
                    if let edit {
                        command("Edit Spaces", systemImage: "slider.horizontal.3", colour: DS.Colour.secondary,
                                id: edit.id, action: edit.action)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func spaceRow(_ item: SpaceSwitcher.Item) -> some View {
        let key = item.id.uuidString
        let entries = itemMenu(item)
        let showsMenu = (hovered == key || selection == item.id) && !entries.isEmpty
        return row(item.name, key: key, count: showsMenu ? nil : counts[item.id], isSelected: selection == item.id,
                   id: itemID?(item)) { onSelect(item.id) }
            .overlay(alignment: .trailing) {
                if !entries.isEmpty {
                    Menu {
                        SpaceMenuItems(entries: entries)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DS.Colour.secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .tint(DS.Colour.ink)
                    .help("Options for \(item.name)")
                    .accessibilityLabel("Options for \(item.name)")
                    .opacity(showsMenu ? 1 : 0)
                    .padding(.trailing, 3)
                }
            }
            .onHover { over in
                if over { hovered = key } else if hovered == key { hovered = nil }
            }
            .contextMenu { SpaceMenuItems(entries: entries) }
    }

    private func row(_ title: String, key: String, count: Int?, isSelected: Bool, id: String?,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 20)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colour.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.neutralFill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(count.map { $0 == 1 ? "1 recording" : "\($0) recordings" } ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .modifier(OptionalAccessibilityID(id: id))
    }

    private func command(_ title: String, systemImage: String, colour: Color, id: String?,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(colour)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .modifier(OptionalAccessibilityID(id: id))
    }

    @ViewBuilder private func droppable<Content: View>(_ item: SpaceSwitcher.Item, _ content: Content) -> some View {
        if let itemDrop {
            let id = item.id
            itemDrop.apply(item, AnyView(content), { over in
                if over { dropTarget = id } else if dropTarget == id { dropTarget = nil }
            })
            .background {
                if dropTarget == id {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.accentFill)
                }
            }
        } else {
            content
        }
    }
}
#endif
