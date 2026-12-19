import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Manage Spaces (redesign of 2026-12-16; board Spaces-Manage; `spaces.md` "Manage spaces"): the spaces in order (drag
/// a row's handle onto another row, or Move Up / Move Down from the row's menu or VoiceOver's actions), New Space…,
/// "No space" with its count (it selects No space in Recordings' switcher), and Sort Into Spaces…. Reached through
/// `Route.manageSpaces` on the iPhone (pushed); on the Mac it is shown in `ManageSpacesSheet` (480 wide, with Done),
/// where its title is the sheet's own header at the cards' left edge (`spacesPageTitle`). The rows, counts and new
/// orders come from `ManageSpacesModel`.
struct ManageSpacesView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.spacesInSheetStack) private var inSheet
    @Environment(\.closeSpacesSheet) private var closeSheet
    @Query private var folders: [Folder]
    @Query private var recordings: [Recording]
    @Query private var profiles: [VoiceProfile]

    /// A space's page opened inside the Mac sheet's own stack (the iPhone pushes `Route.space` instead).
    @State private var openSpace: UUID?
    @State private var showsNew = false
    @State private var showsSort = false
    /// The row a dragged handle is over (drawn with the accent fill).
    @State private var dropTarget: UUID?
    @State private var errorMessage: String?

    private var spaces: [SpaceItem] { Spaces.items(folders) }

    private var counts: ManageSpacesModel.Counts {
        ManageSpacesModel.counts(spaceIDs: Set(spaces.map(\.id)),
                                 recordingSpaceIDs: recordings.map(\.spaceID),
                                 voiceTagIDs: profiles.map { $0.tagIDs ?? [] })
    }

    var body: some View {
        let counts = self.counts
        let rows = ManageSpacesModel.rows(spaces, counts: counts.bySpace)
        let ids: [UUID] = rows.map(\.id)
        SpacesPage {
            if !rows.isEmpty {
                ListCard {
                    ForEach(rows) { row in
                        spaceRow(row, ids: ids)
                    }
                }
            }
            ListCard {
                SpacesActionRow(title: SpacesCopy.newSpaceButton, systemImage: "plus", id: AX.Spaces.manageNew) {
                    showsNew = true
                }
            }
            if !rows.isEmpty {
                ListFootnote(SpacesCopy.manageOrderNote(DevicePlatform.current), id: AX.Spaces.manageOrderNote)
            }
            SectionHeading(SpacesCopy.notInASpace, style: .list)
            ListCard {
                SpacesValueRow(title: SpacesCopy.noSpace, value: ManageSpacesModel.noSpaceLine(counts.noSpace),
                               id: AX.Spaces.manageNoSpace) {
                    showNoSpace()
                }
                // Sort Into Spaces (2026-12-18): files what is in no space, once the spaces are as the user wants.
                if !rows.isEmpty, counts.noSpace > 0 || hasPeopleInNoSpace {
                    SpacesActionRow(title: SpaceSortCopy.manageButton, systemImage: "wand.and.stars",
                                    id: AX.Spaces.manageSort) {
                        showsSort = true
                    }
                }
            }
            ListFootnote(SpacesCopy.manageNote)
        }
        .spacesPageTitle(SpacesCopy.manageTitle)
        .inlineNavigationTitle()
        .navigationDestination(item: $openSpace) { id in
            SpaceDetailView(spaceID: id)
                .environment(\.spacesPageIsPushed, true)
        }
        .sheet(isPresented: $showsNew) {
            NewSpaceSheet { _ in showsNew = false }
        }
        .sheet(isPresented: $showsSort) {
            SortIntoSpacesView()
        }
        .alert(SpacesCopy.couldntSave, isPresented: Binding(get: { errorMessage != nil },
                                                            set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Spaces.manage)
    }

    // MARK: Rows

    private func spaceRow(_ row: ManageSpacesModel.Row, ids: [UUID]) -> some View {
        // No gap: the handle's box is pulled 8 pt left (see `handle`), so its glyph starts where the "+" of New
        // Space… and "No space" start, and the names start where "New Space…" does (measured on the Mac: the glyph
        // was 8 pt right of the "+", the names 17.5 pt right of "New Space…").
        HStack(spacing: 0) {
            handle(row, ids: ids)
            Button { open(row.id) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name)
                            .modifier(SpacesRowTitleFont())
                            .foregroundStyle(DS.Colour.ink)
                            .lineLimit(2)
                        Text(row.line)
                            .modifier(SpacesRowLineFont())
                            .foregroundStyle(DS.Colour.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    SpacesChevron()
                }
                .padding(.vertical, 8)
                .frame(minHeight: SpacesMetrics.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.name)
            .accessibilityValue(row.line)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(AX.Spaces.manageRow(row.index))
        }
        .background {
            if dropTarget == row.id {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(DS.Colour.accentFill)
                    .padding(.horizontal, -6)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            dropTarget = nil
            guard let text = items.first, let dragged = ManageSpacesModel.draggedID(text, in: ids),
                  let next = ManageSpacesModel.dropping(dragged, onto: row.id, in: ids) else { return false }
            reorder(next)
            return true
        } isTargeted: { targeted in
            if targeted {
                dropTarget = row.id
            } else if dropTarget == row.id {
                dropTarget = nil
            }
        }
        .contextMenu {
            Button(SpacesCopy.moveUp, systemImage: "arrow.up") { move(row.id, by: -1, ids: ids) }
                .disabled(!row.canMoveUp)
            Button(SpacesCopy.moveDown, systemImage: "arrow.down") { move(row.id, by: 1, ids: ids) }
                .disabled(!row.canMoveDown)
        }
    }

    /// The drag handle at the row's leading edge (the board's two-line glyph in a 30 pt box, the box 8 pt into the
    /// row's inset so the glyph itself sits on it). It drags the space's id as text; VoiceOver gets Move Up and Move
    /// Down as actions instead.
    private func handle(_ row: ManageSpacesModel.Row, ids: [UUID]) -> some View {
        Image(systemName: "equal")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(DS.Colour.chevron)
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .padding(.leading, -8)
            .draggable(row.id.uuidString) {
                Text(row.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassCapsule()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SpacesCopy.dragToReorder(row.name))
            .accessibilityIdentifier(AX.Spaces.manageRowHandle(row.index))
            .accessibilityAction(named: SpacesCopy.moveUp) { move(row.id, by: -1, ids: ids) }
            .accessibilityAction(named: SpacesCopy.moveDown) { move(row.id, by: 1, ids: ids) }
    }

    // MARK: Actions

    /// Saved people (not "You") in no space: Sort Into Spaces can suggest spaces for them.
    private var hasPeopleInNoSpace: Bool {
        let ids = Set(spaces.map(\.id))
        return profiles.contains { p in !p.isMe && p.tagIDSet.isDisjoint(with: ids) }
    }

    /// "No space": Recordings shows the recordings in no space (the switcher's No space), where they can be dragged or
    /// moved into a space. The Mac sheet closes; the iPhone goes back to Recordings.
    private func showNoSpace() {
        env.settings.spaceSelection = .noSpace
        if inSheet, let closeSheet {
            closeSheet()
        } else {
            router.path = []
        }
    }

    private func open(_ id: UUID) {
        if inSheet {
            openSpace = id
        } else {
            router.path.append(.space(id))
        }
    }

    private func move(_ id: UUID, by offset: Int, ids: [UUID]) {
        guard let next = ManageSpacesModel.moving(id, by: offset, in: ids) else { return }
        reorder(next)
    }

    private func reorder(_ next: [UUID]) {
        do {
            try env.store.reorderSpaces(next)
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }
}
