import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac home's sidebar (2026-12-18, Liam: move the other buttons there too), the window's full height: the record
/// control, Recordings and People (⌘1, ⌘2), the spaces, and at the foot Settings and the privacy footer.
struct MacHomeSidebar: View {
    @Environment(\.openSettings) private var openSettings
    @State private var home = MacHomeState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MacHomeRecordControl()
                .padding(.bottom, 14)
            VStack(spacing: 2) {
                pane(.recordings, systemImage: "waveform", id: AX.MacHome.recordings, help: "Recordings (⌘1)")
                pane(.people, systemImage: "person.2", id: AX.MacHome.people, help: "People (⌘2)")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.MacHome.sections)
            MacSpacesSidebar()
                .padding(.top, 14)
                .frame(maxHeight: .infinity, alignment: .top)
            row("Settings", systemImage: "gearshape", isSelected: false) { openSettings() }
                .help("Settings (⌘,)")
                .accessibilityIdentifier(AX.MacHome.settings)
            MacHomeFooter()
                .padding(.top, 2)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func pane(_ pane: MacHomePane, systemImage: String, id: String, help: String) -> some View {
        row(pane.title, systemImage: systemImage, isSelected: home.pane == pane) { home.show(pane) }
            .help(help)
            .accessibilityIdentifier(id)
    }

    private func row(_ title: String, systemImage: String, isSelected: Bool,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(DS.Colour.ink)
                Spacer(minLength: 0)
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
        .accessibilityLabel(title)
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
