import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UniformTypeIdentifiers

/// The iPhone Library (redesign §2.1): the user's recordings first. An inline-large "Recordings" title with a title
/// menu for rare actions and a Settings gear; a chip bar (the group toggle, All, one chip per tag with its emoji) only
/// once a tag exists; plain rows (`RecordingRow`), flat or grouped by tag (each section collapsible, round 2 D3); a
/// status slot for what is
/// going on (always-on, setup, an import, sync trouble); and the dock: Search, the record key (the live strip while a
/// recording is minimised) and Voices.
struct LibraryView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query(sort: \Folder.createdAt) private var tagModels: [Tag]
    @Query private var profiles: [VoiceProfile]

    /// The chip bar's filter and the search's chips. Its `searchText` stays empty: the field's words are `fieldText`.
    @State private var query = LibraryQuery()
    /// The search field's live text. Never read in `body` (only by the field, the suggestions, Clear and the debounce),
    /// so a keystroke does not re-run the list's filter or rebuild the search's menus (round 3 review).
    @State private var fieldText = ""
    @State private var isSearchPresented = false
    /// The chip bar's choice before search opened (round 3): its tag became a Tag chip, and it comes back when search
    /// closes.
    @State private var filterBeforeSearch: LibraryFilter = .all
    /// The keyword the list filters by: the field's text 150 ms after the last keystroke, so a large library is not
    /// filtered on every key.
    @State private var appliedKeyword = ""
    /// Return was pressed on this text: its suggestions stay hidden until the text changes.
    @State private var suggestionsDismissedFor: String?
    @FocusState private var searchFocused: Bool
    @State private var isShowingMicDenied = false
    @State private var importAfterMicSheet = false
    @State private var isImporterPresented = false
    @State private var isImporting = false
    @State private var isStarting = false
    @State private var startCount = 0
    @State private var refusedCount = 0
    @State private var pendingDelete: PendingDelete?
    @State private var renaming: Renaming?
    @State private var alert: LibraryAlert?
    @State private var tagPicker: TagPickerRequest?
    /// The row menu's Share with… (`sharing-ui.md` "Share sheet").
    @State private var shareRequest: ShareRequest?
    /// A row menu's tag toggle that takes a copy from someone, asked here beside the screen's alerts.
    @State private var rowUntag: UntagQuestion?
    @State private var isShowingAlwaysOnPanel = false
    @State private var isShowingAlwaysOnConsent = false
    @State private var isShowingSetup = false
    @State private var syncQuestion: SyncQuestion?
    @Namespace private var dock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlEnabled
    @Environment(\.tagIconStyle) private var tagIconStyle
    /// A section header's glyph column while tags draw as symbols, whose widths differ (emoji are all one width).
    @ScaledMetric(relativeTo: .footnote) private var symbolSlot: CGFloat = 18

    /// `entryID`: the row that asked (in the grouped view a recording has a row in each of its tags' sections), so the
    /// confirmation points at the row the user swiped, which is on screen.
    private struct PendingDelete: Identifiable { let id: UUID; let entryID: String }
    /// The Rename alert's state: the typed title, and what an empty field leaves (the automatic title, else the date)
    /// as the field's placeholder and in its message (`summaries.md` "Titles").
    private struct Renaming: Identifiable {
        let id: UUID
        var title: String
        let autoTitle: String?
        let dateTitle: String
        var placeholder: String { TranscriptHeading.placeholder(autoTitle: autoTitle, dateTitle: dateTitle) }
    }
    private struct LibraryAlert: Identifiable { let id = UUID(); let title: String; let message: String }
    private struct TagPickerRequest: Identifiable {
        let mode: TagPicker.Mode
        var id: String {
            switch mode {
            case .apply(let id): "apply-\(id.uuidString)"
            case .applyVoice(let id): "voice-\(id.uuidString)"
            case .manage: "manage"
            }
        }
    }

    /// One row as drawn: a recording in a section (grouped view) or in the flat list. `index` is `library.card.<i>`,
    /// counting a recording again in each section it appears in.
    private struct Entry: Identifiable {
        let id: String
        let recording: Recording
        let index: Int
        /// First or last row of its section (or of the flat list): no hairline on that edge.
        var isFirst = false
        var isLast = false
    }

    private struct SectionEntries: Identifiable {
        let id: String
        let tag: Tag?
        let entries: [Entry]
        let isCollapsed: Bool
    }

    // MARK: Derived

    private var tags: [Tag] { tagModels.filter { !$0.isSpace }.sorted(by: Folder.displayOrder) }   // V11: never a space
    private var tagsByID: [UUID: Tag] { Dictionary(tagModels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
    private var selectedTag: UUID? { if case .tag(let id) = query.filter { id } else { nil } }

    /// The chip bar shows once there is something to choose between: a tag (and never on an empty library).
    private var showsChipBar: Bool {
        !recordings.isEmpty && (!tagModels.isEmpty || query.filter != .all)
    }

    /// Group by tag applies under All only; a selected tag chip shows its flat list.
    private var isGrouped: Bool {
        env.settings.libraryGroupByTag && !tagModels.isEmpty && query.filter == .all && !isSearchPresented
    }

    private var recordingMinimised: Bool { env.recorder.isActive && !router.isRecordingPresented }

    var body: some View {
        presentations(chrome(list()))
    }

    /// The query the list runs: the applied (debounced) keyword while searching.
    private var listQuery: LibraryQuery {
        var q = query
        q.searchText = isSearchPresented ? appliedKeyword : ""
        return q
    }

    /// The keyword the rows mark and excerpt, trimmed; empty when not searching.
    private var rowKeyword: String {
        isSearchPresented ? appliedKeyword.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    private func list() -> some View {
        let visible = listQuery.apply(to: recordings, tags: tagModels, profiles: profiles,
                                      environment: SearchEnvironment(now: env.clock.now))
        let tags = self.tags
        let byID = tagsByID
        // Who each row is shared with (its marker), read once per redraw; nil without a share transport.
        let shareIndex = env.sync?.sharing?.index()
        return List {
            audioIntro
            // What others share with this account (`sharing-ui.md` "Recipient screens"): one row while a sender
            // exists, not while searching or with a tag chosen.
            if let shared = env.sharedWithMe, shared.hasSenders, !isSearchPresented, selectedTag == nil {
                SharedWithMeEntryRow(shared: shared) { router.path.append(.sharedWithMe) }
                    .plainRow()
            }
            if recordings.isEmpty {
                emptyLibrary
            } else if visible.isEmpty {
                if isSearchPresented, listQuery.isNarrowing {
                    // The menus' lists only for this line: the search bar builds its own.
                    let search = SearchContext(profiles: profiles, tags: tagModels, recordings: recordings, now: env.clock.now)
                    SearchEmptyState(text: SearchCopy.noResults(keyword: appliedKeyword, chips: search.chips(query))) {
                        withAnimation(reduceMotion ? nil : .snappy) {
                            query.clearAll()
                            fieldText = ""
                        }
                    }
                    .padding(.top, 48)
                    .plainRow()
                } else {
                    noResults.plainRow()
                }
            } else if isGrouped {
                ForEach(Array(sections(visible, tags: tags).enumerated()), id: \.element.id) { s, section in
                    Section {
                        if !section.isCollapsed {
                            ForEach(section.entries) { entry in
                                row(entry, tags: tags, byID: byID, shareIndex: shareIndex)
                            }
                        }
                    } header: {
                        sectionHeader(section, index: s)
                    }
                }
            } else {
                ForEach(Array(visible.enumerated()), id: \.element.id) { i, recording in
                    row(Entry(id: recording.id.uuidString, recording: recording, index: i, isFirst: i == 0,
                              isLast: i == visible.count - 1), tags: tags, byID: byID, shareIndex: shareIndex)
                }
            }
        }
        .listStyle(.plain)
        // Scrolling puts the keyboard away; the dock comes back with Search as "Close search".
        .scrollDismissesKeyboard(.immediately)
        .modifier(PullToSync())
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .contentMargins(.bottom, 12, for: .scrollContent)
        .animation(reduceMotion ? nil : .snappy, value: visible.map(\.id))
        .animation(reduceMotion ? nil : .snappy, value: isGrouped)
        .animation(reduceMotion ? nil : .snappy, value: env.collapsedTagSections.set)
        .overlay { centredEmptyText }
    }

    /// The navigation bar, search, the chip bar (the search's filter row and suggestions while searching) and the
    /// bottom bar.
    private func chrome(_ content: some View) -> some View {
        content
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Library.screen)
            .navigationTitle("Recordings")
            // Day-one check (§2.1.2): on iOS 27 an inline-large title does not open its title menu (the title is
            // plain text, not a button), so the Library takes the spec's fallback, the inline title with the menu.
            .inlineNavigationTitle()
            .toolbarTitleMenu { titleMenu.tint(DS.Colour.ink) }
            .toolbar { toolbar }
            .modifier(LibrarySearch(isActive: isSearchPresented, text: $fieldText, isPresented: $isSearchPresented,
                                    focused: $searchFocused,
                                    onSubmit: { suggestionsDismissedFor = fieldText }))
            .safeAreaBar(edge: .top) {
                if isSearchPresented {
                    PhoneSearchBar(query: $query, text: $fieldText, dismissedFor: $suggestionsDismissedFor)
                        .equatable()
                } else if showsChipBar {
                    chipBar
                }
            }
            .safeAreaBar(edge: .bottom) { bottomBar }
            .screenBackground()
            // A row's Copy transcript shows the same toast as the transcript's Copy.
            .copyFeedbackToast()
    }

    /// Sheets, alerts, haptics and the state the Library follows.
    private func presentations(_ content: some View) -> some View {
        sheets(searchUpkeep(content))
            .alert("Rename recording",
                   isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Title", text: Binding(get: { renaming?.title ?? "" }, set: { renaming?.title = $0 }),
                          prompt: Text(renaming?.placeholder ?? "Title"))
                    .inputCapitalization(.sentences)
                    .accessibilityIdentifier(AX.Transcript.Menu.renameField)
                Button("Save") { saveRename() }
                    .accessibilityIdentifier(AX.Transcript.Menu.renameSave)
                Button("Cancel", role: .cancel) { renaming = nil }
            } message: {
                Text(TranscriptHeading.emptyFieldNote(autoTitle: renaming?.autoTitle) + ".")
            }
            .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }),
                   presenting: alert) { _ in
                Button("OK", role: .cancel) {}
            } message: { alert in
                Text(alert.message)
            }
            .untagQuestion($rowUntag) { q in
                do { try env.store.removeTag(q.tagID, fromRecording: q.recordingID) } catch { show(error) }
            }
            .environment(\.untagAsker) { rowUntag = $0 }
            .modifier(RecordHaptics(started: startCount, refused: refusedCount))
            .onChange(of: tagModels.map(\.id)) { _, ids in
                // A selected tag deleted here or by sync: back to All. A deleted tag's collapsed state is forgotten.
                if let id = selectedTag, !ids.contains(id) { query.filter = .all }
                env.collapsedTagSections.prune(existing: ids)
            }
            .onChange(of: recordings.map(\.id)) { _, ids in closePrompts(keeping: ids) }
            .onChange(of: isSearchPresented) { _, presented in
                if !presented { endSearch() }
            }
            .onChange(of: router.libraryTagRequest, initial: true) { _, id in
                // "Show recordings tagged Work" or a tag chip in a transcript: the Library selects that tag's chip.
                guard let id else { return }
                if tagsByID[id] != nil {
                    if isSearchPresented { query.add(.tag(id)) } else { query.filter = .tag(id) }
                }
                router.libraryTagRequest = nil
            }
            .onChange(of: env.models.isReady) { _, ready in
                // The setup sheet closes itself 1 s after setup reaches Ready.
                guard ready, isShowingSetup else { return }
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    isShowingSetup = false
                }
            }
    }

    /// The search's upkeep (round 3): the debounced keyword, and people or tags deleted here or by sync leaving it.
    private func searchUpkeep(_ content: some View) -> some View {
        content
            .onChange(of: tagModels.map(\.id)) { _, ids in
                if case .tag(let id) = filterBeforeSearch, !ids.contains(id) { filterBeforeSearch = .all }
                query = query.pruned(personIDs: Set(profiles.map(\.id)), tagIDs: Set(ids))
            }
            .onChange(of: profiles.map(\.id)) { _, ids in
                query = query.pruned(personIDs: Set(ids), tagIDs: Set(tagModels.map(\.id)))
            }
            // The list follows the field 150 ms after the last keystroke; an emptied field at once.
            .modifier(SearchKeywordDebounce(text: $fieldText, applied: $appliedKeyword))
    }

    private func sheets(_ content: some View) -> some View {
        content
            .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.audio],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls): if let url = urls.first { Task { await runImport(from: url) } }
                case .failure(let error):
                    alert = LibraryAlert(title: "Couldn't import", message: LibraryErrors.message(for: error))
                }
            }
            .sheet(isPresented: $isShowingMicDenied, onDismiss: {
                if importAfterMicSheet { importAfterMicSheet = false; isImporterPresented = true }
            }) {
                MicDeniedSheet { importAfterMicSheet = true }
            }
            .sheet(item: $tagPicker) { TagPicker(mode: $0.mode) }
            .shareWithSheet($shareRequest)
            .sheet(isPresented: $isShowingSetup) { setupSheet }
            .sheet(isPresented: $isShowingAlwaysOnConsent) { AlwaysOnConsentSheet() }
            .sheet(item: $syncQuestion) { SyncQuestionSheet(question: $0) }
            .modifier(AlwaysOnLibraryPresentation(isPanelPresented: $isShowingAlwaysOnPanel))
    }

    /// "Audio now syncs with iCloud" (decision 24), once, at the top of the list.
    @ViewBuilder private var audioIntro: some View {
        if let audio = env.sync?.audio, audio.introPending {
            AudioIntroCard(audio: audio)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .plainRow()
                .transition(.opacity)
        }
    }

    /// A recording deleted (by sync) while its Rename, Delete or Tags prompt is open: the prompt closes.
    private func closePrompts(keeping ids: [UUID]) {
        if let id = pendingDelete?.id, !ids.contains(id) { pendingDelete = nil }
        if let id = renaming?.id, !ids.contains(id) { renaming = nil }
        if case .apply(let id)? = tagPicker?.mode, !ids.contains(id) { tagPicker = nil }
    }

    // MARK: Navigation bar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .trailingBar) {
            Button("Settings", systemImage: "gearshape") { router.path.append(.settings) }
                .tint(DS.Colour.ink)
                .accessibilityIdentifier(AX.Library.settingsButton)
        }
    }

    /// The title menu: the Library's rare actions (§2.1.2).
    @ViewBuilder private var titleMenu: some View {
        @Bindable var settings = env.settings
        // Always present (disabled until a tag exists): iOS 27 keeps the title menu's first set of items, so an item
        // that only appeared once the tags loaded was missing when the menu was opened early in a session.
        Toggle(isOn: $settings.libraryGroupByTag) { Label("Group by tag", systemImage: "rectangle.stack") }
            .disabled(tagModels.isEmpty || selectedTag != nil)
            .accessibilityIdentifier(AX.Library.TitleMenu.groupByTag)
        Button("Manage tags…", systemImage: "face.smiling") { tagPicker = TagPickerRequest(mode: .manage) }
            .accessibilityIdentifier(AX.Library.TitleMenu.manageTags)
        Divider()
        Button("Import audio file…", systemImage: "square.and.arrow.down") { isImporterPresented = true }
            .disabled(isImporting)
            .accessibilityIdentifier(AX.Library.importButton)
        if offersAlwaysOn {
            Button("Always-on listening…", systemImage: "ear") { turnOnAlwaysOn() }
                .accessibilityIdentifier(AX.Library.TitleMenu.alwaysOn)
        }
    }

    // MARK: Chip bar

    /// The group toggle leads (only while a tag exists), then the filter chips scroll to the screen's trailing edge,
    /// where the next chip is cut off: the bar visibly carries on. (A toggle at the trailing end, as first built, took
    /// 64 pt from the chips and hid the third tag entirely behind its fade.)
    private var chipBar: some View {
        @Bindable var settings = env.settings
        let tags = self.tags
        return HStack(spacing: 0) {
            if !tags.isEmpty {
                IconToggleButton(systemImage: "rectangle.stack", label: "Group by tag", isOn: $settings.libraryGroupByTag)
                    .disabled(selectedTag != nil)
                    .padding(.leading, 16)
                    .padding(.trailing, 4)
                    .accessibilityIdentifier(AX.Library.groupToggle)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        FilterChip(title: "All", isSelected: query.filter == .all, size: .compact) { query.filter = .all }
                            .id(ChipID.all)
                            .accessibilityIdentifier(AX.Library.filter("all"))
                        ForEach(Array(tags.enumerated()), id: \.element.id) { i, tag in
                            FilterChip(title: tag.title, tagEmoji: tag.displayEmoji,
                                       isSelected: query.filter == .tag(tag.id), size: .compact) {
                                toggle(.tag(tag.id))
                            }
                            .id(ChipID.tag(tag.id))
                            .accessibilityLabel(tag.title.isEmpty ? tag.displayEmoji : tag.title)
                            .accessibilityIdentifier(AX.Library.tagFilter(i))
                        }
                    }
                    .padding(.leading, tags.isEmpty ? 20 : 8)
                    .padding(.trailing, 20)
                    // The chips' 44 pt touch area reaches past their 32 pt capsules.
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                // Chips scrolled back under the group toggle fade out rather than stop at a hard edge.
                .mask {
                    HStack(spacing: 0) {
                        if !tags.isEmpty {
                            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 8)
                        }
                        Color.black
                    }
                }
                .onChange(of: query.filter) { _, filter in
                    // A chip selected from elsewhere (a row's tag, a transcript, a section header) scrolls just into
                    // view; no anchor, so the chips already showing (All among them) stay put.
                    withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(ChipID(filter)) }
                }
            }
        }
        // Grows with the chips at large text sizes, up to the size the system's own bars stop at.
        .frame(minHeight: 40)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Library.filterBar)
    }

    private enum ChipID: Hashable {
        case all, tag(UUID)
        init(_ filter: LibraryFilter) {
            switch filter {
            case .tag(let id): self = .tag(id)
            default: self = .all
            }
        }
    }

    /// Tapping the selected chip goes back to All.
    private func toggle(_ filter: LibraryFilter) {
        query.filter = query.filter == filter ? .all : filter
    }

    // MARK: Rows

    /// The grouped view's sections. `library.card.<i>` counts the rows drawn: a collapsed section's rows take no index.
    private func sections(_ visible: [Recording], tags: [Tag]) -> [SectionEntries] {
        var index = 0
        let collapsed = env.collapsedTagSections
        return LibraryQuery.groupedByTag(visible, tags: tags).map { section in
            let key = section.tag?.id.uuidString ?? "none"
            let isCollapsed = collapsed.isCollapsed(section.tag?.id)
            let count = section.recordings.count
            let entries = section.recordings.enumerated().map { j, r in
                defer { if !isCollapsed { index += 1 } }
                return Entry(id: "\(key)-\(r.id.uuidString)", recording: r, index: index, isFirst: j == 0,
                             isLast: j == count - 1)
            }
            return SectionEntries(id: key, tag: section.tag, entries: entries, isCollapsed: isCollapsed)
        }
    }

    /// "💼 Work · 2 ⌄": a tap collapses or expands the section (round 2, D3; remembered on this device). To show
    /// only one tag's recordings, its chip in the chip bar.
    private func sectionHeader(_ section: SectionEntries, index s: Int) -> some View {
        let title = section.tag.map { $0.title.isEmpty ? $0.displayEmoji : $0.title }
        let count = section.entries.count
        let collapsed = section.isCollapsed
        return Button {
            withAnimation(reduceMotion ? nil : .snappy) { env.collapsedTagSections.toggle(section.tag?.id) }
        } label: {
            HStack(spacing: 6) {
                TagGlyph(section.tag?.displayEmoji ?? "🏷️")
                    .font(DS.Typo.listMeta)
                    .foregroundStyle(DS.Colour.ink)
                    .opacity(section.tag == nil ? 0 : 1)
                    .overlay {
                        if section.tag == nil {
                            Circle().strokeBorder(DS.Colour.tertiary, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                                .padding(2)
                        }
                    }
                    .frame(width: tagIconStyle == .symbols ? symbolSlot : nil)
                HStack(spacing: 0) {
                    Text(title ?? TagCopy.noTag)
                        .font(DS.Typo.listMeta.weight(.semibold))
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                    Text(" · \(count)")
                        .font(DS.Typo.listMeta)
                        .foregroundStyle(DS.Colour.tertiary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(DS.Typo.listMeta.weight(.semibold))
                    .foregroundStyle(DS.Colour.chevron)
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 36)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TagCopy.sectionAccessibilityLabel(title, count: count))
        .accessibilityValue(TagCopy.sectionAccessibilityValue(isCollapsed: collapsed))
        .accessibilityHint(TagCopy.sectionAccessibilityHint(isCollapsed: collapsed))
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityIdentifier(AX.Library.section(s))
        .listRowInsets(EdgeInsets())
        .background(DS.Colour.ground)
    }

    /// A recording deleted while the list still draws its old rows (its other section's row in the grouped view, a
    /// delete by sync) is drawn as nothing: every read of a deleted model traps.
    @ViewBuilder private func row(_ entry: Entry, tags: [Tag], byID: [UUID: Tag], shareIndex: SharingIndex?) -> some View {
        if GoneModels.isGone(entry.recording) {
            Color.clear.frame(height: 0).plainRow()
        } else {
            liveRow(entry, tags: tags, byID: byID, shareIndex: shareIndex)
        }
    }

    private func liveRow(_ entry: Entry, tags: [Tag], byID: [UUID: Tag], shareIndex: SharingIndex?) -> some View {
        let recording = entry.recording
        let i = entry.index
        let rowTags = recording.tags(resolvingIn: byID)
        let status = LibraryRowStatus.make(stage: recording.stage, queueReason: recording.queueReason,
                                           hasUnseenResult: recording.hasUnseenResult,
                                           snapshot: env.monitor.snapshot(for: recording.id),
                                           setupFailed: env.models.hasFailed)
        let keyword = rowKeyword
        return RecordingRow(recording: recording, index: i, tags: rowTags, status: status, metrics: .phone,
                            keyword: keyword,
                            sharedWith: SharingAsks.sharedNames(shareIndex, recordingID: recording.id),
                            onTagTap: { id in
                                if isSearchPresented { query.add(.tag(id)) } else { query.filter = .tag(id) }
                            },
                            onOpen: { open(recording, keyword: keyword) })
            .recordingRowActions(recording: recording, tags: rowTags, allTags: tags,
                                 onRename: { rename(recording) },
                                 onTagsPicker: { tagPicker = TagPickerRequest(mode: .apply(recordingID: recording.id)) },
                                 onDelete: { pendingDelete = PendingDelete(id: recording.id, entryID: entry.id) },
                                 onShareWith: {
                                     shareRequest = ShareRequest(target: .recording(recording.id),
                                                                 title: recording.displayTitle)
                                 },
                                 onError: show)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(DS.Colour.divider)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 20 }
            // Hairlines only between rows: none above the first or under the last.
            .listRowSeparator(entry.isFirst ? .hidden : .automatic, edges: .top)
            .listRowSeparator(entry.isLast ? .hidden : .automatic, edges: .bottom)
            .modifier(RowSwipeActions(isEnabled: !voiceOverEnabled && !switchControlEnabled) {
                if recording.stage != .capturing {
                    Button(role: .destructive) {
                        pendingDelete = PendingDelete(id: recording.id, entryID: entry.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .tint(DS.Colour.destructive)
                    .accessibilityIdentifier(AX.Library.cardDelete(i))
                    Button {
                        tagPicker = TagPickerRequest(mode: .apply(recordingID: recording.id))
                    } label: {
                        Label("Tags", systemImage: "face.smiling")
                    }
                    .tint(DS.Colour.ink)
                    .accessibilityIdentifier(AX.Library.cardTags(i))
                }
            })
            // On the row that asked, so the iOS 27 popover points at the row being deleted (not the top of the list).
            .confirmationDialog(env.copy.deleteRecordingTitle,
                                isPresented: Binding(get: { pendingDelete?.entryID == entry.id },
                                                     set: { if !$0, pendingDelete?.entryID == entry.id { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) { delete(recording.id) }
                    .accessibilityIdentifier(AX.Library.deleteConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                // The people who lose their copy of it (`sharing-ui.md` "Removals that ask").
                // Read only for the row that asks, not on every row's redraw.
                Text(env.copy.deleteRecordingMessage
                     + (pendingDelete?.entryID == entry.id ? SharingAsks.deleteSuffix(env, recordingIDs: [recording.id]) : ""))
            }
    }

    // MARK: Empty and no-result states

    /// No recordings: the two lines, centred (`centredEmptyText`); while setup runs (or failed) the full setup card
    /// first, with the lines under it, so the first-run screen shows what is happening without losing any space.
    @ViewBuilder private var emptyLibrary: some View {
        if showsSetupCardWhenEmpty {
            VStack(spacing: 28) {
                ModelsCard(style: .full, waitingCount: ModelsCard.waitingCount(recordings))
                // The card already says "You can record now": the hint would say it twice.
                emptyText(withHint: false)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .plainRow()
        }
    }

    private var showsSetupCardWhenEmpty: Bool { env.isLaunched && ModelsCard.isShown(env.models) }

    /// The two empty lines, centred in the list area (above the dock), when no setup card leads them.
    @ViewBuilder private var centredEmptyText: some View {
        if recordings.isEmpty, !showsSetupCardWhenEmpty {
            emptyText(withHint: true)
                .padding(.bottom, 80)
                .transition(.opacity)
        }
    }

    private func emptyText(withHint: Bool) -> some View {
        VStack(spacing: 6) {
            Text("No recordings yet")
                .font(DS.Typo.listTitle)
                .foregroundStyle(DS.Colour.ink)
            if withHint {
                Text(DeviceCopy().libraryEmptyHint)
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 300)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AX.Library.emptyState)
    }

    private var noResults: some View {
        VStack(spacing: 6) {
            Text("Nothing here")
                .font(DS.Typo.listTitle)
                .foregroundStyle(DS.Colour.ink)
            Text(noResultsMessage)
                .font(DS.Typo.listBody)
                .foregroundStyle(DS.Colour.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 48)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AX.Library.noResults)
    }

    private var noResultsMessage: String {
        if !listQuery.normalisedSearch.isEmpty {
            return "Nothing found for “\(appliedKeyword.trimmingCharacters(in: .whitespaces))”."
        }
        if let id = selectedTag { return DeviceCopy().emptyTag(tagsByID[id]?.title ?? "") }
        return ""
    }

    // MARK: Bottom: status slot and dock

    private var bottomBar: some View {
        VStack(spacing: 10) {
            statusSlot
            // iOS 27 puts the active search field at the bottom with its own close button, so the dock steps aside
            // for the whole search (not only while the keyboard is up): one close control, no second row of buttons.
            if !isSearchPresented {
                dockRow.transition(.opacity)
            }
        }
        .padding(.bottom, 4)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy, value: slotStatus)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy, value: showsAlwaysOnPill)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy, value: isSearchPresented)
    }

    private var dockRow: some View {
        let minimised = recordingMinimised
        return ControlDock {
            searchButton
            Group {
                // The key morphs into the strip; under Reduce Motion they only crossfade (spec 4.1.4), so the
                // matched glass id that makes the morph is left off.
                if minimised {
                    DockLiveStrip()
                        .modifier(MatchedGlass(id: "recordKey", namespace: dock, isOn: !reduceMotion))
                        .transition(.opacity)
                } else {
                    recordKey
                        .modifier(MatchedGlass(id: "recordKey", namespace: dock, isOn: !reduceMotion))
                        .transition(.opacity)
                }
            }
            GlassCircleButton(systemImage: "person.2", size: .large, accessibilityLabel: "Voices") {
                router.path.append(.voices)
            }
            .accessibilityIdentifier(AX.Library.voicesButton)
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.85),
                   value: minimised)
    }

    /// Search opens the search field with the keyboard up; the field's own close button ends the search.
    private var searchButton: some View {
        GlassCircleButton(systemImage: "magnifyingglass", size: .large, accessibilityLabel: "Search") {
            beginSearch()
            isSearchPresented = true
            Task { @MainActor in
                await Task.yield()
                searchFocused = true
            }
        }
        .accessibilityIdentifier(AX.Library.searchButton)
    }

    /// The idle key: a tap records (with the key's pressed look and touch-down haptic), touch and hold opens its menu
    /// (`RecordKey.longPressMenu`).
    private var recordKey: some View {
        RecordKey(mode: isStarting ? .starting : .idle, levels: nil,
                  label: isStarting ? "Starting recording" : "Start recording") { record() }
            .longPressMenu { keyMenu.tint(DS.Colour.ink) }
            // Menu glyphs in ink (the key draws its own colours).
            .tint(DS.Colour.ink)
            .accessibilityIdentifier(AX.Library.recordButton)
    }

    /// Touch and hold the record key (§4.1.6): Import, Language, Always-on. A single tap always records.
    @ViewBuilder private var keyMenu: some View {
        @Bindable var settings = env.settings
        Button("Import audio file…", systemImage: "square.and.arrow.down") { isImporterPresented = true }
            .disabled(isImporting)
            .accessibilityIdentifier(AX.Library.KeyMenu.importAudio)
        Menu {
            Picker("Language", selection: $settings.language) {
                Text("Automatic").tag(LanguageHint.automatic)
                ForEach(Languages.parakeetV3, id: \.code) { Text($0.name).tag(LanguageHint.language($0.code)) }
            }
        } label: {
            Label("Language", systemImage: "globe")
        }
        .accessibilityIdentifier(AX.Library.KeyMenu.language)
        if offersAlwaysOn {
            Button("Always-on listening…", systemImage: "ear") { turnOnAlwaysOn() }
                .accessibilityIdentifier(AX.Library.KeyMenu.alwaysOn)
        }
    }

    // MARK: Status slot

    /// Always-on's pill shows while the setting is on and no recording runs (a running recording pauses always-on,
    /// and the record key's live strip says so).
    private var showsAlwaysOnPill: Bool { env.settings.alwaysOn && !env.recorder.isActive }

    private var slotStatus: LibraryStatus? {
        let status = env.settings.syncEnabled ? env.sync?.status : nil
        return LibraryStatusSlot.resolve(
            libraryIsEmpty: recordings.isEmpty, setupFailed: env.models.hasFailed,
            settingUp: env.isLaunched && env.models.setupCard != .hidden, setupPercent: nil,
            isImporting: isImporting, syncStatus: status,
            hasSyncQuestion: status.flatMap(SyncQuestion.init) != nil, recordingMinimised: recordingMinimised)
    }

    @ViewBuilder private var statusSlot: some View {
        let status = slotStatus
        let pill = showsAlwaysOnPill && !recordingMinimised
        if pill || status != nil {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if pill {
                        AlwaysOnPill(isPanelPresented: $isShowingAlwaysOnPanel)
                    }
                    if let status { capsule(status) }
                }
                .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Library.statusSlot)
            .transition(.opacity)
        }
    }

    @ViewBuilder private func capsule(_ status: LibraryStatus) -> some View {
        switch status {
        case .setupFailed:
            StatusCapsule(leading: .symbol("exclamationmark.triangle", DS.Colour.destructive), title: status.title) {
                isShowingSetup = true
            }
            .accessibilityHint("Shows the speech models")
            .accessibilityIdentifier(AX.Library.modelsCard)
        case .settingUp:
            SetupCapsule { isShowingSetup = true }
                .accessibilityIdentifier(AX.Library.modelsCard)
        case .importing:
            StatusCapsule(leading: .spinner, title: status.title, action: nil)
                .accessibilityIdentifier(AX.Library.importing)
        case .syncPaused, .syncQuestion:
            StatusCapsule(leading: .symbol("exclamationmark.icloud", DS.Colour.warningText), title: status.title) {
                openSyncTrouble()
            }
            .accessibilityIdentifier(AX.Library.syncCapsule)
        }
    }

    private var setupSheet: some View {
        NavigationStack {
            ScrollView {
                ModelsCard(style: .full, waitingCount: ModelsCard.waitingCount(recordings), framed: false)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
            }
            .navigationTitle("Speech models")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { isShowingSetup = false }
                }
            }
        }
        .presentationDetents([.medium])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Library.setupSheet)
    }

    // MARK: Actions

    /// Always-on is off and could run here (§2.1.2): offered in the title menu and the key's menu.
    private var offersAlwaysOn: Bool {
        !env.settings.alwaysOn && env.alwaysOn.mayChangeSetting && !env.alwaysOn.status.isUnavailable
    }

    /// The consent sheet the first time (Not Now and Esc leave it off, Return never turns it on); after that, on.
    private func turnOnAlwaysOn() {
        guard env.alwaysOn.mayChangeSetting else { return }
        if env.settings.alwaysOnConsentShown {
            Task { await env.alwaysOn.enable() }
        } else {
            isShowingAlwaysOnConsent = true
        }
    }

    private func openSyncTrouble() {
        if let status = env.sync?.status, let question = SyncQuestion(status) {
            syncQuestion = question
        } else {
            router.path.append(.settingsPage(.icloud))
        }
    }

    /// Opens the transcript; with a search keyword Find in transcript will find (fillers hidden or not, as the row's
    /// excerpt), Find shows the keyword at its first match (round 3); otherwise the transcript just opens.
    private func open(_ recording: Recording, keyword: String = "") {
        if recording.stage == .capturing {
            if env.recorder.recordingID == recording.id { router.isRecordingPresented = true }
            return
        }
        if !keyword.isEmpty,
           KeywordExcerptCache.shared.findWillMatch(recording, keyword: keyword, hideFillers: env.settings.removeFillers) {
            TranscriptCommands.openWithFind(recordingID: recording.id, text: keyword)
        }
        router.showTranscript(recording.id)
    }

    // MARK: Search (round 3)

    /// The chip bar's tag carries into the search as a Tag chip; the chip bar's own choice comes back afterwards.
    private func beginSearch() {
        filterBeforeSearch = query.filter
        if case .tag(let id) = query.filter {
            query.filter = .all
            query.selectedTagIDs = [id]
        }
    }

    /// Leaving search puts the Library back as it was: no filters, no keyword, the chip bar's choice.
    private func endSearch() {
        searchFocused = false
        query.clearAll()
        fieldText = ""
        let before = filterBeforeSearch
        if case .tag(let id) = before, tagsByID[id] == nil { query.filter = .all } else { query.filter = before }
        appliedKeyword = ""
        suggestionsDismissedFor = nil
    }

    private func record() {
        if env.recorder.isActive { router.isRecordingPresented = true; return }
        guard !isStarting else { return }
        isStarting = true
        env.player.stop()
        Task {
            defer { isStarting = false }
            do {
                try await env.recorder.start()
                startCount += 1
                router.isRecordingPresented = true
            } catch EngineError.microphoneDenied {
                refusedCount += 1
                isShowingMicDenied = true
            } catch {
                refusedCount += 1
                alert = LibraryAlert(title: "Can't record", message: LibraryErrors.message(for: error))
            }
        }
    }

    private func runImport(from source: URL) async {
        isImporting = true
        defer { isImporting = false }
        do {
            let id = try await importAudio(from: source, env: env)
            router.showTranscript(id)
        } catch {
            alert = LibraryAlert(title: "Couldn't import", message: LibraryErrors.message(for: error))
        }
    }

    /// Rename… (round 2, D1): opens the transcript and turns its title into a field in place, all selected, as a tap
    /// on the title does. The alert stays only for a recording being captured (it opens the recording screen, which
    /// has no title) or a transcript that never appears.
    private func rename(_ recording: Recording) {
        let id = recording.id
        let fallback = Renaming(id: id, title: recording.title ?? "", autoTitle: recording.autoTitle,
                                dateTitle: DisplayFormat.cardDate(recording.createdAt))
        guard recording.stage != .capturing else { renaming = fallback; return }
        router.showTranscript(id)
        Task { @MainActor in
            // After the push has settled, so the navigation bar's field is in the window and can take the focus.
            for attempt in 0..<40 {
                try? await Task.sleep(for: .milliseconds(attempt == 0 ? 450 : 50))
                if TranscriptCommands.requestRename(recordingID: id) { return }
            }
            renaming = fallback
        }
    }

    private func saveRename() {
        guard let renaming else { return }
        let title = renaming.title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.renaming = nil
        do { try env.store.rename(id: renaming.id, title: title.isEmpty ? nil : title) } catch { show(error) }
    }

    private func delete(_ id: UUID) {
        pendingDelete = nil
        let fileName = recordings.first { $0.id == id }?.audioFileName
        Task {
            do { try await env.deleteRecording(id, audioFileName: fileName) } catch { show(error) }
        }
    }

    private func show(_ error: Error) {
        alert = LibraryAlert(title: "Something went wrong", message: LibraryErrors.message(for: error))
    }
}

// MARK: - Helpers

extension AppEnvironment {
    /// The Library's delete: the player stops if it holds this recording's audio, processing is cancelled, then the
    /// row, its speakers and its audio go (`LibraryStoring.delete`). Always-on's toast Delete uses it too.
    func deleteRecording(_ id: UUID, audioFileName: String?) async throws {
        if let audioFileName, player.loadedURL == paths.audioURL(fileName: audioFileName) { player.stop() }
        await coordinator.cancel(id)
        try store.delete(id: id)
    }

    /// `deleteRecording(_:audioFileName:)`, reading the audio file's name from the store.
    func deleteRecording(_ id: UUID) async throws {
        var descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        let fileName = try? container.mainContext.fetch(descriptor).first?.audioFileName
        try await deleteRecording(id, audioFileName: fileName)
    }
}

/// The record key's place in the dock while a recording runs with its screen minimised (§2.1.6): the red live strip
/// (bars, elapsed, chevron); a tap shows the recording again. Its own view, so only it redraws with the elapsed time.
private struct DockLiveStrip: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router

    var body: some View {
        let recorder = env.recorder
        let paused: Bool = { if case .paused = recorder.state { true } else { false } }()
        LiveStrip(size: .dock, isPaused: paused, elapsed: DisplayFormat.duration(recorder.elapsed),
                  spokenElapsed: DisplayFormat.spokenDuration(recorder.elapsed), levels: recorder,
                  onShow: { router.presentRecording() }, onStop: nil)
            .accessibilityHint("Returns to the recording")
            .accessibilityIdentifier(AX.Library.recordingPill)
    }
}

/// `glassEffectID` only while `isOn`; otherwise the glass shapes have no match and only crossfade.
private struct MatchedGlass: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn {
            content.glassEffectID(id, in: namespace)
        } else {
            content.glassEffectTransition(.identity)
        }
    }
}

/// A row's swipes: Delete and Tags trailing. Left off while VoiceOver or Switch Control runs: UIKit exposes swipe
/// actions as custom actions too, twice over, beside the row summary's own three (Tags…, Copy transcript, Delete).
private struct RowSwipeActions<Trailing: View>: ViewModifier {
    let isEnabled: Bool
    @ViewBuilder let trailing: () -> Trailing

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .swipeActions(edge: .trailing, allowsFullSwipe: false, content: trailing)
        } else {
            content
        }
    }
}

/// The record key's haptics (§4.1.9): `.start` when a recording begins, `.error` when a start is refused. The
/// touch-down impact is the key's own.
private struct RecordHaptics: ViewModifier {
    let started: Int
    let refused: Int

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .sensoryFeedback(.start, trigger: started)
            .sensoryFeedback(.error, trigger: refused)
        #else
        content
        #endif
    }
}

/// "Getting ready · 60%": the setup's progress in the status slot, on a timer of its own (the model manager never
/// ticks). A tap opens the setup sheet.
private struct SetupCapsule: View {
    let action: () -> Void
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let models = env.models
        TimelineView(.periodic(from: .now, by: reduceMotion || env.config.uiTesting ? 1 : 0.5)) { _ in
            let snapshot = models.setupSnapshot(at: models.uptime())
            let percent = snapshot.fraction > 0 ? Int((snapshot.fraction * 100).rounded()) : nil
            StatusCapsule(leading: .progress(percent == nil ? nil : snapshot.fraction),
                          title: LibraryStatus.settingUp(percent: percent).title, action: action)
                .accessibilityHint("Shows the speech model setup")
        }
    }
}

/// Always-on on the Library: the panel the pill opens (a sheet), and the toast after a save or a Keep going part,
/// which the panel shows itself while it is open. Open goes to the saved recording's transcript.
private struct AlwaysOnLibraryPresentation: ViewModifier {
    @Binding var isPanelPresented: Bool
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPanelPresented) {
                AlwaysOnPanel(onOpen: { router.showTranscript($0, replacingPath: true) })
            }
            .alwaysOnToast(isSuppressed: isPanelPresented, onOpen: { router.showTranscript($0, replacingPath: true) })
    }
}

/// While searching, in the chip bar's place: the filter row, then up to five suggestions for the typed words. (On iOS
/// 27 the field itself sits at the bottom, over the keyboard.)
///
/// Its own view with its own queries, equal across the Library's redraws (`.equatable()`): it builds the menus' lists
/// (`SearchContext`) only when the people, tags, recordings or chips change, never when the applied keyword or anything
/// else of the Library's does, and never per keystroke (only `PhoneSearchSuggestions` and the filter row's Clear read
/// the live text).
private struct PhoneSearchBar: View, Equatable {
    @Binding var query: LibraryQuery
    @Binding var text: String
    @Binding var dismissedFor: String?

    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var recordings: [Recording]
    @Query private var tagModels: [Tag]
    @Query private var profiles: [VoiceProfile]

    /// No values of its own: only its queries and the bindings it reads redraw it.
    static func == (a: PhoneSearchBar, b: PhoneSearchBar) -> Bool { true }

    var body: some View {
        let context = SearchContext(profiles: profiles, tags: tagModels, recordings: recordings, now: env.clock.now)
        VStack(spacing: 0) {
            SearchFilterRow(query: $query, keyword: $text, context: context)
            PhoneSearchSuggestions(context: context, query: query, text: $text, dismissedFor: $dismissedFor) { suggestion in
                withAnimation(reduceMotion ? nil : .snappy) { query.accept(suggestion, text: &text) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}

/// Up to five suggestions for the field's live text, under the filter row. Its own view: it alone redraws as the text
/// changes.
private struct PhoneSearchSuggestions: View {
    let context: SearchContext
    let query: LibraryQuery
    @Binding var text: String
    /// Return was pressed on this text: its suggestions stay hidden until the text changes.
    @Binding var dismissedFor: String?
    let onChoose: (SearchSuggestion) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let suggestions = dismissedFor == text ? [] : context.suggestions(for: text, in: query)
        VStack(spacing: 0) {
            if !suggestions.isEmpty {
                SearchSuggestionList(suggestions: suggestions, onChoose: onChoose)
                    .padding(.bottom, 4)
                    .background(DS.Colour.ground)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(DS.Colour.divider).frame(height: 0.5)
                    }
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: suggestions.map(\.id))
    }
}

/// `.searchable` only while the dock's Search has it open: the drawer field shows at the top only then.
private struct LibrarySearch: ViewModifier {
    let isActive: Bool
    @Binding var text: String
    @Binding var isPresented: Bool
    var focused: FocusState<Bool>.Binding
    /// Return: the typed words stay a search keyword (the suggestions hide).
    var onSubmit: () -> Void = {}

    func body(content: Content) -> some View {
        if isActive {
            content
                .searchable(text: $text, isPresented: $isPresented, placement: .librarySearch, prompt: SearchCopy.fieldPrompt)
                .searchFocused(focused)
                .onSubmit(of: .search) { onSubmit() }
        } else {
            content
        }
    }
}

private extension View {
    /// A clear, separator-less List row with no insets of its own.
    func plainRow() -> some View {
        self
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// Pull down to fetch from iCloud now, only while sync is on (otherwise the list has nothing to refresh).
private struct PullToSync: ViewModifier {
    @Environment(AppEnvironment.self) private var env

    func body(content: Content) -> some View {
        if let sync = env.sync, env.settings.syncEnabled, !env.config.uiTesting {
            content.refreshable { await sync.refreshNow() }
        } else {
            content
        }
    }
}
