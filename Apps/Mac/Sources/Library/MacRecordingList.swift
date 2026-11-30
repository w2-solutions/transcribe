import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UniformTypeIdentifiers

/// The middle column for a library item (redesign §3.4): a header line (the selection's name, the count and the group
/// toggle), a flat search field, the setup row, then the shared `RecordingRow`s filtered by the sidebar item and the
/// search, flat and newest first or grouped by tag, with the shared context menu, ⌫ to delete and audio files dropped
/// in to import.
///
/// A focusable scroll view rather than `List(selection:)`: the rows draw their own selected fill, and AppKit's grey
/// row highlight would sit behind them. The arrow keys move the selection.
struct MacRecordingList: View {
    let onRecord: () -> Void
    let onImport: ([URL]) -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacSelection.self) private var selection
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var tagModels: [Tag]

    @State private var searchText = ""
    @State private var pendingDelete: UUID?
    @State private var renaming: Renaming?
    @State private var errorText: String?
    @State private var isDropTargeted = false
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Mac wording, sync-aware ("Delete from all your devices?" while sync is on).
    private var macCopy: DeviceCopy { DeviceCopy(platform: .mac, syncOn: env.copy.syncOn, cloudCopyKept: env.copy.cloudCopyKept) }
    /// The list holds keyboard focus after a click on a row, so ⌫ and the arrow keys act on the selection.
    @FocusState private var listFocused: Bool

    private struct Renaming: Identifiable { let id: UUID; var title: String }

    /// One displayed row: grouped view shows a recording once under each of its tags.
    private struct DisplayRow: Identifiable {
        let id: String
        let recording: Recording
        let index: Int
    }

    private struct DisplaySection: Identifiable {
        let id: String
        let tag: Tag?
        let count: Int
        let rows: [DisplayRow]
    }

    private var query: LibraryQuery {
        LibraryQuery(filter: selection.sidebar.libraryFilter ?? .all, searchText: searchText)
    }

    private var tags: [Tag] { tagModels.sorted(by: Folder.displayOrder) }

    /// Grouping applies under All Recordings and Favourites, never inside a tag (redesign §0).
    private var isGrouped: Bool { env.settings.libraryGroupByTag && selection.sidebar.tagID == nil && !tagModels.isEmpty }

    var body: some View {
        let tagsByID = Dictionary(tagModels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let visible = query.apply(to: recordings, tags: tagModels)
        let sections = displaySections(visible)
        let order = uniqueOrder(sections)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(count: visible.count)
                    searchField
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 8)
                    if let audio = env.sync?.audio, audio.introPending {
                        AudioIntroCard(audio: audio)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)
                    }
                    if recordings.isEmpty {
                        emptyLibrary
                    } else {
                        if env.isLaunched, ModelsCard.isShown(env.models) {
                            ModelsCard(style: .compactRow, waitingCount: ModelsCard.waitingCount(recordings))
                                .padding(.horizontal, 8)
                                .padding(.bottom, 4)
                                .transition(.opacity)
                        }
                        if visible.isEmpty {
                            noResults
                        } else {
                            rows(sections, tagsByID: tagsByID, firstRows: firstRows(sections))
                        }
                    }
                }
                .padding(.bottom, 16)
                .animation(reduceMotion ? nil : .snappy, value: ModelsCard.isShown(env.models))
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onMoveCommand { direction in move(direction, in: order, proxy: proxy) }
            // Tags… (⌘T): the picker hangs off the recording's row, so the row must be on screen. A recording the
            // sidebar item or the search hides brings back All Recordings first.
            .onChange(of: selection.tagPickerRequest) { _, id in
                guard let id else { return }
                if !order.contains(where: { $0.id == id }) {
                    searchText = ""
                    selection.sidebar = .all
                }
                Task { @MainActor in
                    await Task.yield()
                    let current = displaySections(query.apply(to: recordings, tags: tagModels))
                    withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(rowID(current, id)) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Mac.recordingList)
        .screenBackground()
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DS.Colour.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let audio = urls.filter(Self.isAudio)
            guard !audio.isEmpty else { return false }
            onImport(audio)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .onDeleteCommand {
            if let id = selection.recording, recordings.first(where: { $0.id == id })?.stage != .capturing {
                pendingDelete = id
            }
        }
        .confirmationDialog(macCopy.deleteRecordingTitle,
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let id = pendingDelete { delete(id) } }
                .accessibilityIdentifier(AX.Library.deleteConfirm)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(macCopy.deleteRecordingMessage)
        }
        .alert("Rename recording", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: Binding(get: { renaming?.title ?? "" }, set: { renaming?.title = $0 }))
                .accessibilityIdentifier(AX.Transcript.Menu.renameField)
            Button("Save") { saveRename() }
                .accessibilityIdentifier(AX.Transcript.Menu.renameSave)
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Leave it empty to show the date.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .onChange(of: recordings.map(\.id)) { _, ids in
            if let id = selection.recording, !ids.contains(id) { selection.recording = nil }
            // Deleted by sync while its Rename or Delete prompt or tag picker is open: close it.
            if let id = pendingDelete, !ids.contains(id) { pendingDelete = nil }
            if let id = renaming?.id, !ids.contains(id) { renaming = nil }
            if let id = selection.tagPickerRequest, !ids.contains(id) { selection.tagPickerRequest = nil }
        }
        .onChange(of: selection.searchFocusRequest) { _, _ in searchFocused = true }
        .onChange(of: selection.sidebar) { _, _ in searchText = "" }
    }

    // MARK: Header

    private var title: String {
        switch selection.sidebar {
        case .all, .voices: "All Recordings"
        case .favourites: "Favourites"
        case .tag(let id): tagModels.first { $0.id == id }?.name ?? "All Recordings"
        }
    }

    /// "All Recordings" · "3 recordings", then the group toggle while a tag exists and no tag is selected.
    private func header(count: Int) -> some View {
        @Bindable var settings = env.settings
        return HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            Text(count == 1 ? "1 recording" : "\(count) recordings")
                .font(DS.Typo.listMeta)
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if !tagModels.isEmpty, selection.sidebar.tagID == nil {
                IconToggleButton(systemImage: "rectangle.stack", label: "Group by tag",
                                 isOn: $settings.libraryGroupByTag, diameter: 24)
                    .help("Group by tag (⌃⌘G)")
                    .accessibilityIdentifier(AX.Library.groupToggle)
            }
        }
        .frame(minHeight: 24)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Mac.listHeader)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField("Search recordings and tags", text: $searchText)
                .textFieldStyle(.plain)
                .font(DS.Typo.listBody)
                .focused($searchFocused)
                .accessibilityLabel("Search recordings")
                .accessibilityIdentifier(AX.Mac.recordingSearch)
            if !searchText.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") { searchText = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.tertiary)
                    .accessibilityIdentifier(AX.Mac.recordingSearchClear)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.neutralFill))
    }

    // MARK: Empty and no match

    /// No recordings at all: the full setup card while setup runs or failed, then the two lines (redesign §2.1.7).
    private var emptyLibrary: some View {
        VStack(spacing: 16) {
            if env.isLaunched, ModelsCard.isShown(env.models) {
                ModelsCard(style: .full)
            }
            centredMessage("No recordings yet", DeviceCopy(platform: .mac).libraryEmptyHint, id: AX.Library.emptyState)
        }
        .padding(.horizontal, 16)
        .padding(.top, 40)
    }

    private var noResults: some View {
        centredMessage("Nothing here", noResultsText, id: AX.Library.noResults)
            .padding(.horizontal, 16)
            .padding(.top, 40)
    }

    private func centredMessage(_ title: String, _ text: String, id: String) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(DS.Typo.listTitle)
                .foregroundStyle(DS.Colour.ink)
            Text(text)
                .font(DS.Typo.listBody)
                .foregroundStyle(DS.Colour.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    private var noResultsText: String {
        if !query.normalisedSearch.isEmpty {
            return "Nothing found for “\(searchText.trimmingCharacters(in: .whitespaces))”."
        }
        switch selection.sidebar {
        case .favourites: return "No favourites yet."
        case .tag: return DeviceCopy(platform: .mac).emptyTag(title)
        case .all, .voices: return "Nothing here yet."
        }
    }

    // MARK: Rows

    private func displaySections(_ visible: [Recording]) -> [DisplaySection] {
        var index = 0
        func make(_ recordings: [Recording], section: String) -> [DisplayRow] {
            recordings.map { r in
                defer { index += 1 }
                return DisplayRow(id: "\(section)-\(r.id.uuidString)", recording: r, index: index)
            }
        }
        guard isGrouped else {
            return [DisplaySection(id: "all", tag: nil, count: visible.count, rows: make(visible, section: "all"))]
        }
        return LibraryQuery.groupedByTag(visible, tags: tagModels).map { section in
            let id = section.tag?.id.uuidString ?? "untagged"
            return DisplaySection(id: id, tag: section.tag, count: section.recordings.count,
                                  rows: make(section.recordings, section: id))
        }
    }

    /// The recordings in display order, each once (the arrow keys move through these).
    private func uniqueOrder(_ sections: [DisplaySection]) -> [Recording] {
        var seen = Set<UUID>()
        return sections.flatMap(\.rows).map(\.recording).filter { seen.insert($0.id).inserted }
    }

    /// The first displayed row of a recording, for scrolling to it.
    private func rowID(_ sections: [DisplaySection], _ id: UUID) -> String {
        sections.flatMap(\.rows).first { $0.recording.id == id }?.id ?? id.uuidString
    }

    /// Each recording's first displayed row index: only that row anchors its tag picker (grouped view repeats rows).
    private func firstRows(_ sections: [DisplaySection]) -> [UUID: Int] {
        var first: [UUID: Int] = [:]
        for row in sections.flatMap(\.rows) where first[row.recording.id] == nil { first[row.recording.id] = row.index }
        return first
    }

    @ViewBuilder private func rows(_ sections: [DisplaySection], tagsByID: [UUID: Tag], firstRows: [UUID: Int]) -> some View {
        LazyVStack(alignment: .leading, spacing: 2, pinnedViews: isGrouped ? [.sectionHeaders] : []) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
                if isGrouped {
                    Section {
                        sectionRows(section, tagsByID: tagsByID, firstRows: firstRows)
                    } header: {
                        sectionHeader(section, index: i)
                    }
                } else {
                    sectionRows(section, tagsByID: tagsByID, firstRows: firstRows)
                }
            }
        }
        .padding(.horizontal, 8)
    }

    @ViewBuilder private func sectionRows(_ section: DisplaySection, tagsByID: [UUID: Tag], firstRows: [UUID: Int]) -> some View {
        ForEach(section.rows) { row in
            self.row(row.recording, index: row.index, tagsByID: tagsByID,
                     anchorsPicker: firstRows[row.recording.id] == row.index)
                .id(row.id)
        }
    }

    /// "Work · 4": a button that selects that tag in the sidebar (which turns grouping off by rule).
    private func sectionHeader(_ section: DisplaySection, index i: Int) -> some View {
        let name = section.tag?.name
        return Button {
            if let id = section.tag?.id { selection.sidebar = .tag(id) }
        } label: {
            HStack(spacing: 0) {
                Text((name ?? TagCopy.noTag).uppercased())
                    .foregroundStyle(DS.Colour.secondary)
                Text(" · \(section.count)")
                    .foregroundStyle(DS.Colour.tertiary)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.3)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Colour.ground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(section.tag == nil)
        .accessibilityLabel(TagCopy.sectionAccessibilityLabel(name, count: section.count))
        .accessibilityHint(section.tag == nil ? "" : TagCopy.sectionAccessibilityHint)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(AX.Library.section(i))
    }

    /// A recording deleted while the list still draws its old rows (its other section's row when grouped, a delete by
    /// sync) is drawn as nothing: every read of a deleted model traps.
    @ViewBuilder private func row(_ recording: Recording, index i: Int, tagsByID: [UUID: Tag], anchorsPicker: Bool) -> some View {
        if GoneModels.isGone(recording) {
            EmptyView()
        } else {
            liveRow(recording, index: i, tagsByID: tagsByID, anchorsPicker: anchorsPicker)
        }
    }

    private func liveRow(_ recording: Recording, index i: Int, tagsByID: [UUID: Tag], anchorsPicker: Bool) -> some View {
        let rowTags = recording.tags(resolvingIn: tagsByID)
        let status = LibraryRowStatus.make(stage: recording.stage, queueReason: recording.queueReason,
                                           hasUnseenResult: recording.hasUnseenResult,
                                           snapshot: env.monitor.snapshot(for: recording.id),
                                           setupFailed: env.models.hasFailed)
        return RecordingRow(recording: recording, index: i, tags: rowTags, status: status, metrics: .mac,
                            isSelected: selection.recording == recording.id,
                            onTagTap: { selection.sidebar = .tag($0) },
                            onOpen: { open(recording) })
            .recordingRowActions(recording: recording, tags: rowTags, allTags: tags,
                                 onRename: { renaming = Renaming(id: recording.id, title: recording.title ?? "") },
                                 onTagsPicker: { selection.tagPickerRequest = recording.id },
                                 onDelete: { pendingDelete = recording.id },
                                 onError: { errorText = LibraryErrors.message(for: $0) })
            .popover(isPresented: Binding(get: { anchorsPicker && selection.tagPickerRequest == recording.id },
                                          set: { if !$0, selection.tagPickerRequest == recording.id { selection.tagPickerRequest = nil } }),
                     arrowEdge: .trailing) {
                TagPicker(mode: .apply(recordingID: recording.id))
            }
            .modifier(RecordingDragSource(recording: recording))
    }

    // MARK: Actions

    /// Up and down arrows move the selection through the visible rows. A recording still being captured is skipped,
    /// as a click never selects it either (it opens the Recording window).
    private func move(_ direction: MoveCommandDirection, in rows: [Recording], proxy: ScrollViewProxy) {
        let visible = rows.filter { $0.stage != .capturing }
        let step: Int
        switch direction {
        case .up: step = -1
        case .down: step = 1
        default: return
        }
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex { $0.id == selection.recording }
        let next = current.map { Swift.min(Swift.max($0 + step, 0), visible.count - 1) } ?? 0
        selection.recording = visible[next].id
        let target = visible[next].id
        let sections = displaySections(query.apply(to: recordings, tags: tagModels))
        proxy.scrollTo(rowID(sections, target))
    }

    private func open(_ recording: Recording) {
        if recording.stage == .capturing, env.recorder.recordingID == recording.id {
            router.presentRecording()
            return
        }
        selection.recording = recording.id
        listFocused = true
    }

    private func saveRename() {
        guard let renaming else { return }
        let title = renaming.title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.renaming = nil
        do { try env.store.rename(id: renaming.id, title: title.isEmpty ? nil : title) } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }

    private func delete(_ id: UUID) {
        pendingDelete = nil
        let fileName = recordings.first { $0.id == id }?.audioFileName
        if let fileName, env.player.loadedURL == env.paths.audioURL(fileName: fileName) { env.player.stop() }
        if selection.recording == id { selection.recording = nil }
        if selection.tagPickerRequest == id { selection.tagPickerRequest = nil }
        Task {
            await env.coordinator.cancel(id)
            do { try env.store.delete(id: id) } catch { errorText = LibraryErrors.message(for: error) }
        }
    }

    private static func isAudio(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .audio) || type.conforms(to: .movie)
    }
}

/// A row as a drag source (redesign §3.10): onto a sidebar tag or Favourites inside Transcribe, or into another app
/// as the transcript with speakers and times. The text is worked out when the drag starts, and only for a finished
/// transcript. The preview is the title on a small glass capsule.
private struct RecordingDragSource: ViewModifier {
    let recording: Recording
    @Environment(AppEnvironment.self) private var env

    func body(content: Content) -> some View {
        if recording.stage == .capturing {
            content
        } else {
            content.draggable(item()) {
                Text(recording.displayTitle)
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
            }
        }
    }

    private func item() -> RecordingDragItem {
        guard recording.stage == .ready, let document = recording.transcript else { return RecordingDragItem(id: recording.id) }
        let text = RecordingText.copy(recording, document: document, style: .withSpeakersAndTimes,
                                      hideFillers: env.settings.removeFillers)
        return RecordingDragItem(id: recording.id, text: text)
    }
}
