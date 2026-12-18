import Combine
import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Search as a tab (redesign of 2026-12-16; board A2-iPhone-Search; `home-timeline.md` "Search" and "Search tab as
/// built"): the title, the field at the bottom (`SearchTabField`: the board's own field, above the tab bar), and,
/// before anything is chosen, sections of pills (Spaces, People, Tags with "Manage tags…", When, Whose), each adding a
/// chip. Once words are typed or a chip is on beyond the switcher's space, the results: the user's recordings and the copies shared with
/// them, as timeline rows grouped by day, the matched words marked. Results follow the field 150 ms after the last
/// keystroke.
///
/// Placed by `TabShell` (no switcher here: the board has none; the switcher's space is a chip when Search opens). The
/// deciding logic is the kit's: `SearchTabQuery`, `SearchTabModel`, `SearchTabSuggestions` and `SearchTabScreen`.
/// Nothing is stored: the search lives in this screen's state, per device, and is gone at the next launch.
///
/// Above the field (2026-12-17, `search-tab.md`) the filter line keeps the chosen chips and a menu for every kind
/// (`SearchTabFilterBar`), so after the first choice the others are still in view. What the screen works out from the
/// library is kept in `SearchTabMemo` and made again only when the library, the chips, the applied words or the shared
/// copies change, never on a redraw for anything else.
struct SearchTabView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query(sort: \Folder.createdAt) private var folders: [Folder]
    @Query private var profiles: [VoiceProfile]

    /// The chips (spaces, people, tags, When, Whose). Its keyword stays empty: the field's words are `fieldText`, and
    /// the results follow `appliedKeyword`.
    @State private var query = SearchTabQuery()
    /// The field's live text. Never read in `body` (only by the field, the suggestions and the debounce), so a
    /// keystroke does not rebuild the results.
    @State private var fieldText = ""
    @State private var appliedKeyword = ""
    /// The switcher's space when Search last opened (nil until it first appears).
    @State private var opening: SearchTabOpening?
    /// Return was pressed on this text: its suggestions stay hidden until the text changes.
    @State private var suggestionsDismissedFor: String?
    /// The copies shared with this account, read from `Sharing.store` when it changes (never per keystroke).
    @State private var sharedCopies: [SearchSharedCopy] = []
    /// The people who share with this account, by name: the sender chips' names and the Person menu's "Shared by …"
    /// entries. Read with `sharedCopies`.
    @State private var senders: [SearchSender] = []
    @State private var isShowingCustomRange = false
    @State private var isShowingManageTags = false
    /// The library context's saves since this screen appeared (`ModelContext.didSave`): with the counts of the
    /// `@Query` arrays, what tells `memo` the library changed.
    @State private var librarySaves = 0
    /// Bumped each time `sharedCopies` is read again.
    @State private var sharedGeneration = 0
    @State private var memo = SearchTabMemo()

    var body: some View {
        let context = memo.context(libraryKey) {
            SearchTabContext(recordings: recordings, folders: folders, profiles: profiles, now: env.clock.now)
        }
        let chips = context.chips(query, senders: senders)
        let showsResults = SearchTabScreen.showsResults(query, keyword: appliedKeyword, opening: opening)
        ScrollView {
            if showsResults {
                results(context: context, chips: chips)
            } else {
                SearchTabOffers(sections: context.sections(query), onToggle: toggle,
                                onCustomRange: { isShowingCustomRange = true },
                                onManageTags: { isShowingManageTags = true })
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .contentMargins(.bottom, 24, for: .scrollContent)
        .animation(reduceMotion ? nil : .snappy, value: showsResults)
        .safeAreaBar(edge: .top) {
            SearchTabSuggestionList(context: context, query: query, text: $fieldText,
                                    dismissedFor: $suggestionsDismissedFor, onChoose: accept)
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        }
        .screenBackground()
        .navigationTitle(SearchTabCopy.title)
        .tabRootTitle()
        .modifier(SearchTabField(text: $fieldText, onSubmit: { suggestionsDismissedFor = fieldText }) {
            SearchTabFilterBar(chips: chips, menus: context.filterMenus(query, senders: senders), onToggle: toggle,
                               onRemove: remove,
                               onClear: clearAll, onCustomRange: { isShowingCustomRange = true },
                               onManageTags: { isShowingManageTags = true })
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        })
        .modifier(SearchKeywordDebounce(text: $fieldText, applied: $appliedKeyword))
        // Every save of the library (here, by processing or by sync) makes the lists and results again; the next turn
        // of the main queue, so the `@Query` arrays already hold the change.
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave, object: modelContext)
            .receive(on: DispatchQueue.main)) { _ in librarySaves &+= 1 }
        .onAppear(perform: reopenIfNeeded)
        // A transcript's tag chip ("Show recordings tagged …", `Router.showLibrary(tag:)`, which opens this tab): the
        // tag as a chip. The Library's tag filter until the swap (2026-12-16).
        .onChange(of: router.libraryTagRequest, initial: true) { _, id in
            guard let id else { return }
            router.libraryTagRequest = nil
            reopenIfNeeded()
            query.add(.library(.tag(id)))
        }
        // People's "Shared with you" row or a person page's "Show all" (`Router.showRecordings`, which opens this
        // tab): that sender's or person's recordings alone, whatever was searched before.
        .onChange(of: router.searchRequest, initial: true) { _, filter in
            guard let filter else { return }
            router.searchRequest = nil
            reopenIfNeeded()
            query = .only(filter)
            fieldText = ""
            appliedKeyword = ""
            suggestionsDismissedFor = nil
        }
        // People, tags or spaces deleted here or by sync leave the chips.
        .onChange(of: folders.map(\.id)) { _, _ in prune() }
        .onChange(of: profiles.map(\.id)) { _, _ in prune() }
        .task(id: env.sharedWithMe?.revision ?? -1) { rebuildShared() }
        .sheet(isPresented: $isShowingCustomRange) {
            CustomRangeSheet(environment: SearchEnvironment(now: env.clock.now), current: query.library.dateRange) {
                from, to in
                query.add(.library(.date(.custom(from: from, to: to))))
            }
        }
        .sheet(isPresented: $isShowingManageTags) { ManageTagsView() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Search.tab)
    }

    // MARK: Results

    /// What the lists depend on: the library's saves, the counts of what it holds, and the day.
    private var libraryKey: SearchTabMemo.LibraryKey {
        SearchTabMemo.LibraryKey(saves: librarySaves, recordings: recordings.count, folders: folders.count,
                                 profiles: profiles.count, day: Calendar.current.startOfDay(for: env.clock.now))
    }

    /// What the results depend on: the library, the chips with the applied words, and the shared copies.
    private var resultsKey: SearchTabMemo.ResultsKey {
        var keyed = query
        keyed.searchText = appliedKeyword
        return SearchTabMemo.ResultsKey(library: libraryKey, query: keyed, shared: sharedGeneration)
    }

    @ViewBuilder private func results(context: SearchTabContext, chips: [SearchTabChip]) -> some View {
        let found = memo.results(resultsKey) { candidates in
            // A copy's sender in their linked voice's colour (as home and the Mac's timeline), else slot 1.
            let senderSlots = sharedCopies.isEmpty ? [:] : TimelineSenderColours.slots(env: env, profiles: profiles)
            return SearchTabScreen.results(query: query, keyword: appliedKeyword,
                                           recordings: candidates ?? recordings, folders: folders,
                                           profiles: profiles, shared: sharedCopies,
                                           environment: context.environment, senderSlots: senderSlots,
                                           rows: memo.rows)
        }
        if found.isEmpty {
            SearchEmptyState(text: SearchTabCopy.noResults(keyword: appliedKeyword, chips: chips), onClear: clearAll)
                .padding(.top, 48)
                .accessibilityIdentifier(AX.Search.empty)
        } else {
            let keyword = appliedKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
            let hideFillers = env.settings.removeFillers
            LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                ForEach(Array(found.sections.enumerated()), id: \.element.id) { s, section in
                    Section {
                        ForEach(section.results) { result in
                            SearchTabResultRow(result: result, keyword: keyword,
                                               excerpt: result.excerpt(keyword: keyword, hideFillers: hideFillers),
                                               tagsByID: context.tagsByID) { open(result) }
                        }
                    } header: {
                        SectionHeading(section.heading, trailing: "\(section.count)", style: .timeline,
                                       id: AX.Search.resultSection(s))
                            .padding(.top, s == 0 ? 4 : 10)
                            .padding(.bottom, 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DS.Colour.ground)
                    }
                }
            }
            .padding(.horizontal, 16)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Search.results)
        }
    }

    /// Opens a result: an own recording's transcript (with Find on the keyword when Find will find it, as the
    /// Library's search did; the recording screen for one still recording), a shared copy's `SharedTranscriptView`
    /// (marking it seen, as Shared with me does).
    private func open(_ result: SearchTabResult) {
        if let recording = result.recording {
            if recording.stage == .capturing {
                if env.recorder.recordingID == recording.id { router.presentRecording() }
                return
            }
            let keyword = appliedKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
            if !keyword.isEmpty,
               KeywordExcerptCache.shared.findWillMatch(recording, keyword: keyword,
                                                        hideFillers: env.settings.removeFillers) {
                TranscriptCommands.openWithFind(recordingID: recording.id, text: keyword)
            }
            // V13: found by a section's tag: open at that section.
            if let start = recording.openingSectionStart(forTags: query.library.selectedTagIDs) {
                TranscriptCommands.openAtSection(recordingID: recording.id, start: start)
            }
            router.showTranscript(recording.id)
        } else if let copy = result.shared {
            env.sharedWithMe?.markSeen(key: copy.item.key)
            router.path.append(.sharedRecording(copy.item.key))
        }
    }

    // MARK: Chips

    // No `withAnimation` around a change of the query: it animated the whole results list (hundreds of rows on a big
    // library) on every chip. The filter line animates its own chips, and the swap between the pills and the results
    // keeps its crossfade (`.animation(value: showsResults)`).

    private func toggle(_ filter: SearchTabFilter) {
        query.toggle(filter)
    }

    private func remove(_ filter: SearchTabFilter) {
        query.remove(filter)
    }

    private func accept(_ suggestion: SearchTabSuggestion) {
        var q = query
        q.accept(suggestion)
        fieldText = q.searchText
        appliedKeyword = q.searchText
        q.searchText = ""
        query = q
    }

    /// "Clear" and the empty result's "Clear filters": every chip, the switcher's space included, and the words.
    private func clearAll() {
        query.clearAll()
        fieldText = ""
        appliedKeyword = ""
    }

    // MARK: Upkeep

    /// The switcher's space becomes a chip the first time Search opens and whenever the switcher changed since
    /// (`SearchTabScreen.reopen`); coming back with the same selection keeps the search.
    private func reopenIfNeeded() {
        let spaces = Spaces.items(folders)
        let selected = Spaces.validSelection(env.settings.selectedSpaceID, in: spaces)
        guard let next = SearchTabScreen.reopen(lastOpened: opening, selectedSpace: selected) else { return }
        opening = next
        query = next.query
        fieldText = ""
        appliedKeyword = ""
        suggestionsDismissedFor = nil
    }

    private func prune() {
        let pruned = query.pruned(spaceIDs: Spaces.spaceIDs(folders), personIDs: Set(profiles.map(\.id)),
                                  tagIDs: Set(Spaces.plainTags(folders).map(\.id)))
        if pruned != query { query = pruned }
    }

    /// The shared copies and their senders as Search reads them, once per change of `Sharing.store` (each transcript
    /// decoded once). A sender who no longer shares with this account leaves the chips.
    private func rebuildShared() {
        guard let shared = env.sharedWithMe else {
            if !sharedCopies.isEmpty { sharedCopies = []; sharedGeneration &+= 1 }
            if !senders.isEmpty { senders = [] }
            return
        }
        let sections = shared.sections()
        sharedCopies = SearchSharedCopy.make(sections, copies: shared.copies())
        senders = SearchSender.make(sections, slots: TimelineSenderColours.slots(env: env, profiles: profiles))
        sharedGeneration &+= 1
        let known = Set(sections.map(\.ownerKey))
        if !query.senderKeys.isSubset(of: known) { query.senderKeys.formIntersection(known) }
    }
}

/// The title stays large on the iPhone (the board's 34 pt "Search").
/// The field and the filter line. iPhone: the board's own glass field at the bottom, above `TabShell`'s floating bar (a
/// `.searchable` field is placed by the system at the very bottom, behind that bar), with the filter line above it; the
/// bar steps aside while the keyboard is up, so both then sit on the keyboard. Mac: `.searchable`, the filter line at
/// the top.
private struct SearchTabField<Bar: View>: ViewModifier {
    @Binding var text: String
    let onSubmit: () -> Void
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        #if os(iOS)
        content.safeAreaBar(edge: .bottom) {
            VStack(spacing: 4) {
                bar()
                SearchTabBottomField(text: $text, onSubmit: onSubmit)
                    .padding(.horizontal, 16)
            }
            .padding(.bottom, 8)
        }
        #else
        content
            .safeAreaBar(edge: .top) { bar() }
            .searchable(text: $text, prompt: Text(SearchTabCopy.fieldPrompt))
            .onSubmit(of: .search, onSubmit)
        #endif
    }
}

#if os(iOS)
/// Board A2-iPhone-Search: a 50 pt capsule, white glass, a magnifier, the prompt "Search words, people, tags, dates",
/// and a clear button once something is typed.
private struct SearchTabBottomField: View {
    @Binding var text: String
    let onSubmit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField(SearchTabCopy.fieldPrompt, text: $text)
                .font(.system(size: 17))
                .foregroundStyle(DS.Colour.ink)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                // Search words are typed as they are found (the system search field did not capitalise either).
                .textInputAutocapitalization(.never)
                .onSubmit(onSubmit)
                .accessibilityLabel(SearchTabCopy.fieldLabel)
                .accessibilityAddTraits(.isSearchField)
                .accessibilityIdentifier(AX.Search.bottomField)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear text")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .glassEffect(.regular.interactive(), in: .capsule)
        .contentShape(Capsule())
        .onTapGesture { focused = true }
    }
}
#endif

/// The lists Search draws from, built from the screen's own `@Query` arrays when the library changes (`SearchTabMemo`;
/// never per keystroke: the field's text is not read there).
@MainActor
struct SearchTabContext {
    let environment: SearchEnvironment
    /// Spaces in switcher order.
    let spaces: [SpaceItem]
    /// Every saved voice with its counts, for the People section.
    let people: [SearchTabPerson]
    /// The same people as the chips and suggestions take them.
    let searchPeople: [SearchPerson]
    /// Tags of kind tag only, in display order.
    let tags: [SearchTag]
    /// The named months holding a recording, newest first (Month ▾).
    let months: [DateRangeFilter]
    /// Recordings per space (the space suggestions' counts).
    let spaceCounts: [UUID: Int]
    /// Tags of kind tag by id (a row's tag chip).
    let tagsByID: [UUID: Folder]

    /// - Parameter now: the app's clock (`env.clock.now`), so a frozen UI-test clock gives the same "Today".
    init(recordings: [Recording], folders: [Folder], profiles: [VoiceProfile], now: Date) {
        let environment = SearchEnvironment(now: now)
        self.environment = environment
        spaces = Spaces.items(folders)
        people = SearchTabModel.people(profiles, environment: environment)
        searchPeople = people.map(\.person)
        tags = SearchTabModel.tags(folders, recordings: recordings)
        months = SearchMenus.months(recordings, environment: environment)
        spaceCounts = SearchTabScreen.spaceCounts(recordings.map(\.spaceID))
        let plain = Spaces.plainTags(folders)
        tagsByID = Dictionary(plain.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func chips(_ query: SearchTabQuery, senders: [SearchSender] = []) -> [SearchTabChip] {
        query.chips(spaces: spaces, people: searchPeople, tags: tags, senders: senders, environment: environment)
    }

    func sections(_ query: SearchTabQuery) -> [SearchTabSection] {
        SearchTabModel.sections(query: query, spaces: spaces, people: people, tags: tags, months: months,
                                environment: environment)
    }

    /// The filter line's kind menus (Space ▾ when there are spaces, Person ▾ with the senders after the voices,
    /// Tag ▾, When ▾, Whose ▾).
    func filterMenus(_ query: SearchTabQuery, senders: [SearchSender] = []) -> [SearchFilterMenu] {
        SearchFilterMenus.menus(query: query, spaces: spaces, people: people, tags: tags, months: months,
                                senders: senders, environment: environment)
    }

    /// At most five suggestions for the field's text (none for an empty field).
    func suggestions(for text: String, query: SearchTabQuery) -> [SearchTabSuggestion] {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return SearchTabSuggestions.make(for: text, query: query, spaces: spaces, spaceCounts: spaceCounts,
                                         people: searchPeople, tags: tags, environment: environment,
                                         limit: SearchCopy.suggestionLimit)
    }
}

