import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The strip at the top of a list column (the timeline's, People's) that the window's top bar floats over (glass
/// build of 2026-12-19; `MacTopBar` holds the Record capsule and the search field), and under it, on Recordings while
/// searching (`MacHomeState.searchActive`), the scope bar (`MacSearchScopeBar`: Person, Tag, When, From).
///
/// Keys in the search field, as before: ↓ and ↑ move a highlight through the suggestions, Return takes the highlighted
/// one (else keeps the words), Esc clears the words and then leaves the field, Delete in an empty field removes the
/// last choice. Search Library (⌥⌘F; ⌘F while no transcript shows) focuses it.
struct MacHomeHeader: View {
    @State private var home = MacHomeState.shared

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: MacHomeMetrics.topBarHeight)
                .accessibilityHidden(true)
            if home.pane == .recordings, home.searchActive {
                MacSearchScopeBar()
            }
        }
    }
}

/// The top bar's search on Recordings: the field in its glass capsule. Its own view with its own queries, so the
/// timeline never redraws for it; the words are a child of their own (`MacHomeSearchText`), so a keystroke redraws
/// only the words and their suggestions. People or tags that went leave the search here, whether or not the scope bar
/// shows.
struct MacTopBarSearch: View {
    @Environment(AppEnvironment.self) private var env
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var folders: [Folder]
    @Query private var profiles: [VoiceProfile]
    @State private var home = MacHomeState.shared

    var body: some View {
        let environment = SearchEnvironment(now: env.clock.now)
        let spaces = Spaces.items(folders)
        let people = SearchTabModel.people(profiles, environment: environment)
        let tags = SearchTabModel.tags(folders, recordings: recordings)
        let senderKeys = (env.sharedWithMe?.sections() ?? []).map(\.ownerKey)
        MacHomeSearchText(spaces: spaces, people: people.map(\.person), tags: tags, environment: environment)
            .background { MacSearchActiveTracker() }
            // People or tags deleted here or by sync leave the search.
            .onChange(of: profiles.map(\.id)) { _, ids in
                home.query = home.query.pruned(spaceIDs: [], personIDs: Set(ids), tagIDs: Set(folders.map(\.id)))
            }
            .onChange(of: folders.map(\.id)) { _, ids in
                home.query = home.query.pruned(spaceIDs: [], personIDs: Set(profiles.map(\.id)), tagIDs: Set(ids))
            }
            // A sender who no longer shares with this account leaves the search (Person ▾ no longer lists them).
            .onChange(of: senderKeys, initial: true) { _, keys in
                guard env.sharedWithMe != nil else { return }
                let known = Set(keys)
                if !home.query.senderKeys.isSubset(of: known) { home.query.senderKeys.formIntersection(known) }
            }
    }
}

/// Keeps `MacHomeState.searchActive` in step: the field has the focus, the pointer is over the scope bar (one of its
/// menus may be open), or the search holds words or a choice. Draws nothing; its own view, so a keystroke redraws only
/// it.
private struct MacSearchActiveTracker: View {
    @State private var home = MacHomeState.shared

    var body: some View {
        let active = home.searchFieldFocused || home.scopeBarHovered || !home.fieldText.isEmpty
            || home.query.hasFilterChips
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: active, initial: true) { _, now in
                if home.searchActive != now { home.searchActive = now }
            }
    }
}

/// People's search (board P-Mac-People): "Search People", no menus and no suggestions. Esc clears the words, then
/// leaves the field; ⌘F (Find) focuses it while People shows. The People list reads the words as they are typed (it is
/// a short list, so no debounce).
struct MacPeopleSearchField: View {
    @Environment(MacSelection.self) private var selection
    @State private var home = MacHomeState.shared
    @FocusState private var focused: Bool
    @State private var isNarrow = false

    var body: some View {
        @Bindable var home = home
        GlassSearchField(isFocused: focused) {
            TextField(isNarrow ? "Search" : "Search People", text: $home.peopleSearchText)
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
        } trailing: {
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
        .onGeometryChange(for: Bool.self) { $0.size.width < 160 } action: { isNarrow = $0 }
        .onChange(of: selection.searchFocusRequest) { _, _ in focused = true }
    }
}

/// The field's words: the text field, its clear button and the suggestions floating under it, with the field's keys
/// and the 150 ms debounce into `MacHomeState.query`.
struct MacHomeSearchText: View {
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
    /// Too narrow for the prompt beside the key cap.
    @State private var isNarrow = false

    var body: some View {
        @Bindable var home = home
        let selectedSpace = Spaces.validSelection(env.settings.selectedSpaceID, in: spaces)
        let query = MacHomeModel.query(home.query, selectedSpace: selectedSpace)
        let suggestions = suggestionList(query: query)
        GlassSearchField(isFocused: focused) {
            // A small window has no room for the whole prompt: one word, not a cut-off sentence.
            TextField(isNarrow ? "Search" : SearchTabCopy.fieldPrompt, text: $home.fieldText)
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
        } trailing: {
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
            } else if !focused {
                // Search Library's key, while the field is empty and idle (board Main).
                KeyCap("⌥⌘F")
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 320 } action: { isNarrow = $0 }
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
        // The scope bar shows while the field has the focus (`MacSearchActiveTracker`).
        .onChange(of: focused, initial: true) { _, now in
            if home.searchFieldFocused != now { home.searchFieldFocused = now }
        }
        .onChange(of: home.searchBlurRequest) { _, _ in focused = false }
        .onDisappear { home.searchFieldFocused = false }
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
