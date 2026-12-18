import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac home's header row (board A2-Mac; `home-timeline.md` "Mac home as built"): the Sections control
/// "Recordings | People" (⌘1, ⌘2 through `MacHomeCommands`), the search field with "Person ▾", "Tag ▾", "When ▾" and
/// "Whose ▾" inside it, and the Settings gear. The search narrows the timeline itself (`MacHomeState.query`); while
/// People shows, a plain "Search People" field takes its place (board P-Mac-People; no menus), whose words narrow the
/// People list (`MacHomeState.peopleSearchText`).
///
/// Keys in the field, as the old Mac search: ↓ and ↑ move a highlight through the suggestions, Return takes the
/// highlighted one (else keeps the words), Esc clears the words and then leaves the field, Delete in an empty field
/// removes the last choice. ⌘F (Find) focuses it while no transcript has the keyboard focus.
struct MacHomeHeader: View {
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var home = MacHomeState.shared

    var body: some View {
        @Bindable var home = home
        HStack(spacing: 16) {
            CompactSegmentedControl("Sections", options: MacHomePane.allCases, selection: $home.pane,
                                    title: \.title, size: .regular, id: AX.MacHome.sections,
                                    optionID: { $0 == .recordings ? AX.MacHome.recordings : AX.MacHome.people },
                                    valueText: { $0.rawValue })
                .help("Recordings (⌘1) or People (⌘2)")
            Spacer(minLength: 8)
            switch home.pane {
            case .recordings:
                MacHomeSearchField()
                    .frame(maxWidth: MacHomeMetrics.searchMaxWidth)
                    .zIndex(1)
            case .people:
                MacPeopleSearchField()
                    .frame(maxWidth: MacHomeMetrics.searchMaxWidth)
            }
            Spacer(minLength: 8)
            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")
            .accessibilityLabel("Settings")
            .accessibilityIdentifier(AX.MacHome.settings)
        }
        .padding(.horizontal, 16)
        .frame(height: MacHomeMetrics.headerHeight)
        .zIndex(1)
        .animation(reduceMotion ? nil : .snappy, value: home.pane)
    }
}

/// The search field and its four menus. Its own view with its own queries, so the timeline never redraws for it; the
/// words are a child of their own (`MacHomeSearchText`), so a keystroke redraws only the words and their suggestions,
/// never the menus (which read every voice's recordings).
private struct MacHomeSearchField: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tagIconStyle) private var tagIconStyle
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var folders: [Folder]
    @Query private var profiles: [VoiceProfile]
    @State private var home = MacHomeState.shared
    @State private var customRange = false

    var body: some View {
        @Bindable var home = home
        let environment = SearchEnvironment(now: env.clock.now)
        let spaces = Spaces.items(folders)
        let people = SearchTabModel.people(profiles, environment: environment)
        let tags = SearchTabModel.tags(folders, recordings: recordings)
        // The people who share with this account: Person ▾ lists them after the voices, and a sender's choice reads
        // their name (`search-tab.md` "Shared by one sender").
        let sections = env.sharedWithMe?.sections() ?? []
        let senders = SearchSender.make(sections, slots: sections.isEmpty ? [:]
                                            : TimelineSenderColours.slots(env: env, profiles: profiles))
        let chips = home.query.chips(spaces: spaces, people: people.map(\.person), tags: tags, senders: senders,
                                     environment: environment)
        let menus = SearchTabModel.macMenus(query: home.query, people: people, tags: tags,
                                            months: SearchMenus.months(recordings, environment: environment),
                                            senders: senders, environment: environment)
        HStack(spacing: 6) {
            MacHomeSearchText(spaces: spaces, people: people.map(\.person), tags: tags, environment: environment)
            HStack(spacing: 2) {
                personMenu(menus.person, chips: chips)
                tagMenu(menus.tag, chips: chips)
                whenMenu(menus.when, chips: chips)
                whoseMenu(menus.whose, chips: chips)
            }
            .layoutPriority(1)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: MacHomeMetrics.searchHeight)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Colour.neutralFill))
        // People or tags deleted here or by sync leave the search.
        .onChange(of: profiles.map(\.id)) { _, ids in
            home.query = home.query.pruned(spaceIDs: [], personIDs: Set(ids), tagIDs: Set(folders.map(\.id)))
        }
        .onChange(of: folders.map(\.id)) { _, ids in
            home.query = home.query.pruned(spaceIDs: [], personIDs: Set(profiles.map(\.id)), tagIDs: Set(ids))
        }
        // A sender who no longer shares with this account leaves the search (Person ▾ no longer lists them).
        .onChange(of: senders.map(\.ownerKey), initial: true) { _, keys in
            guard env.sharedWithMe != nil else { return }
            let known = Set(keys)
            if !home.query.senderKeys.isSubset(of: known) { home.query.senderKeys.formIntersection(known) }
        }
        .sheet(isPresented: $customRange) {
            CustomRangeSheet(environment: environment, current: home.query.library.dateRange) { from, to in
                home.query.add(.library(.date(.custom(from: from, to: to))))
            }
        }
    }

    // MARK: Menus

    /// "Person ▾": every saved person, each a checkmark toggle, then after a divider the people who share with this
    /// account ("Shared by Sam"; `mac.home.menu.person.sender.<i>`, counted among the senders).
    private func personMenu(_ items: [SearchMenuItem], chips: [SearchTabChip]) -> some View {
        headerMenu(.person, slug: "person", chips: chips) {
            if items.isEmpty {
                Text(SearchTabCopy.noPeople)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                if item.startsGroup { Divider() }
                toggle(item).accessibilityIdentifier(Self.personItemID(item, index: i, in: items))
            }
        }
    }

    /// A Person ▾ entry's id: a voice by its index, a sender by its place among the senders.
    private static func personItemID(_ item: SearchMenuItem, index i: Int, in items: [SearchMenuItem]) -> String {
        if case .sender = item.filter,
           let first = items.firstIndex(where: { if case .sender = $0.filter { true } else { false } }) {
            return AX.MacHome.senderMenuItem(i - first)
        }
        return AX.MacHome.menuItem("person", "\(i)")
    }

    /// "Tag ▾": every tag (never a space), then Manage Tags….
    private func tagMenu(_ items: [SearchMenuItem], chips: [SearchTabChip]) -> some View {
        headerMenu(.tag, slug: "tag", chips: chips) {
            if items.isEmpty {
                Text(SearchTabCopy.noTags)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                tagToggle(item)
                    .accessibilityIdentifier(AX.MacHome.menuItem("tag", "\(i)"))
            }
            Divider()
            Button(SearchTabCopy.manageTagsMenu) { home.manageTagsRequested = true }
                .accessibilityIdentifier(AX.MacHome.menuItem("tag", "manage"))
        }
    }

    /// "When ▾": Today, Yesterday, Last 7 days, Last 30 days, Month ▸, Time of day ▸, then Custom range….
    private func whenMenu(_ pills: [SearchPill], chips: [SearchTabChip]) -> some View {
        headerMenu(.when, slug: "when", chips: chips) {
            ForEach(pills) { pill in
                switch pill.action {
                case .toggle(let filter):
                    Toggle(pill.title, isOn: Binding(get: { pill.isSelected }, set: { _ in toggleFilter(filter) }))
                        .accessibilityIdentifier(AX.MacHome.menuItem("when", pill.id.replacingOccurrences(of: "date.", with: "")))
                case .menu(let items):
                    Menu(pill.title) {
                        ForEach(items) { item in
                            if item.startsGroup { Divider() }
                            toggle(item)
                        }
                    }
                    .accessibilityIdentifier(AX.MacHome.menuItem("when", pill.id))
                case .customRange:
                    Divider()
                    Button(pill.isSelected ? pill.title : SearchTabCopy.customRange) { customRange = true }
                        .accessibilityIdentifier(AX.MacHome.menuItem("when", "custom"))
                }
            }
        }
    }

    /// "Whose ▾": Everything, Mine, Shared with me (a choice of one).
    private func whoseMenu(_ items: [SearchMenuItem], chips: [SearchTabChip]) -> some View {
        headerMenu(.whose, slug: "whose", chips: chips) {
            ForEach(items) { item in
                Toggle(item.title, isOn: Binding(get: { item.isSelected }, set: { _ in
                    withAnimation(reduceMotion ? nil : .snappy) { home.query.add(item.filter) }
                }))
                .accessibilityIdentifier(AX.MacHome.menuItem("whose", item.id.replacingOccurrences(of: "whose.", with: "")))
            }
        }
    }

    private func toggle(_ item: SearchMenuItem, label: String? = nil) -> some View {
        Toggle(label ?? item.title, isOn: Binding(get: { item.isSelected }, set: { _ in toggleFilter(item.filter) }))
            .accessibilityLabel(item.accessibilityLabel)
    }

    /// A tag in Tag ▾, in the look chosen in Tag icons: "💼  Work", or the symbol as the item's image.
    private func tagToggle(_ item: SearchMenuItem) -> some View {
        Toggle(isOn: Binding(get: { item.isSelected }, set: { _ in toggleFilter(item.filter) })) {
            if let emoji = item.emoji {
                TagMenuLabel(emoji: emoji, title: item.title, emojiLine: "\(emoji)  \(item.title)")
            } else {
                Text(item.title)
            }
        }
        .accessibilityLabel(item.accessibilityLabel)
    }

    private func toggleFilter(_ filter: SearchTabFilter) {
        withAnimation(reduceMotion ? nil : .snappy) { home.query.toggle(filter) }
    }

    /// A menu inside the field: its name while nothing in it is chosen ("Person ▾"), else what is chosen, in ink.
    private func headerMenu<Content: View>(_ kind: SearchTabFilter.Kind, slug: String, chips: [SearchTabChip],
                                           @ViewBuilder content: () -> Content) -> some View {
        let chosen = chips.contains { $0.kind == kind }
        // A chosen tag reads "💼 Clients" as text; with Tag icons set to Symbols its symbol leads instead, so the
        // emoji and the symbol never show together.
        let symbolEmoji = kind == .tag ? chips.first { $0.kind == .tag }?.emoji
            .flatMap { TagSymbol.drawn($0, style: tagIconStyle) != nil ? $0 : nil } : nil
        let title = symbolEmoji.map { MacHomeModel.menuTitle(kind, chips: chips.map { MacTagText.withoutEmoji($0, $0.emoji) }) }
            ?? MacHomeModel.menuTitle(kind, chips: chips)
        return Menu {
            content()
        } label: {
            HStack(spacing: 3) {
                if let symbolEmoji {
                    TagGlyph(symbolEmoji).font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12, weight: chosen ? .semibold : .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(chosen ? DS.Colour.ink : DS.Colour.secondary)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(chosen ? DS.Colour.surface : Color.clear))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .tint(DS.Colour.ink)
        .accessibilityLabel(MacHomeModel.menuName(kind))
        .accessibilityValue(MacHomeModel.menuValue(kind, chips: chips))
        .accessibilityIdentifier(AX.MacHome.menu(slug))
    }
}

/// People's search (board P-Mac-People): "Search People", no menus and no suggestions. Esc clears the words, then
/// leaves the field; ⌘F (Find) focuses it while People shows. The People list reads the words as they are typed (it is
/// a short list, so no debounce).
private struct MacPeopleSearchField: View {
    @Environment(MacSelection.self) private var selection
    @State private var home = MacHomeState.shared
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var home = home
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField("Search People", text: $home.peopleSearchText)
                .textFieldStyle(.plain)
                .font(DS.Typo.listBody)
                .focused($focused)
                .onKeyPress(.escape) {
                    if !home.peopleSearchText.isEmpty { home.peopleSearchText = "" } else { focused = false }
                    return .handled
                }
                .accessibilityLabel("Search People")
                // The same id as Recordings' field: only one of the two shows at a time.
                .accessibilityIdentifier(AX.MacHome.search)
            if !home.peopleSearchText.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") { home.peopleSearchText = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.tertiary)
                    .help("Clear the search")
                    .accessibilityIdentifier(AX.MacHome.searchClear)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: MacHomeMetrics.searchHeight)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Colour.neutralFill))
        .onChange(of: selection.searchFocusRequest) { _, _ in focused = true }
    }
}

/// The field's words: the text field, its clear button and the suggestions floating under it, with the field's keys
/// and the 150 ms debounce into `MacHomeState.query`.
private struct MacHomeSearchText: View {
    let spaces: [SpaceItem]
    let people: [SearchPerson]
    let tags: [SearchTag]
    let environment: SearchEnvironment

    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var home = MacHomeState.shared
    @FocusState private var focused: Bool
    /// The suggestion the arrow keys have reached; nil until ↓ (Return then keeps the words as a keyword).
    @State private var highlighted: Int?
    /// Return was pressed on this text: its suggestions stay hidden until it changes.
    @State private var dismissedFor: String?
    @State private var hoveringSuggestions = false

    var body: some View {
        @Bindable var home = home
        let selectedSpace = Spaces.validSelection(env.settings.selectedSpaceID, in: spaces)
        let query = MacHomeModel.query(home.query, selectedSpace: selectedSpace)
        let suggestions = suggestionList(query: query)
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField(SearchTabCopy.fieldPrompt, text: $home.fieldText)
                .textFieldStyle(.plain)
                .font(DS.Typo.listBody)
                .focused($focused)
                .onSubmit { dismissedFor = home.fieldText }
                .onKeyPress(.downArrow) {
                    guard !suggestions.isEmpty else { return .ignored }
                    highlighted = Swift.min((highlighted ?? -1) + 1, suggestions.count - 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    guard let current = highlighted else { return .ignored }
                    highlighted = current == 0 ? nil : current - 1
                    return .handled
                }
                .onKeyPress(.return) {
                    guard let i = highlighted, suggestions.indices.contains(i) else { return .ignored }
                    choose(suggestions[i])
                    return .handled
                }
                .onKeyPress(.escape) {
                    if !home.fieldText.isEmpty { home.fieldText = "" } else { focused = false }
                    return .handled
                }
                // The Mac's backspace sends U+007F; SwiftUI's `.delete` is U+0008, so match both (G4).
                .onKeyPress(keys: [.delete, KeyEquivalent("\u{7F}")]) { _ in
                    guard home.fieldText.isEmpty, home.query.hasFilterChips else { return .ignored }
                    withAnimation(reduceMotion ? nil : .snappy) {
                        _ = home.query.removeLastChip(spaces: [], people: people, tags: tags)
                    }
                    return .handled
                }
                .accessibilityLabel(SearchTabCopy.fieldLabel)
                .accessibilityIdentifier(AX.MacHome.search)
            if !home.fieldText.isEmpty || home.query.hasFilterChips {
                Button("Clear search", systemImage: "xmark.circle.fill") {
                    withAnimation(reduceMotion ? nil : .snappy) { home.clearSearch() }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(DS.Colour.tertiary)
                .help("Clear the search")
                .accessibilityIdentifier(AX.MacHome.searchClear)
            }
        }
        .frame(maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            if focused || hoveringSuggestions, !suggestions.isEmpty {
                suggestionPanel(suggestions)
                    .frame(minWidth: 300, alignment: .leading)
                    .offset(y: MacHomeMetrics.searchHeight + 4)
            }
        }
        .modifier(SearchKeywordDebounce(text: $home.fieldText,
                                        applied: Binding(get: { home.query.library.searchText },
                                                         set: { home.query.library.searchText = $0 }),
                                        onTextChange: { highlighted = nil }))
        .onChange(of: selection.searchFocusRequest) { _, _ in focused = true }
    }

    // MARK: Suggestions

    private func suggestionList(query: SearchTabQuery) -> [SearchTabSuggestion] {
        let text = home.fieldText
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, dismissedFor != text else { return [] }
        return SearchTabSuggestions.make(for: text, query: query, spaces: spaces, people: people, tags: tags,
                                         environment: environment, limit: 5)
    }

    /// Takes a suggestion. A space is the switcher's choice on the Mac (the header has no Spaces menu), so choosing
    /// one selects it there; the rest join the query. The words left over stay in the field.
    private func choose(_ suggestion: SearchTabSuggestion) {
        withAnimation(reduceMotion ? nil : .snappy) {
            for filter in suggestion.filters {
                if case .space(let id) = filter { env.settings.selectedSpaceID = id } else { home.query.add(filter) }
            }
            home.fieldText = suggestion.remainingText
            home.query.library.searchText = suggestion.remainingText
        }
        highlighted = nil
        hoveringSuggestions = false
        focused = true
    }

    private func suggestionPanel(_ suggestions: [SearchTabSuggestion]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { i, s in
                if i > 0 { Rectangle().fill(DS.Colour.divider).frame(height: 0.5).padding(.leading, 40) }
                Button { choose(s) } label: {
                    HStack(spacing: 10) {
                        suggestionIcon(s).frame(width: 20)
                        Text(Self.suggestionTitle(s))
                            .font(DS.Typo.listBody)
                            .foregroundStyle(DS.Colour.ink)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(s.kindName)
                            .font(DS.Typo.caption)
                            .foregroundStyle(DS.Colour.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(highlighted == i ? DS.Colour.accentFill : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.accessibilityLabel)
                // The arrow keys' highlight, for VoiceOver and the tests (`isSelected`), as the old Mac search had.
                .accessibilityAddTraits(highlighted == i ? .isSelected : [])
                .accessibilityIdentifier(AX.MacHome.suggestion(i))
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(DS.Colour.surface)
                .shadow(color: DS.Colour.shadow.opacity(0.18), radius: 12, y: 4)
        }
        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.Colour.divider, lineWidth: 1) }
        .onHover { hoveringSuggestions = $0 }
        .onDisappear { hoveringSuggestions = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacHome.suggestions)
    }

    /// A tag's title without its leading emoji, since the icon already draws it (as the iPhone's suggestions do):
    /// "💼 Clients" showed the emoji twice, or a symbol and the emoji with Tag icons set to Symbols.
    static func suggestionTitle(_ s: SearchTabSuggestion) -> String {
        guard s.kind == .tag, let emoji = s.emoji else { return s.title }
        let plain = SearchCopy.tagChipTitle(s.title, emoji: emoji)
        return plain.isEmpty ? s.title : plain
    }

    @ViewBuilder private func suggestionIcon(_ s: SearchTabSuggestion) -> some View {
        switch s.kind {
        case .person: PersonDisc(initial: TimelinePeople.initial(s.title), slot: s.slot, diameter: 18)
        case .tag: TagGlyph(s.emoji ?? "").font(.system(size: 13))
        case .space: Image(systemName: "square.stack").foregroundStyle(DS.Colour.secondary)
        case .when: Image(systemName: "calendar").foregroundStyle(DS.Colour.secondary)
        case .whose: Image(systemName: "person.2").foregroundStyle(DS.Colour.secondary)
        }
    }
}

/// Tag words in the search field's menus.
enum MacTagText {
    /// A tag chip with its label's leading emoji taken off (the symbol draws it).
    static func withoutEmoji(_ chip: SearchTabChip, _ emoji: String?) -> SearchTabChip {
        guard chip.kind == .tag, let emoji else { return chip }
        var plain = chip
        let label = SearchCopy.tagChipTitle(chip.label, emoji: emoji)
        if !label.isEmpty { plain.label = label }
        return plain
    }
}
