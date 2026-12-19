import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac home's sidebar (glass build of 2026-12-19, board Main), inside `GlassSidebar`: it only navigates. The
/// Library rows (`MacSidebarModel`: Recordings ⌘1, Shared with Me while someone shares with this account, People ⌘2),
/// the spaces (`MacSpacesSidebar`; hidden on day one), and pinned at the foot the Now area (`MacSidebarNowArea`) and
/// Settings. The record control left it for the top bar (`MacTopBar`).
struct MacHomeSidebar: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(\.openSettings) private var openSettings
    @Query private var recordings: [Recording]
    @Query private var folders: [Folder]
    @State private var home = MacHomeState.shared

    var body: some View {
        let sections = env.sharedWithMe?.sections() ?? []
        let model = MacSidebarModel.make(pane: home.pane, whoseIsShared: home.query.whose == .sharedWithMe,
                                         recordings: recordings.count,
                                         sharedCopies: sections.reduce(0) { $0 + $1.items.count },
                                         hasSenders: env.sharedWithMe?.hasSenders ?? false,
                                         spaces: folders.count { $0.isSpace })
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                // After the click has ended: the sidebar goes with this button in it, and a button removed inside its own
                // click left SwiftUI holding that click, so the next one (Show Sidebar) did nothing (2026-12-19).
                Button { Task { env.settings.macSidebarHidden = true } } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(width: 28, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Hide Sidebar")
                .accessibilityLabel("Hide Sidebar")
                .accessibilityIdentifier(AX.MacShell.sidebarToggle)
            }
            // On the window's three buttons' line (`GlassWindowChrome`): its middle is the top bar's, 26 pt down.
            .frame(height: 24)
            // The glyph ends where the rows' counts and the Settings key cap end (10 pt in from the rows' edge).
            .padding(.trailing, 4)
            // "Library" on the line of the list column's first heading ("Today": `MacTimelineColumn.heading`).
            .padding(.bottom, 18)
            InspectorSectionHeading(MacSidebarModel.libraryHeading)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            VStack(spacing: 2) {
                ForEach(model.library) { row in libraryRow(row) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.MacHome.sections)
            // A stack, not a `Group`: with no spaces a group is nothing, and the Now area rose to the rows above.
            VStack(spacing: 0) {
                if model.showsSpaces {
                    // Its heading (Manage Spaces… on its ⋯) and its last row, New Space, are the kit's `SpaceSidebar`'s.
                    MacSpacesSidebar()
                        .padding(.top, 12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            MacSidebarNowArea()
                .padding(.bottom, 6)
            row("Settings", systemImage: "gearshape", count: nil, keys: "⌘,", isSelected: false) { openSettings() }
                .help("Settings (⌘,)")
                .accessibilityIdentifier(AX.MacHome.settings)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacShell.sidebar)
    }

    @ViewBuilder private func libraryRow(_ item: MacSidebarModel.Row) -> some View {
        switch item.item {
        case .recordings:
            row(item.title, systemImage: item.systemImage, count: item.count, keys: nil, isSelected: item.isSelected) {
                home.show(.recordings)
                // Back from Shared with Me to everything.
                if home.query.whose == .sharedWithMe { home.query.add(.whose(.all)) }
            }
            .help("Recordings (⌘1)")
            .accessibilityIdentifier(AX.MacHome.recordings)
        case .sharedWithMe:
            row(item.title, systemImage: item.systemImage, count: item.count, keys: nil, isSelected: item.isSelected) {
                MacRootView.showShared(copyKey: nil, ownerKey: nil, selection: selection, env: env)
            }
            .help("Recordings other people share with you")
            .accessibilityIdentifier(AX.MacShell.sharedWithMe)
        case .people:
            row(item.title, systemImage: item.systemImage, count: item.count, keys: nil, isSelected: item.isSelected) {
                home.show(.people)
            }
            .help("People (⌘2)")
            .accessibilityIdentifier(AX.MacHome.people)
        }
    }

    private func row(_ title: String, systemImage: String, count: Int?, keys: String?, isSelected: Bool,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? DS.Colour.accentText : DS.Colour.secondary)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? DS.Colour.accentText : DS.Colour.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(DS.Colour.secondary)
                }
                if let keys {
                    KeyCap(keys)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.accentFill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(count.map { "\($0)" } ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The sidebar's spaces, for Recordings and People alike (2026-12-18; `spaces.md` "Space
/// options"). `SpaceSwitcherView` keeps the choice and the space options; this counts each row's recordings and files a
/// recording dropped on a space there by hand. On People the rows show no counts and there is no "No space" (People
/// reads it as All).
struct MacSpacesSidebar: View {
    @Environment(AppEnvironment.self) private var env
    @Query private var recordings: [Recording]
    @Query private var folders: [Folder]
    @State private var home = MacHomeState.shared
    @State private var errorText: String?

    var body: some View {
        let known = Set(folders.lazy.filter { $0.isSpace }.map(\.id))
        SpaceSwitcherView(showsNewButton: true, onNew: { home.newSpaceRequested = true },
                          onEdit: { home.manageSpacesRequested = true },
                          hasRecordingInNoSpace: home.pane == .recordings
                              && Spaces.anyInNoSpace(recordings.lazy.map(\.spaceID), known: known),
                          itemDrop: SpaceSwitcher.ItemDrop(for: RecordingDragItem.self) { space, dropped in
                              file(dropped.map(\.id), into: space.id)
                          },
                          sidebarCounts: counts(known: known))
            .alert(SpacesCopy.couldntSave, isPresented: Binding(get: { errorText != nil },
                                                                set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText ?? "")
            }
    }

    private func counts(known: Set<UUID>) -> SpaceSwitcherView.SidebarCounts {
        guard home.pane == .recordings else { return .init() }
        var bySpace = Dictionary(uniqueKeysWithValues: known.map { ($0, 0) })
        var none = 0
        for r in recordings {
            if let id = r.spaceID, known.contains(id) { bySpace[id, default: 0] += 1 } else { none += 1 }
        }
        // All also lists copies shared with the user, which these counts leave out, so All shows none.
        return .init(bySpace: bySpace, none: none)
    }

    /// Filed by hand (`moveRecording`), as Move to Space ▸, each once; ids no longer in the library are passed over.
    private func file(_ ids: [UUID], into spaceID: UUID) -> Bool {
        let filed = MacHomeModel.dropped(ids, known: Set(recordings.map(\.id)))
        do {
            for id in filed { try env.store.moveRecording(id, toSpace: spaceID) }
        } catch {
            errorText = LibraryErrors.message(for: error)
        }
        return !filed.isEmpty
    }
}
