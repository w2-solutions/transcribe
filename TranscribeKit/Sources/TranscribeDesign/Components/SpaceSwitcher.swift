import SwiftUI

/// The space switcher (redesign of 2026-12-16, `spaces.md` "The space switcher"; boards Main, A2-Mac, P-iPhone-People,
/// P-Mac-People): one row of names scrolling sideways, "All" first, then the spaces in order, then on Recordings a "+"
/// (label "New Space"). The selected name is ink and bold; the rest secondary.
///
/// SKELETON (workstream 0.3): plain buttons; tranche 1.10 draws it as the boards do. The app's `SpaceSwitcherView`
/// feeds it and sets the accessibility ids.
public struct SpaceSwitcher: View {
    public struct Item: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public init(id: UUID, name: String) { self.id = id; self.name = name }
    }

    let items: [Item]
    let selection: UUID?
    let showsNewButton: Bool
    let onSelect: (UUID?) -> Void
    let onNew: () -> Void

    /// `selection` nil is All. `onSelect(nil)` chooses All.
    public init(items: [Item], selection: UUID?, showsNewButton: Bool = false, onSelect: @escaping (UUID?) -> Void,
                onNew: @escaping () -> Void = {}) {
        self.items = items; self.selection = selection; self.showsNewButton = showsNewButton
        self.onSelect = onSelect; self.onNew = onNew
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                Button("All") { onSelect(nil) }
                    .fontWeight(selection == nil ? .bold : .regular)
                ForEach(items) { item in
                    Button(item.name) { onSelect(item.id) }
                        .fontWeight(selection == item.id ? .bold : .regular)
                }
                if showsNewButton {
                    Button(action: onNew) { Image(systemName: "plus") }
                        .accessibilityLabel("New Space")
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.Colour.ink)
        }
    }
}
