import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The space switcher as Recordings, People and Search use it (redesign of 2026-12-16; boards Main, A2-Mac,
/// P-iPhone-People; `spaces.md` "Space switcher"): All, then the spaces in order, then on Recordings "No space" (while
/// some recording is in none), "+" and Edit. The choice is kept in `AppSettings.spaceSelection` (per device), one
/// choice for every screen; People and Search read No space as All. A choice whose space has gone (deleted here or on
/// another device) falls back to All.
///
/// The row owns the space options (space options of 2026-12-18, Liam): "+" opens New Space and selects the space it
/// makes and stays in view at the end of the row, Edit opens Manage Spaces, and the chosen space's chevron (or touch and
/// hold, or right-click, on any space) has Space Settings…, Rename…, Manage Spaces… and Delete Space….
/// On the Mac the switcher is the kit's `.compact` size; with no spaces it shows only where it has "+" (Recordings).
struct SpaceSwitcherView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Query private var folders: [Folder]
    @State private var isShowingNewSpace = false
    @State private var renaming: SpaceItem?
    @State private var deleting: SpaceItem?
    @State private var deleteText = ""
    @State private var errorMessage: String?

    private let showsNewButton: Bool
    private let onNew: (() -> Void)?
    private let onEdit: (() -> Void)?
    private let hasRecordingInNoSpace: Bool
    private let itemDrop: SpaceSwitcher.ItemDrop?
    private let sidebarCounts: SidebarCounts?

    /// The recordings in each space and in none, for the Mac's sidebar; empty shows no numbers.
    struct SidebarCounts {
        var bySpace: [UUID: Int] = [:]
        var none: Int?
    }

    /// - Parameters:
    ///   - showsNewButton: Recordings' row: "+", Edit, and "No space" when `hasRecordingInNoSpace`.
    ///   - onNew: what "+" does; nil (the default) opens New Space here and selects the space it makes.
    ///   - onEdit: what Edit does; nil (the default) pushes Manage Spaces (`Route.manageSpaces`).
    ///   - hasRecordingInNoSpace: some recording is in no space (`Spaces.anyInNoSpace`), so "No space" shows.
    ///   - itemDrop: what a space's name accepts when dropped on (the Mac home: a recording row, filed there by hand).
    ///   - sidebarCounts: draws the Mac's list down the side (`SpaceSidebar`) instead of the row; nil for the row.
    init(showsNewButton: Bool = false, onNew: (() -> Void)? = nil, onEdit: (() -> Void)? = nil,
         hasRecordingInNoSpace: Bool = false, itemDrop: SpaceSwitcher.ItemDrop? = nil,
         sidebarCounts: SidebarCounts? = nil) {
        self.showsNewButton = showsNewButton
        self.onNew = onNew
        self.onEdit = onEdit
        self.hasRecordingInNoSpace = hasRecordingInNoSpace
        self.itemDrop = itemDrop
        self.sidebarCounts = sidebarCounts
    }

    var body: some View {
        let spaces = Spaces.items(folders)
        content(spaces)
            .onChange(of: spaces.map(\.id), initial: true) { _, _ in
                // A selected space deleted here or by sync, or No space with no space left: back to All.
                if let fallback = HomeScreen.fallbackSelection(env.settings.spaceSelection, spaces: spaces) {
                    env.settings.spaceSelection = fallback
                }
            }
            .sheet(isPresented: $isShowingNewSpace) {
                NewSpaceSheet { id in
                    isShowingNewSpace = false
                    if let id { env.settings.selectedSpaceID = id }
                }
            }
            .sheet(item: $renaming) { space in
                RenameSpaceSheet(spaceID: space.id, currentName: space.name) { renaming = nil }
            }
            .alert(SpacesCopy.deleteTitle(deleting?.name ?? ""),
                   isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button(SpacesCopy.deleteConfirm, role: .destructive) { delete() }
                    .accessibilityIdentifier(AX.Spaces.switcherDeleteConfirm)
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text(deleteText)
            }
            .alert(SpacesCopy.couldntSave, isPresented: Binding(get: { errorMessage != nil },
                                                                set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    @ViewBuilder private func content(_ spaces: [SpaceItem]) -> some View {
        #if os(macOS)
        // People has no "+": with no space its row would hold only All.
        if !spaces.isEmpty || showsNewButton { switcher(spaces, size: .compact) }
        #else
        switcher(spaces, size: .title)
        #endif
    }

    private func switcher(_ spaces: [SpaceItem], size: SpaceSwitcher.Size) -> some View {
        let selection = Spaces.validSelection(env.settings.spaceSelection, in: spaces)
        let offersNoSpace = showsNewButton && Spaces.offersNoSpace(spaceCount: spaces.count,
                                                                    hasRecordingInNoSpace: hasRecordingInNoSpace,
                                                                    isSelected: selection == .noSpace)
        var noSpace: SpaceSwitcher.NoSpace?
        if offersNoSpace {
            noSpace = SpaceSwitcher.NoSpace(title: SpacesCopy.noSpace, isSelected: selection == .noSpace,
                                            id: AX.Spaces.switcherNoSpace,
                                            onSelect: { env.settings.spaceSelection = .noSpace })
        }
        var edit: SpaceSwitcher.Edit?
        if showsNewButton, !spaces.isEmpty {
            edit = SpaceSwitcher.Edit(id: AX.Spaces.switcherEdit, action: { self.edit() })
        }
        #if os(macOS)
        if let counts = sidebarCounts {
            return AnyView(
                SpaceSidebar(items: spaces.map { SpaceSwitcher.Item(id: $0.id, name: $0.name) },
                             selection: selection.spaceID, counts: counts.bySpace,
                             onSelect: { env.settings.selectedSpaceID = $0 }, onNew: { newSpace() },
                             allID: AX.Spaces.switcherAll, itemID: { AX.Spaces.switcherItem(AX.slug($0.name)) },
                             newID: AX.Spaces.switcherNew, itemMenu: { menu(for: $0, spaces: spaces) },
                             itemDrop: itemDrop, noSpace: noSpace, noSpaceCount: counts.none, edit: edit)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(AX.Spaces.switcher))
        }
        #endif
        return AnyView(SpaceSwitcher(items: spaces.map { SpaceSwitcher.Item(id: $0.id, name: $0.name) },
                             // People and Search read No space as All.
                             selection: selection.spaceID,
                             showsNewButton: showsNewButton,
                             onSelect: { env.settings.selectedSpaceID = $0 },
                             onNew: { newSpace() },
                             size: size,
                             allID: AX.Spaces.switcherAll,
                             itemID: { AX.Spaces.switcherItem(AX.slug($0.name)) },
                             newID: AX.Spaces.switcherNew,
                             itemMenu: { item in menu(for: item, spaces: spaces) },
                             itemDrop: itemDrop,
                             noSpace: noSpace,
                             edit: edit)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Spaces.switcher))
    }

    /// The chosen space's chevron, or touch and hold or right-click any space: Space Settings…, Rename…, Manage Spaces…, Delete Space….
    private func menu(for item: SpaceSwitcher.Item, spaces: [SpaceItem]) -> [SpaceSwitcher.MenuItem] {
        let id = item.id
        let space = spaces.first { $0.id == id } ?? SpaceItem(id: id, name: item.name)
        return [
            SpaceSwitcher.MenuItem(SpaceSwitcherCopy.settings, systemImage: "gearshape") {
                router.path.append(.space(id))
            },
            SpaceSwitcher.MenuItem(SpacesCopy.renameButton, systemImage: "pencil") {
                renaming = space
            },
            SpaceSwitcher.MenuItem(SpaceSwitcherCopy.manageSpaces, systemImage: "slider.horizontal.3") {
                edit()
            },
            SpaceSwitcher.MenuItem(SpacesCopy.deleteButton, systemImage: "trash", isDestructive: true) {
                askDelete(space)
            },
        ]
    }

    private func newSpace() {
        if let onNew { onNew() } else { isShowingNewSpace = true }
    }

    private func edit() {
        if let onEdit { onEdit() } else { router.path.append(.manageSpaces) }
    }

    private func askDelete(_ space: SpaceItem) {
        // Read now, as the space's page does: how many recordings it holds and who stops seeing what it shares.
        let count = (try? env.store.spaceCounts())?[space.id]?.recordings ?? 0
        let names = env.sync?.sharing?.freshIndex()?.tagBadges()[space.id]?.map(\.name) ?? []
        deleteText = SpaceDetailModel.deleteMessage(recordings: count, sharedWith: names)
        deleting = space
    }

    private func delete() {
        guard let space = deleting else { return }
        deleting = nil
        do {
            try env.store.deleteSpace(id: space.id)
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }
}

/// The switcher's menu wording (`spaces.md` "Space switcher").
enum SpaceSwitcherCopy {
    static let settings = "Space Settings…"
    static let manageSpaces = "Manage Spaces…"
}
