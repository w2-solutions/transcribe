import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The space switcher as Recordings, People and Search use it (redesign of 2026-12-16; boards Main, A2-Mac,
/// P-iPhone-People; `spaces.md` "Space switcher"): All, then the spaces in order, then (Recordings only) "+". The
/// choice is kept in `AppSettings.selectedSpaceID` (per device, nil is All), one choice for every screen; a choice whose
/// space has gone (deleted here or on another device) falls back to All.
///
/// "+" opens New Space (`NewSpaceSheet`, tranche 2.9) and selects the space it makes, unless the caller passes its own
/// `onNew`. Touch and hold a space (iPhone) or right-click it (Mac): Open Space (`Route.space`), Manage Spaces…
/// (`Route.manageSpaces`). On the Mac the switcher is the kit's `.compact` size and is hidden while there is no space
/// (New Space… is in the ⋯ menu and the File menu there).
struct SpaceSwitcherView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Query private var folders: [Folder]
    @State private var isShowingNewSpace = false

    private let showsNewButton: Bool
    private let onNew: (() -> Void)?
    private let itemDrop: SpaceSwitcher.ItemDrop?

    /// - Parameters:
    ///   - showsNewButton: the trailing "+" (Recordings only).
    ///   - onNew: what "+" does; nil (the default) opens New Space here and selects the space it makes.
    ///   - itemDrop: what a space's name accepts when dropped on (the Mac home: a recording row, filed there by hand).
    init(showsNewButton: Bool = false, onNew: (() -> Void)? = nil, itemDrop: SpaceSwitcher.ItemDrop? = nil) {
        self.showsNewButton = showsNewButton
        self.onNew = onNew
        self.itemDrop = itemDrop
    }

    var body: some View {
        let spaces = Spaces.items(folders)
        content(spaces)
            .onChange(of: spaces.map(\.id), initial: true) { _, _ in
                // A selected space deleted here or by sync: back to All.
                if let fallback = HomeScreen.fallbackSelection(env.settings.selectedSpaceID, spaces: spaces) {
                    env.settings.selectedSpaceID = fallback
                }
            }
            .sheet(isPresented: $isShowingNewSpace) {
                NewSpaceSheet { id in
                    isShowingNewSpace = false
                    if let id { env.settings.selectedSpaceID = id }
                }
            }
    }

    @ViewBuilder private func content(_ spaces: [SpaceItem]) -> some View {
        #if os(macOS)
        if !spaces.isEmpty { switcher(spaces, size: .compact) }
        #else
        switcher(spaces, size: .title)
        #endif
    }

    private func switcher(_ spaces: [SpaceItem], size: SpaceSwitcher.Size) -> some View {
        SpaceSwitcher(items: spaces.map { SpaceSwitcher.Item(id: $0.id, name: $0.name) },
                      selection: Spaces.validSelection(env.settings.selectedSpaceID, in: spaces),
                      showsNewButton: showsNewButton,
                      onSelect: { env.settings.selectedSpaceID = $0 },
                      onNew: { newSpace() },
                      size: size,
                      allID: AX.Spaces.switcherAll,
                      itemID: { AX.Spaces.switcherItem(AX.slug($0.name)) },
                      newID: AX.Spaces.switcherNew,
                      itemMenu: { item in menu(for: item) },
                      itemDrop: itemDrop)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Spaces.switcher)
    }

    /// Touch and hold a space: Open Space, Manage Spaces… (Rename and Delete are on the space's page).
    private func menu(for item: SpaceSwitcher.Item) -> [SpaceSwitcher.MenuItem] {
        let id = item.id
        return [
            SpaceSwitcher.MenuItem(SpaceSwitcherCopy.openSpace, systemImage: "square.stack") {
                router.path.append(.space(id))
            },
            SpaceSwitcher.MenuItem(SpaceSwitcherCopy.manageSpaces, systemImage: "slider.horizontal.3") {
                router.path.append(.manageSpaces)
            },
        ]
    }

    private func newSpace() {
        if let onNew { onNew() } else { isShowingNewSpace = true }
    }
}

/// The switcher's menu wording (`spaces.md` "Space switcher").
enum SpaceSwitcherCopy {
    static let openSpace = "Open Space"
    static let manageSpaces = "Manage Spaces…"
}
