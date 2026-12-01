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
    let onImport: ([URL]) -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacSelection.self) private var selection
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var tagModels: [Tag]
    @Query private var profiles: [VoiceProfile]

    /// The search (round 3): the keyword and the Person, Tag and When filters, per Mac, gone at the next launch. The
    /// sidebar's item scopes it (`query`).
    @State private var search = LibraryQuery()
    /// The keyword the list filters by: the field's text 150 ms after the last keystroke.
    @State private var appliedKeyword = ""
    /// The suggestion the arrow keys have reached; nil until ↓ is pressed (Return then keeps the text as a keyword).
    @State private var highlightedSuggestion: Int?
    /// Return was pressed on this text: its suggestions stay hidden until the text changes.
    @State private var suggestionsDismissedFor: String?
    /// The pointer is over the filter row: it stays while a menu opened from it takes the field's focus.
    @State private var isHoveringFilterRow = false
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
        /// Collapsed in Group by tag (D3): only the header draws; its rows are left out of the arrow keys' order.
        var isCollapsed = false
    }

    /// The list's query: the sidebar's item, then the search's filters and debounced keyword inside it.
    private var query: LibraryQuery {
        var q = search
        q.filter = selection.sidebar.libraryFilter ?? .all
        q.searchText = appliedKeyword
        return q
    }

    /// The keyword the rows mark and excerpt, trimmed.
    private var rowKeyword: String { appliedKeyword.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The search narrows the list (a keyword or a filter chip), beyond the sidebar's own item.
    private var isSearching: Bool { search.hasFilterChips || !rowKeyword.isEmpty }

    /// The filter row shows while the field has focus, a filter or a keyword is on, or the pointer is over it.
    private var showsFilterRow: Bool {
        searchFocused || search.hasFilterChips || !search.searchText.isEmpty || isHoveringFilterRow
    }

    private var searchContext: SearchContext {
        SearchContext(profiles: profiles, tags: tagModels, recordings: recordings, now: env.clock.now)
    }

    /// Up to five suggestions for the field's text while it has focus.
    private func suggestions(_ context: SearchContext) -> [SearchSuggestion] {
        guard searchFocused || isHoveringFilterRow, suggestionsDismissedFor != search.searchText else { return [] }
        return context.suggestions(search)
    }

    private var tags: [Tag] { tagModels.sorted(by: Folder.displayOrder) }

    /// Grouping applies under All Recordings, never inside a tag (redesign §0).
    private var isGrouped: Bool { env.settings.libraryGroupByTag && selection.sidebar.tagID == nil && !tagModels.isEmpty }

    var body: some View {
        let tagsByID = Dictionary(tagModels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let visible = query.apply(to: recordings, tags: tagModels, profiles: profiles,
                                  environment: SearchEnvironment(now: env.clock.now))
        let sections = displaySections(visible)
        let order = uniqueOrder(sections)
        let context = showsFilterRow ? searchContext : nil
        let suggestions = context.map(suggestions) ?? []
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(count: visible.count)
                    searchField(suggestions)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, context == nil ? 8 : 6)
                    if let context {
                        searchPanel(context, suggestions: suggestions)
                    }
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
                            if isSearching {
                                SearchEmptyState(text: SearchCopy.noResults(keyword: appliedKeyword,
                                                                            chips: searchContext.chips(search))) {
                                    withAnimation(reduceMotion ? nil : .snappy) { search.clearAll() }
                                }
                                .padding(.top, 40)
                            } else {
                                noResults
                            }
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
            .onMoveCommand { direction in move(direction, in: order, all: uniqueOrder(sections, includingCollapsed: true), proxy: proxy) }
            .onChange(of: selection.listFocusRequest) { listFocused = true }
            .onChange(of: selection.recording) { _, id in
                if selection.renameFromList != id { selection.renameFromList = nil }
            }
            // Tags… (⌘T): the picker hangs off the recording's row, so the row must be on screen. A recording the
            // sidebar item or the search hides brings back All Recordings first.
            .onChange(of: selection.tagPickerRequest) { _, id in
                guard let id else { return }
                if !order.contains(where: { $0.id == id }) {
                    if let hidden = sections.first(where: { $0.isCollapsed && $0.rows.contains { $0.recording.id == id } }) {
                        // Only in collapsed sections: open the first, so the row the picker hangs off is on screen.
                        env.collapsedTagSections.setCollapsed(hidden.tag?.id, false)
                    } else {
                        search.clearAll()
                        appliedKeyword = ""
                        selection.sidebar = .all
                    }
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
        #if DEBUG
        .task {
            // After the queries have loaded.
            try? await Task.sleep(for: .milliseconds(600))
            applySearchHooks()
        }
        #endif
        .modifier(MacSearchUpkeep(search: $search, appliedKeyword: $appliedKeyword,
                                  highlightedSuggestion: $highlightedSuggestion,
                                  suggestionsDismissedFor: $suggestionsDismissedFor,
                                  profileIDs: profiles.map(\.id), tagIDs: tagModels.map(\.id)))
    }

    // MARK: Header

    private var title: String {
        switch selection.sidebar {
        case .all, .voices: "All Recordings"
        case .tag(let id): tagModels.first { $0.id == id }.map { "\($0.displayEmoji) \($0.title)" } ?? "All Recordings"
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

    /// The flat search field (⌘F focuses it). ↓ and ↑ move through the suggestions, Return takes the highlighted one
    /// (else keeps the words as a keyword), Esc clears the text and then leaves the field, Delete in an empty field
    /// removes the last chip.
    private func searchField(_ suggestions: [SearchSuggestion]) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField(SearchCopy.fieldPrompt, text: $search.searchText)
                .textFieldStyle(.plain)
                .font(DS.Typo.listBody)
                .focused($searchFocused)
                .onSubmit { suggestionsDismissedFor = search.searchText }
                .onKeyPress(.downArrow) {
                    guard !suggestions.isEmpty else { return .ignored }
                    highlightedSuggestion = Swift.min((highlightedSuggestion ?? -1) + 1, suggestions.count - 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    guard let current = highlightedSuggestion else { return .ignored }
                    highlightedSuggestion = current == 0 ? nil : current - 1
                    return .handled
                }
                .onKeyPress(.return) {
                    guard let i = highlightedSuggestion, suggestions.indices.contains(i) else { return .ignored }
                    choose(suggestions[i])
                    return .handled
                }
                .onKeyPress(.escape) {
                    if !search.searchText.isEmpty {
                        search.searchText = ""
                    } else {
                        searchFocused = false
                        listFocused = true
                    }
                    return .handled
                }
                .onKeyPress(.delete) {
                    guard search.searchText.isEmpty, search.hasFilterChips else { return .ignored }
                    let context = searchContext
                    _ = search.removeLastChip(people: context.people, tags: context.tags)
                    return .handled
                }
                .accessibilityLabel("Search recordings")
                .accessibilityIdentifier(AX.Mac.recordingSearch)
            if !search.searchText.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") { search.searchText = "" }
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

    /// Under the field (round 3): the filter row, then the suggestions while typing.
    private func searchPanel(_ context: SearchContext, suggestions: [SearchSuggestion]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SearchFilterRow(query: $search, context: context, scopeTagID: selection.sidebar.tagID)
            if !suggestions.isEmpty {
                SearchSuggestionList(suggestions: suggestions, highlighted: highlightedSuggestion) { choose($0) }
                    .padding(.horizontal, 8)
                    .transition(.opacity)
            }
        }
        .padding(.bottom, 8)
        .onHover { isHoveringFilterRow = $0 }
        .transition(.opacity)
    }

    #if DEBUG
    /// Screenshot hooks (fake engine or UI tests only), for agents whose screen may be locked:
    /// `TRANSCRIBE_MAC_SEARCH=<text>` types it into the focused search field; `TRANSCRIBE_MAC_SEARCH_FILTERS` is a
    /// comma list of `person:<name>`, `tag:<title>`, `date:<today|yesterday|last7Days|last30Days|thisMonth|lastMonth|
    /// thisYear>` and `time:<morning|afternoon|evening|night>`; `TRANSCRIBE_MAC_SEARCH_HIGHLIGHT=<n>` highlights that
    /// suggestion, as ↓ would.
    private func applySearchHooks() {
        guard env.config.useFakeEngine || env.config.uiTesting else { return }
        let environment = ProcessInfo.processInfo.environment
        if let list = environment["TRANSCRIBE_MAC_SEARCH_FILTERS"] {
            let context = searchContext
            for item in list.split(separator: ",").map(String.init) {
                let parts = item.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                switch parts[0] {
                case "person": if let p = context.people.first(where: { $0.name == parts[1] }) { search.add(.person(p.id)) }
                case "tag": if let t = context.tags.first(where: { $0.title == parts[1] }) { search.add(.tag(t.id)) }
                case "date":
                    if let d = (SearchMenus.datePresets).first(where: { SearchCopy.slug($0) == parts[1] }) { search.add(.date(d)) }
                case "time": if let t = TimeOfDay(rawValue: parts[1]) { search.add(.timeOfDay(t)) }
                default: break
                }
            }
        }
        if let text = environment["TRANSCRIBE_MAC_SEARCH"] {
            search.searchText = text
            searchFocused = true
        }
        if let raw = environment["TRANSCRIBE_MAC_SEARCH_HIGHLIGHT"], let i = Int(raw) {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                highlightedSuggestion = i
            }
        }
    }
    #endif

    private func choose(_ suggestion: SearchSuggestion) {
        withAnimation(reduceMotion ? nil : .snappy) { search.accept(suggestion) }
        highlightedSuggestion = nil
        searchFocused = true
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
            return "Nothing found for “\(appliedKeyword.trimmingCharacters(in: .whitespaces))”."
        }
        switch selection.sidebar {
        case .tag(let id): return DeviceCopy(platform: .mac).emptyTag(tagModels.first { $0.id == id }?.title ?? title)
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
        let collapsed = env.collapsedTagSections
        return LibraryQuery.groupedByTag(visible, tags: tagModels).map { section in
            let id = section.tag?.id.uuidString ?? "untagged"
            return DisplaySection(id: id, tag: section.tag, count: section.recordings.count,
                                  rows: make(section.recordings, section: id),
                                  isCollapsed: collapsed.isCollapsed(section.tag?.id))
        }
    }

    /// The recordings in display order, each once (the arrow keys move through these). Rows of collapsed sections are
    /// not on screen, so they are left out; a recording also in an open section stays reachable there.
    private func uniqueOrder(_ sections: [DisplaySection], includingCollapsed: Bool = false) -> [Recording] {
        var seen = Set<UUID>()
        return sections.filter { includingCollapsed || !$0.isCollapsed }.flatMap(\.rows).map(\.recording)
            .filter { seen.insert($0.id).inserted }
    }

    /// The first displayed row of a recording, for scrolling to it (open sections first, then any).
    private func rowID(_ sections: [DisplaySection], _ id: UUID) -> String {
        let open = sections.filter { !$0.isCollapsed }.flatMap(\.rows)
        return (open.first { $0.recording.id == id } ?? sections.flatMap(\.rows).first { $0.recording.id == id })?.id
            ?? id.uuidString
    }

    /// Each recording's first row on screen: only that row anchors its tag picker (grouped view repeats rows, and a
    /// collapsed section draws none).
    private func firstRows(_ sections: [DisplaySection]) -> [UUID: Int] {
        var first: [UUID: Int] = [:]
        for row in sections.filter({ !$0.isCollapsed }).flatMap(\.rows) where first[row.recording.id] == nil {
            first[row.recording.id] = row.index
        }
        return first
    }

    @ViewBuilder private func rows(_ sections: [DisplaySection], tagsByID: [UUID: Tag], firstRows: [UUID: Int]) -> some View {
        LazyVStack(alignment: .leading, spacing: 2, pinnedViews: isGrouped ? [.sectionHeaders] : []) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
                if isGrouped {
                    Section {
                        if !section.isCollapsed {
                            sectionRows(section, tagsByID: tagsByID, firstRows: firstRows)
                        }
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

    /// "⌄ 💼 Work · 4": a button that collapses or expands its section (D3), animated, remembered per Mac
    /// (`env.collapsedTagSections`, never synced). The selected recording stays selected when its section collapses.
    /// Right-click: Show Only This Tag (selects it in the sidebar, which turns grouping off by rule).
    private func sectionHeader(_ section: DisplaySection, index i: Int) -> some View {
        let title = section.tag?.title
        let collapsed = section.isCollapsed
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                env.collapsedTagSections.toggle(section.tag?.id)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(DS.Colour.tertiary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .frame(width: 10)
                // The emoji's slot is kept for "No tag" too (a dashed circle, as on the iPhone), so every title lines up.
                Group {
                    if let tag = section.tag {
                        Text(tag.displayEmoji).font(.system(size: 13))
                    } else {
                        Circle()
                            .strokeBorder(DS.Colour.tertiary, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                            .frame(width: 12, height: 12)
                    }
                }
                .frame(width: 18)
                .accessibilityHidden(true)
                Text(title ?? TagCopy.noTag)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                Text("\(section.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(DS.Colour.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Colour.ground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let id = section.tag?.id {
                Button("Show Only This Tag") { selection.sidebar = .tag(id) }
            }
        }
        .help(collapsed ? "Show these recordings" : "Hide these recordings")
        .accessibilityLabel(TagCopy.sectionAccessibilityLabel(title, count: section.count))
        .accessibilityValue(TagCopy.sectionAccessibilityValue(isCollapsed: collapsed))
        .accessibilityHint(TagCopy.sectionAccessibilityHint(isCollapsed: collapsed))
        .accessibilityAddTraits([.isHeader, .isButton])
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
                            isSelected: selection.recording == recording.id, keyword: rowKeyword,
                            onTagTap: { selection.sidebar = .tag($0) },
                            onOpen: { open(recording) })
            .recordingRowActions(recording: recording, tags: rowTags, allTags: tags,
                                 onRename: { rename(recording) },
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
    /// as a click never selects it either (it opens the Recording window). A selection whose only row is in a collapsed
    /// section moves from where that row would be (`all`, every section's rows in display order), not from the top.
    private func move(_ direction: MoveCommandDirection, in rows: [Recording], all: [Recording], proxy: ScrollViewProxy) {
        let visible = rows.filter { $0.stage != .capturing }
        let step: Int
        switch direction {
        case .up: step = -1
        case .down: step = 1
        default: return
        }
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex { $0.id == selection.recording }
        let next: Int
        if let current {
            next = Swift.min(Swift.max(current + step, 0), visible.count - 1)
        } else if let selected = selection.recording, let hidden = all.firstIndex(where: { $0.id == selected }) {
            // Hidden in a collapsed section: the first visible row after it (down) or the last before it (up).
            let position = Dictionary(all.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
            let after = visible.firstIndex { (position[$0.id] ?? .max) > hidden }
            next = step > 0 ? (after ?? visible.count - 1) : Swift.max((after ?? visible.count) - 1, 0)
        } else {
            next = 0
        }
        openWithFindIfSearching(visible[next])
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
        openWithFindIfSearching(recording)
        selection.recording = recording.id
        listFocused = true
    }

    /// With a keyword its transcript contains, the transcript opens with Find showing it at its first match (round 3).
    private func openWithFindIfSearching(_ recording: Recording) {
        let keyword = rowKeyword
        guard !keyword.isEmpty, selection.recording != recording.id,
              KeywordExcerptCache.shared.excerpt(for: recording, keyword: keyword) != nil else { return }
        TranscriptCommands.openWithFind(recordingID: recording.id, text: keyword)
    }

    /// Rename… (round 2, D1): selects the recording and turns its transcript's title into a field in place. A
    /// recording with no transcript to show (one being captured) falls back to the Rename alert.
    private func rename(_ recording: Recording) {
        let id = recording.id
        // Return or Esc in the title gives the keyboard focus back to this list (MacRootView).
        selection.renameFromList = id
        if TranscriptCommands.requestRename(recordingID: id) { return }
        let fallback = Renaming(id: id, title: recording.title ?? "")
        guard recording.stage != .capturing else { selection.renameFromList = nil; renaming = fallback; return }
        selection.recording = id
        Task { @MainActor in
            // The transcript appears a frame or two after the selection changes.
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(25))
                if TranscriptCommands.requestRename(recordingID: id) { return }
            }
            selection.renameFromList = nil
            renaming = fallback
        }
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

/// The search's upkeep (round 3): the debounced keyword, the suggestion highlight reset as the text changes, and
/// people or tags deleted here or by sync leaving the search.
private struct MacSearchUpkeep: ViewModifier {
    @Binding var search: LibraryQuery
    @Binding var appliedKeyword: String
    @Binding var highlightedSuggestion: Int?
    @Binding var suggestionsDismissedFor: String?
    let profileIDs: [UUID]
    let tagIDs: [UUID]

    func body(content: Content) -> some View {
        content
            .task(id: search.searchText) {
                let text = search.searchText
                highlightedSuggestion = nil
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { appliedKeyword = ""; return }
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { appliedKeyword = text }
            }
            .onChange(of: profileIDs) { _, ids in
                search = search.pruned(personIDs: Set(ids), tagIDs: Set(tagIDs))
            }
            .onChange(of: tagIDs) { _, ids in
                search = search.pruned(personIDs: Set(profileIDs), tagIDs: Set(ids))
            }
    }
}

/// A row as a drag source (redesign §3.10): onto a sidebar tag inside Transcribe, or into another app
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
