import Combine
import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UniformTypeIdentifiers

/// The Mac home's left column (board A2-Mac; `home-timeline.md` "Mac home as built"), 384 wide: the space switcher
/// with the ⋯ menu, the Now card, the timeline, and at the bottom over a fade the record control and the privacy
/// footer.
///
/// The timeline is the user's recordings and, under All, the copies shared with them (read where they are in
/// `Sharing.store`, never copied), narrowed by the header's search and the switcher's space (`MacHomeModel`), under
/// relative date headings (`TimelineDateSections`). A click on a row selects it and the pane on the right shows it. It
/// keeps the old list's keys: ↑ and ↓ move the selection (a recording still being captured is passed over), ⌫ asks to
/// delete it, and audio files dropped on the column are imported. A row dropped on a space's name in the switcher is
/// filed in that space by hand.
///
/// What it draws is made only when something it is made from changes (`ContentKey`: a library save, the day, the
/// search and the space, the shared copies), not on every draw (smooth scrolling, 2026-12-17; `home-scroll.md`).
struct MacTimelineColumn: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacSelection.self) private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var folders: [Folder]
    @Query private var profiles: [VoiceProfile]
    @State private var home = MacHomeState.shared
    @FocusState private var listFocused: Bool
    @State private var isDropTargeted = false
    /// The shared copies with their transcripts decoded, for a keyword search; rebuilt when `Sharing.store` changes
    /// while words are typed, never per keystroke.
    @State private var searchableShared: [SearchSharedCopy] = []
    /// Bumped each time `searchableShared` is made again, for the content's key.
    @State private var searchableSharedBuilds = 0
    /// What the column draws, kept until its key changes.
    @State private var contentCache = LibraryViewCache<ContentKey, Content>()
    /// Saves of the library's context, counted a turn of the main queue later (the `@Query` arrays then hold them).
    @State private var librarySaves = 0
    /// Bumped at midnight, so the headings move on with the day.
    @State private var dayChanges = 0
    @State private var importError: String?
    /// The row whose delete asks (⌫ or its menu's Delete…); the dialog is `MacTimelineActions`'.
    @State private var actions = MacTimelineActions()

    var body: some View {
        let content = timeline()
        VStack(spacing: 0) {
            switcherRow
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        NowCardView()
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)
                        // An empty library while the speech models get ready or failed to load: the full setup
                        // card (the Now card shows setup only with recordings). Moved from the old list at the swap.
                        if recordings.isEmpty, ModelsCard.isShown(env.models) {
                            ModelsCard()
                                .padding(.horizontal, 12)
                                .padding(.bottom, 8)
                        }
                        if let empty = content.empty {
                            emptyView(empty)
                        } else {
                            sectionsView(content)
                        }
                    }
                    .padding(.bottom, 132)
                }
                .scrollEdgeEffectStyle(.soft, for: .bottom)
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onMoveCommand { direction in move(direction, order: content.order, skipping: content.capturing, proxy: proxy) }
                .onDeleteCommand { askDelete() }
            }
        }
        .overlay(alignment: .bottom) { MacHomeRecordArea() }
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
            Task { await runImport(audio) }
            return true
        } isTargeted: { isDropTargeted = $0 }
        .modifier(MacTimelineActionsHost(actions: actions))
        .alert("Couldn't import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacHome.column)
        .onChange(of: selection.listFocusRequest) { listFocused = true }
        // Every save of the library (here, by processing or by sync) makes the content again, and a recording deleted
        // here or by sync leaves the selection. The next turn of the main queue, so the `@Query` arrays hold the save.
        // (Until 2026-12-17 this compared every recording's id on every draw.)
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave, object: env.store.context)
            .receive(on: DispatchQueue.main)) { _ in
            librarySaves &+= 1
            if let id = selection.recording, env.libraryRecording(id) == nil { selection.recording = nil }
            if let id = selection.tagPickerRequest, env.libraryRecording(id) == nil { selection.tagPickerRequest = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: DispatchQueue.main)) { _ in dayChanges &+= 1 }
        // A shared copy that went (withdrawn, Stop Receiving, another account) is deselected; the pane then says so
        // (`SharingNavigation.withdrawnHere`), else the home goes back to the user's own recordings.
        .onChange(of: env.sharedWithMe?.revision) { _, _ in
            guard let owner = selection.sidebar.sharedOwnerKey else { return }
            if let key = selection.sharedCopy, env.sharedWithMe?.copy(key: key) == nil { selection.sharedCopy = nil }
            let owners = Set(env.sharedWithMe?.senders().map(\.ownerKey) ?? [])
            if !owners.contains(owner), SharingNavigation.shared.withdrawnHere?.ownerKey != owner {
                selection.sidebar = .all
            }
        }
        // ⌘T with no transcript showing it: the row's tag picker (`MacTimelineRow`) needs the row on screen.
        .onChange(of: selection.tagPickerRequest) { _, id in
            guard let id, !content.order.contains(.recording(id)) else { return }
            home.clearSearch()
            env.settings.selectedSpaceID = nil
        }
        .task(id: SharedSearchKey(revision: env.sharedWithMe?.revision ?? -1,
                                  searching: !home.query.library.normalisedSearch.isEmpty)) {
            rebuildSearchableShared()
        }
        // A tag chosen on a transcript's chip (`Router.libraryTagRequest`) filters the timeline by it.
        .onChange(of: router.libraryTagRequest) { _, id in
            guard let id else { return }
            router.libraryTagRequest = nil
            home.query.add(.library(.tag(id)))
            home.show(.recordings)
        }
    }

    // MARK: The switcher row

    /// The switcher and the ⋯ menu. With no spaces the switcher shows All and "+" (it was hidden until 2026-12-18, so
    /// spaces could only be found in the ⋯ menu); it holds the space options (Edit, a name's menu).
    private var switcherRow: some View {
        let known = Set(folders.lazy.filter { $0.isSpace }.map(\.id))
        return HStack(spacing: 8) {
            SpaceSwitcherView(showsNewButton: true, onNew: { home.newSpaceRequested = true },
                              onEdit: { home.manageSpacesRequested = true },
                              hasRecordingInNoSpace: Spaces.anyInNoSpace(recordings.lazy.map(\.spaceID), known: known),
                              itemDrop: SpaceSwitcher.ItemDrop(for: RecordingDragItem.self) { space, dropped in
                                  file(dropped.map(\.id), into: space.id)
                              })
            Spacer(minLength: 0)
            moreMenu
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    /// Rows dropped on a space's name in the switcher are filed there by hand (`setSpace(_:for:byHand: true)`, as Move
    /// to Space ▸), each once; ids no longer in the library are passed over.
    private func file(_ ids: [UUID], into spaceID: UUID) -> Bool {
        let known = Set(recordings.map(\.id))
        let filed = MacHomeModel.dropped(ids, known: known)
        for id in filed { actions.move(id, to: spaceID, env: env) }
        return !filed.isEmpty
    }

    private var moreMenu: some View {
        Menu {
            Button("Import Audio File…", systemImage: "square.and.arrow.down") { selection.importRequested = true }
                .accessibilityIdentifier(AX.MacHome.moreImport)
            if AlwaysOnMenuItem.isOffered(env) {
                Button(AlwaysOnMenuItem.title, systemImage: "ear") { AlwaysOnMenuItem.choose(env: env, selection: selection) }
                    .accessibilityIdentifier(AX.MacHome.moreAlwaysOn)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .tint(DS.Colour.ink)
        .help("More")
        .accessibilityLabel("More")
        .accessibilityIdentifier(AX.MacHome.more)
    }

    // MARK: Building the timeline

    /// What the column draws, built in one pass from the store, `Sharing.store`, the search and the switcher.
    private struct Content {
        var sections: [TimelineSection]
        var empty: MacHomeEmpty?
        var order: [MacHomeSelectable]
        var capturing: Set<MacHomeSelectable>
        var recordingsByID: [UUID: Recording]
        var tagsByID: [UUID: Folder]
        var spaces: [SpaceItem]
        /// Each row's place counted across sections, by section.
        var firstIndexes: [Int]
        /// While words are typed, the shared copies with their transcripts by key, for a shared row's excerpt.
        var sharedSearch: [String: SearchSharedCopy]
    }

    /// What `Content` is made from besides the queries' rows: when it is equal, the kept content is drawn.
    private struct ContentKey: Equatable {
        var saves: Int
        var recordings: Int
        var folders: Int
        var profiles: Int
        /// The start of today (the headings and When are relative to it).
        var day: Date
        var locale: String
        var query: SearchTabQuery
        /// The switcher's space as chosen (`Spaces.validSelection` checks it against the spaces when it is made).
        var selection: SpaceSelection
        var sharedRevision: Int
        var searchableShared: Int
    }

    private func timeline() -> Content {
        _ = dayChanges
        let now = env.clock.now
        let key = ContentKey(saves: librarySaves, recordings: recordings.count, folders: folders.count,
                             profiles: profiles.count, day: TimelineModel.calendar().startOfDay(for: now),
                             locale: Locale.current.identifier, query: home.query,
                             selection: env.settings.spaceSelection,
                             sharedRevision: env.sharedWithMe?.revision ?? -1,
                             searchableShared: searchableSharedBuilds)
        return contentCache.value(for: key) { makeTimeline(now: now) }
    }

    private func makeTimeline(now: Date) -> Content {
        let environment = SearchEnvironment(now: now)
        let spaces = Spaces.items(folders)
        let selection = Spaces.validSelection(env.settings.spaceSelection, in: spaces)
        let selectedSpace = selection.spaceID
        let noSpace = selection == .noSpace
        let query = MacHomeModel.query(home.query, selectedSpace: selectedSpace)
        let spaceNames = Dictionary(spaces.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let tags = folders.filter { !$0.isSpace }
        let tagsByID = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let profileNames = Dictionary(profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })

        let matched = recordings.filter { !GoneModels.isGone($0) }
        var ownMatched = query.ownResults(matched, tags: tags, profiles: profiles, spaceNames: spaceNames,
                                          environment: environment)
        // No space: the recordings in none (a space that is not here counts as none), and no shared copy.
        if noSpace { ownMatched = ownMatched.filter { $0.spaceID.map { spaceNames[$0] == nil } ?? true } }
        let own = ownMatched.map { MacHomeModel.recording($0, tagsByID: tagsByID, profileNames: profileNames) }
        let shared = noSpace ? [] : query.sharedResults(sharedCopies(searching: !query.library.normalisedSearch.isEmpty),
                                                        environment: environment)
        let senderSlots = shared.isEmpty ? [:] : TimelineSenderColours.slots(env: env, profiles: profiles)
        let sections = MacHomeModel.sections(own: own, shared: shared, query: query, selectedSpace: selectedSpace,
                                             noSpace: noSpace, spaceNames: spaceNames,
                                             now: now, calendar: TimelineModel.calendar(), locale: .current,
                                             senderSlots: senderSlots)
        let rowCount = sections.reduce(0) { $0 + $1.count }
        let people = SearchTabModel.people(profiles, environment: environment).map(\.person)
        let chips = query.chips(spaces: spaces, people: people,
                                tags: SearchTabModel.tags(folders, recordings: recordings),
                                senders: SearchSender.make(env.sharedWithMe?.sections() ?? []),
                                environment: environment)
        let empty = MacHomeModel.empty(rowCount: rowCount, query: query, selectedSpace: selectedSpace,
                                       noSpace: noSpace, spaceName: selectedSpace.flatMap { spaceNames[$0] }, chips: chips)
        let byID = Dictionary(ownMatched.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let capturing = Set(ownMatched.filter { $0.stage == .capturing }.map { MacHomeSelectable.recording($0.id) })
        let searching = !query.library.normalisedSearch.isEmpty
        let sharedSearch = searching ? Dictionary(searchableShared.map { ($0.item.key, $0) },
                                                  uniquingKeysWith: { a, _ in a }) : [:]
        return Content(sections: sections, empty: empty, order: MacHomeModel.order(sections), capturing: capturing,
                       recordingsByID: byID, tagsByID: tagsByID, spaces: spaces,
                       firstIndexes: Self.firstIndexes(sections), sharedSearch: sharedSearch)
    }

    /// The shared copies: with words typed, the cached copies with their transcripts (so the words find them); else the
    /// list's items alone, which decode nothing.
    private func sharedCopies(searching: Bool) -> [SearchSharedCopy] {
        guard let shared = env.sharedWithMe else { return [] }
        if searching { return searchableShared }
        return shared.sections().flatMap { section in
            section.items.map { SearchSharedCopy(item: $0, senderName: section.name) }
        }
    }

    private struct SharedSearchKey: Equatable { let revision: Int; let searching: Bool }

    private func rebuildSearchableShared() {
        guard let shared = env.sharedWithMe, !home.query.library.normalisedSearch.isEmpty else {
            if !searchableShared.isEmpty {
                searchableShared = []
                searchableSharedBuilds &+= 1
            }
            return
        }
        searchableShared = SearchSharedCopy.make(shared.sections(), copies: shared.copies())
        searchableSharedBuilds &+= 1
    }

    // MARK: Sections and rows

    @ViewBuilder private func sectionsView(_ content: Content) -> some View {
        let keyword = home.query.library.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstIndex = content.firstIndexes
        // Who each own recording is shared with, for its row's VoiceOver summary (`sharing-ui.md` "Markers"): the
        // owner's cached index, read once for the whole timeline (it moves with the coordinator's `revision`).
        let shareIndex = env.sync?.sharing?.index()
        // While words are typed, the copies with their transcripts (built when `Sharing.store` changes), for a shared
        // row's excerpt.
        let sharedSearch = keyword.isEmpty ? [:] : content.sharedSearch
        LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
            ForEach(Array(content.sections.enumerated()), id: \.element.id) { i, section in
                Section {
                    ForEach(Array(section.rows.enumerated()), id: \.element.id) { j, row in
                        let recordingID = Self.recordingID(row)
                        MacTimelineRow(row: row, index: firstIndex[i] + j,
                                       recording: recordingID.flatMap { content.recordingsByID[$0] },
                                       tagsByID: content.tagsByID, spaces: content.spaces, keyword: keyword,
                                       sharedWith: recordingID.map {
                                           SharingAsks.sharedNames(shareIndex, recordingID: $0)
                                       } ?? [],
                                       sharedSearch: Self.sharedKey(row).flatMap { sharedSearch[$0] },
                                       actions: actions,
                                       onOpen: { open(MacHomeSelectable(row.item)) })
                            .id(row.id)
                    }
                } header: {
                    heading(section, index: i)
                }
            }
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Home.timeline)
    }

    /// "Today" · "1", "Yesterday" · "3": every heading with its count. Sticky, on the ground.
    private func heading(_ section: TimelineSection, index i: Int) -> some View {
        SectionHeading(section.heading, trailing: "\(section.count)", id: AX.Home.section(i))
            .padding(.horizontal, 8)
            .padding(.top, i == 0 ? 4 : 14)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Colour.ground)
    }

    private func emptyView(_ empty: MacHomeEmpty) -> some View {
        let (title, message, kind): (String, String?, String) = switch empty {
        case .timeline(let state): (state.title, state.message, "empty")
        case .noResults(let line): (line, nil, "noResults")
        }
        return VStack(spacing: 10) {
            Text(title)
                .font(DS.Typo.listTitle)
                .foregroundStyle(kind == "empty" ? DS.Colour.ink : DS.Colour.secondary)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if kind == "noResults" {
                Button("Clear Search") { withAnimation(reduceMotion ? nil : .snappy) { home.clearSearch() } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier(AX.MacHome.timelineEmptyClear)
            }
        }
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
        .padding(.horizontal, 16)
        .macStateProbe(AX.MacHome.timelineEmpty + ".state", value: kind)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacHome.timelineEmpty)
        .accessibilityValue(kind)
    }

    private static func firstIndexes(_ sections: [TimelineSection]) -> [Int] {
        var out: [Int] = []
        var n = 0
        for s in sections { out.append(n); n += s.count }
        return out
    }

    private static func recordingID(_ row: TimelineRow) -> UUID? {
        if case .own(let r) = row.item { return r.id }
        return nil
    }

    private static func sharedKey(_ row: TimelineRow) -> String? {
        if case .shared(let item, _) = row.item { return item.key }
        return nil
    }

    // MARK: Selection and keys

    /// What is selected, as the timeline sees it.
    private var current: MacHomeSelectable? {
        if let owner = selection.sidebar.sharedOwnerKey, let key = selection.sharedCopy {
            return .shared(key: key, ownerKey: owner)
        }
        guard selection.sidebar.libraryFilter != nil else { return nil }
        return selection.recording.map { .recording($0) }
    }

    private func move(_ direction: MoveCommandDirection, order: [MacHomeSelectable], skipping: Set<MacHomeSelectable>,
                      proxy: ScrollViewProxy) {
        let step: Int
        switch direction {
        case .up: step = -1
        case .down: step = 1
        default: return
        }
        guard let next = MacHomeModel.step(from: current, in: order, by: step, skipping: skipping) else { return }
        open(next)
        switch next {
        case .recording(let id): proxy.scrollTo("recording:\(id.uuidString)")
        case .shared(let key, _): proxy.scrollTo("shared:\(key)")
        }
    }

    /// Selects a row: the pane shows it. A recording still being captured brings its Recording window forward instead;
    /// with words typed that Find will find, the transcript opens with Find showing them.
    private func open(_ item: MacHomeSelectable) {
        switch item {
        case .recording(let id):
            if env.recorder.recordingID == id, env.libraryRecording(id)?.stage == .capturing {
                router.presentRecording()
                return
            }
            openWithFindIfSearching(id)
            openAtSectionIfFiltered(id)
            selection.showLibraryRecording(id)
        case .shared(let key, let owner):
            selection.sidebar = .sharedFrom(owner)
            selection.sharedCopy = key
            env.sharedWithMe?.markSeen(key: key)
        }
        listFocused = true
    }

    private func openWithFindIfSearching(_ id: UUID) {
        let keyword = home.query.library.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty, selection.recording != id, let r = env.libraryRecording(id),
              KeywordExcerptCache.shared.findWillMatch(r, keyword: keyword, hideFillers: env.settings.removeFillers)
        else { return }
        TranscriptCommands.openWithFind(recordingID: id, text: keyword)
    }

    /// V13 (`tag-sections.md`): a recording found by a section's tag opens at that section.
    private func openAtSectionIfFiltered(_ id: UUID) {
        guard selection.recording != id, let r = env.libraryRecording(id),
              let start = r.openingSectionStart(forTags: home.query.library.selectedTagIDs) else { return }
        TranscriptCommands.openAtSection(recordingID: id, start: start)
    }

    /// ⌫: the selected recording's delete question (never a shared copy's, nor one being captured).
    private func askDelete() {
        guard selection.sidebar.libraryFilter != nil, let id = selection.recording,
              let r = env.libraryRecording(id), r.stage != .capturing else { return }
        actions.pendingDelete = id
    }

    // MARK: Import

    private func runImport(_ urls: [URL]) async {
        var lastID: UUID?
        for url in urls {
            do { lastID = try await importAudio(from: url, env: env) } catch {
                importError = LibraryErrors.message(for: error)
            }
        }
        if let lastID { selection.showLibraryRecording(lastID) }
    }

    private static func isAudio(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .audio) || type.conforms(to: .movie)
    }
}

// MARK: - The record control and footer

/// The bottom of the column (boards A2-Mac and P-Mac-People): over a fade, the record key (58 pt) beside "New
/// Recording" and the source ("Microphone and Mac audio ▾", the record menu: the sources, Import Audio…, Always-On
/// Listening…; `mac-audio.md`) in one glass capsule; while recording the live strip and stop button
/// (`MacLiveStripDock`) take its place. Under it the privacy footer, a button to Settings → iCloud (`SyncCopy.footer`).
/// The home's only record control since the swap (2026-12-16; the old `MacHomeRecordDock` and `MacRecordCapsule` went
/// with the old root). People puts it at the foot of its list with `drawsFade: false` (People draws the fade).
struct MacHomeRecordArea: View {
    /// Draws its own fade and room above and below (Recordings' column); People's foot draws its own.
    var drawsFade = true

    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if env.recorder.isActive {
                    MacLiveStripDock().transition(.blurReplace)
                } else {
                    control.transition(.blurReplace)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.3), value: env.recorder.isActive)
            footer
        }
        .padding(.top, drawsFade ? 28 : 0)
        .padding(.bottom, drawsFade ? 10 : 0)
        .frame(maxWidth: .infinity)
        .background {
            if drawsFade {
                LinearGradient(stops: [.init(color: DS.Colour.ground.opacity(0), location: 0),
                                       .init(color: DS.Colour.ground, location: 0.35)],
                               startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
        }
    }

    private var control: some View {
        let source = env.recordingSource
        let blocked = starter.isBlockedByDictation
        let mode: RecordKey.Mode = starter.isStarting ? .starting : (blocked ? .disabled : .idle)
        return GlassEffectContainer(spacing: 6) {
            HStack(spacing: 10) {
                RecordKey(mode: mode, size: .window, levels: nil, label: "Start recording",
                          action: { starter.start(origin: .recordControl) })
                    .longPressMenu { menuContent }
                    .help(blocked ? RecordingSourceCopy.recordDisabledWhileDictating : RecordingSourceCopy.recordHelp(source))
                    // The source it records from, as the capsule's words say it (`MacCallPromptRedesignTests`).
                    .accessibilityValue(RecordingSourceCopy.title(source))
                    .accessibilityIdentifier(AX.MacHome.recordControl)
                VStack(alignment: .leading, spacing: 1) {
                    Button { starter.start(origin: .recordControl) } label: {
                        Text("New Recording")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(DS.Colour.ink)
                    }
                    .buttonStyle(.plain)
                    .disabled(blocked)
                    .accessibilityIdentifier(AX.MacHome.newRecording)
                    if env.macAudioAvailable {
                        // The record menu, as the key's right-click: the sources, Import Audio…, Always-On.
                        Menu { menuContent } label: {
                            HStack(spacing: 3) {
                                Text(RecordingSourceCopy.title(source))
                                    .font(.system(size: 12))
                                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                            }
                            .foregroundStyle(DS.Colour.secondary)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .tint(DS.Colour.ink)
                        .disabled(blocked)
                        .help(RecordingSourceCopy.recordFromTitle)
                        .accessibilityLabel(RecordingSourceCopy.recordFromTitle)
                        .accessibilityValue(RecordingSourceCopy.title(source))
                        .accessibilityIdentifier(AX.MacHome.source)
                    }
                }
                .padding(.trailing, 14)
            }
            .padding(4)
            .glassEffect(.regular, in: .capsule)
        }
    }

    /// The sources, each choosing this Mac's setting and recording with it (as File → Record From).
    @ViewBuilder private var sourceItems: some View {
        let current = env.settings.recordingSource
        Section(RecordingSourceCopy.recordFromTitle) {
            ForEach(RecordSourceOrder.all, id: \.self) { option in
                Toggle(isOn: Binding(get: { current == option },
                                     // Any choice records, the current (checked) source too: a toggle's set
                                     // gets false for the checked one, which recorded nothing (G4).
                                     set: { _ in starter.record(from: option, origin: .recordControl) })) {
                    Label(RecordingSourceCopy.title(option), systemImage: RecordingSourceCopy.symbol(option))
                }
                .accessibilityIdentifier(AX.Mac.toolbarRecordSource(option.rawValue))
            }
        }
        .disabled(env.recorder.isActive)
    }

    /// The record menu (the key's right-click and the source words): the sources, Import, Always-On (as the old
    /// record control's).
    @ViewBuilder private var menuContent: some View {
        if env.macAudioAvailable {
            sourceItems
            Divider()
        }
        Button("Import Audio…") { selection.importRequested = true }
        if AlwaysOnMenuItem.isOffered(env) {
            Button(AlwaysOnMenuItem.title) { AlwaysOnMenuItem.choose(env: env, selection: selection) }
        }
    }

    private var footer: some View {
        let status = env.sync.map { env.settings.syncEnabled ? $0.status : .off } ?? .off
        let copy = env.copy
        let text = SyncCopy.footer(status, copy: DeviceCopy(platform: .mac, syncOn: copy.syncOn,
                                                            cloudCopyKept: copy.cloudCopyKept, claudeOn: copy.claudeOn))
        return Button {
            navigator.tab = .icloud
            openSettings()
        } label: {
            Text(text)
                .font(DS.Typo.caption)
                .foregroundStyle(status.isPaused ? DS.Colour.warningText : DS.Colour.secondary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minHeight: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("iCloud settings")
        .accessibilityHint("Opens Settings, iCloud")
        .accessibilityIdentifier(AX.MacHome.footer)
    }
}
