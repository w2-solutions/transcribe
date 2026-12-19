import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The scope bar (glass build of 2026-12-19, board M-Search), at the top of the timeline column while searching
/// (`MacHomeState.searchActive`: the search field has the focus or holds words or a choice): "Person", "Tag", "When"
/// and "From" as `ScopeToken`s, the four menus the search field used to hold (same ids, `AX.MacHome.menu(slug)` and
/// `.menuItem(_:_:)`), then how many recordings match and Clear. A token reads "Person: Karan" on an accent fill once
/// something in its menu is chosen. The tokens scroll sideways when the column is narrow, fading at the edge they
/// run past. The tokens start on the rows' cards' edge and the count and Clear keep to the rows' words' column.
///
/// Its own view with its own queries (the menus read every voice's recordings), made only while searching.
struct MacSearchScopeBar: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tagIconStyle) private var tagIconStyle
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var folders: [Folder]
    @Query private var profiles: [VoiceProfile]
    @State private var home = MacHomeState.shared
    @State private var customRange = false
    /// The edges the tokens run past (a narrow list, long choices): each fades instead of cutting a token off.
    @State private var tokensRunPast = ScopeTokenOverflow()

    /// The fade at an edge the tokens run past.
    private static let fadeWidth: CGFloat = 24

    init() {}

    var body: some View {
        let environment = SearchEnvironment(now: env.clock.now)
        let spaces = Spaces.items(folders)
        let people = SearchTabModel.people(profiles, environment: environment)
        let tags = SearchTabModel.tags(folders, recordings: recordings)
        // The people who share with this account: Person lists them after the voices, and a sender's choice reads
        // their name (`search-tab.md` "Shared by one sender").
        let sections = env.sharedWithMe?.sections() ?? []
        let senders = SearchSender.make(sections, slots: sections.isEmpty ? [:]
                                            : TimelineSenderColours.slots(env: env, profiles: profiles))
        let chips = home.query.chips(spaces: spaces, people: people.map(\.person), tags: tags, senders: senders,
                                     environment: environment)
        let menus = SearchTabModel.macMenus(query: home.query, people: people, tags: tags,
                                            months: SearchMenus.months(recordings, environment: environment),
                                            senders: senders, environment: environment)
        VStack(alignment: .leading, spacing: 6) {
            // The four menus have the line to themselves, so each is in view in the list's width; it scrolls only when
            // long names are chosen in several.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    personMenu(menus.person, chips: chips)
                    tagMenu(menus.tag, chips: chips)
                    whenMenu(menus.when, chips: chips)
                    whoseMenu(menus.whose, chips: chips)
                }
                .padding(.vertical, 2)
                // Inside the scrolling content, so the tokens scroll to the column's own edges.
                .padding(.horizontal, MacHomeMetrics.listEdgeInset)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onScrollGeometryChange(for: ScopeTokenOverflow.self) { geometry in
                ScopeTokenOverflow(leading: geometry.contentOffset.x > 1,
                              trailing: geometry.contentOffset.x + geometry.containerSize.width
                                  < geometry.contentSize.width - 1)
            } action: { _, runPast in
                tokensRunPast = runPast
            }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0), .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: tokensRunPast.leading ? Self.fadeWidth : 0)
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: tokensRunPast.trailing ? Self.fadeWidth : 0)
                }
            }
            HStack(spacing: 8) {
            if let count = home.searchResultCount {
                Text(Self.resultsText(count))
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier(AX.MacShell.scope("count"))
                    .staticTextOnMac()
            }
            Spacer(minLength: 0)
            if !home.fieldText.isEmpty || home.query.hasFilterChips {
                Button("Clear") {
                    withAnimation(reduceMotion ? nil : .snappy) { home.clearSearch() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.Colour.accentText)
                .help("Clear the search")
                .accessibilityIdentifier(AX.MacShell.scope("clear"))
            }
            }
            .padding(.horizontal, MacHomeMetrics.listTextInset)
        }
        .padding(.bottom, 8)
        // The bar stays while the pointer is on it: opening one of its menus may take the focus from the field.
        .onHover { home.scopeBarHovered = $0 }
        .onDisappear { home.scopeBarHovered = false }
        .sheet(isPresented: $customRange) {
            CustomRangeSheet(environment: environment, current: home.query.library.dateRange) { from, to in
                home.query.add(.library(.date(.custom(from: from, to: to))))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacShell.scopeBar)
    }

    /// "1 result", "3 results".
    static func resultsText(_ count: Int) -> String {
        count == 1 ? "1 result" : "\(count) results"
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

    /// A menu of the scope bar: its name while nothing in it is chosen ("Person"), else the name and what is chosen
    /// ("Person: Karan"), on an accent fill.
    private func headerMenu<Content: View>(_ kind: SearchTabFilter.Kind, slug: String, chips: [SearchTabChip],
                                           @ViewBuilder content: () -> Content) -> some View {
        let chosen = chips.contains { $0.kind == kind }
        // With Tag icons set to Symbols a chosen tag's emoji is left out of the words (the token's tag symbol stands
        // for it), so an emoji never shows where the user chose symbols.
        let dropsEmoji = kind == .tag && chips.contains { chip in
            guard chip.kind == .tag, let emoji = chip.emoji else { return false }
            return TagSymbol.drawn(emoji, style: tagIconStyle) != nil
        }
        let titleChips = dropsEmoji ? chips.map { MacTagText.withoutEmoji($0, $0.emoji) } : chips
        let name = MacHomeModel.menuName(kind)
        let title = chosen ? "\(name): \(MacHomeModel.menuTitle(kind, chips: titleChips))" : name
        return Menu {
            content()
        } label: {
            ScopeToken(title, isOn: chosen)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(name)
        .accessibilityValue(MacHomeModel.menuValue(kind, chips: chips))
        .accessibilityIdentifier(AX.MacHome.menu(slug))
    }
}

/// Which edges of the scope bar the tokens run past.
private struct ScopeTokenOverflow: Equatable {
    var leading = false
    var trailing = false
}
