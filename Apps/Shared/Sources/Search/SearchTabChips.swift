import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The filter line above the field (2026-12-17, Liam: "difficult to know other filter options after you select the
/// first one … like it is for the mac app"; `search-tab.md`). Two rows, so every kind is in view at a glance, as the Mac
/// header's menus are:
/// 1. the kinds (`SearchFilterMenus.menus`): Space (when a space exists), Person, Tag, When and Whose, one menu each,
///    as equal capsules across the width, so all five fit an iPhone 15 (393 pt) without scrolling. A kind reads its
///    name with an icon until something in it is chosen, then what is chosen ("Karan", "Karan +1", "Yesterday"), on
///    accent. From xxLarge text and at accessibility sizes the row scrolls sideways instead, each capsule at its own
///    width.
/// 2. only once something is chosen, the chips (`SearchTabQuery.chips` order: spaces, people, tags, date, time of day,
///    Whose), one ink chip each that removes itself on a tap, then Clear; one line that scrolls sideways with faded
///    edges.
struct SearchTabFilterBar: View {
    let chips: [SearchTabChip]
    let menus: [SearchFilterMenu]
    let onToggle: (SearchTabFilter) -> Void
    let onRemove: (SearchTabFilter) -> Void
    let onClear: () -> Void
    let onCustomRange: () -> Void
    let onManageTags: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            kinds
            if !chips.isEmpty {
                chipRow
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: chips.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Search.chipLine)
    }

    /// Row 1: a menu per kind. Equal capsules across the width; from xxLarge text (where "Person" would no longer fit
    /// a fifth of an iPhone 15) and at accessibility sizes, natural widths in a row that scrolls.
    @ViewBuilder private var kinds: some View {
        if dynamicTypeSize >= Metrics.kindsScrollFrom {
            ScrollView(.horizontal) {
                HStack(spacing: Metrics.kindSpacing) {
                    ForEach(menus) { menu in kindMenu(menu, fillsWidth: false) }
                }
                .padding(.horizontal, Metrics.kindInset)
            }
            .scrollIndicators(.hidden)
            .mask { FadedEdges() }
        } else {
            EqualWidthRow(spacing: Metrics.kindSpacing) {
                ForEach(menus) { menu in kindMenu(menu, fillsWidth: true) }
            }
            .padding(.horizontal, Metrics.kindInset)
        }
    }

    private func kindMenu(_ menu: SearchFilterMenu, fillsWidth: Bool) -> some View {
        SearchTabKindMenu(menu: menu, fillsWidth: fillsWidth, onToggle: onToggle, onCustomRange: onCustomRange,
                          onManageTags: onManageTags)
    }

    /// Row 2: the chosen filters and Clear.
    private var chipRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(chips.enumerated()), id: \.element.id) { i, chip in
                    SearchTabChipView(chip: chip, index: i) { onRemove(chip.filter) }
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
                Button(SearchCopy.clear, action: onClear)
                    .buttonStyle(.plain)
                    .scaledFont(size: 14, weight: .medium, relativeTo: .subheadline)
                    .foregroundStyle(DS.Colour.accentText)
                    .padding(.horizontal, 6)
                    .frame(minHeight: Metrics.hit)
                    .contentShape(Rectangle())
                    .accessibilityHint("Removes every filter and the words")
                    .accessibilityIdentifier(AX.Search.clear)
            }
            .padding(.horizontal, Metrics.inset)
        }
        .scrollIndicators(.hidden)
        .mask { FadedEdges() }
    }
}

/// A 12 pt fade at each end of a row that scrolls sideways.
private struct FadedEdges: View {
    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 12)
            Color.black
            LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing)
                .frame(width: 12)
        }
    }
}

/// Lays its subviews out side by side at one equal width, the row's width shared out (the kinds row). As tall as its
/// tallest subview at that width.
private struct EqualWidthRow: Layout {
    var spacing: CGFloat

    private func columnWidth(_ total: CGFloat, count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return max(0, (total - spacing * CGFloat(count - 1)) / CGFloat(count))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = proposed
        } else {
            // No width offered (an ideal size): the widest subview's ideal width for every column.
            let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
            width = widest * CGFloat(subviews.count) + spacing * CGFloat(subviews.count - 1)
        }
        let column = columnWidth(width, count: subviews.count)
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = columnWidth(bounds.width, count: subviews.count)
        var x = bounds.minX
        for subview in subviews {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: column, height: bounds.height))
            x += column + spacing
        }
    }
}

/// One kind's menu in the filter line: a capsule with the kind's icon and name ("Person"), or, once something of the
/// kind is chosen, what is chosen ("Karan", truncating, "+1" kept whole; a chosen tag's emoji as the icon) on accent.
/// Its entries are the Mac header's (`SearchTabModel.macMenus`), each a checkmark toggle; When has Month ▸ and Time of
/// day ▸ and Custom range…; Tag ends with Manage tags….
struct SearchTabKindMenu: View {
    let menu: SearchFilterMenu
    /// Take the width offered (the equal row); false: the capsule's own width (the row that scrolls).
    var fillsWidth = false
    let onToggle: (SearchTabFilter) -> Void
    let onCustomRange: () -> Void
    let onManageTags: () -> Void

    private var kind: String { menu.kind.rawValue }

    var body: some View {
        Menu {
            // No `Section` in these menus: on iOS 27 the ids of items inside a menu's section do not reach XCUITest.
            if let empty = menu.emptyText {
                Text(empty)
            }
            switch menu.entries {
            case .items(let items):
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    if item.startsGroup { Divider() }
                    toggle(item, id: Self.itemID(item, index: i, kind: menu.kind, in: items))
                }
            case .when(let pills):
                ForEach(pills) { pill in whenEntry(pill) }
            }
            if menu.showsManageTags {
                Divider()
                Button(SearchTabCopy.manageTags, action: onManageTags)
                    .accessibilityIdentifier(AX.Search.filterMenuItem(kind, "manage"))
            }
        } label: {
            label
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(menu.title)
        .accessibilityValue(menu.accessibilityValue)
        .accessibilityHint("Shows choices")
        .accessibilityAddTraits(menu.isActive ? .isSelected : [])
        .accessibilityIdentifier(AX.Search.kindButton(kind))
    }

    private var label: some View {
        let words = menu.valueTitle ?? menu.title
        return HStack(spacing: Metrics.kindIconGap) {
            icon
            if !words.isEmpty {
                Text(words)
                    .scaledFont(size: 13, weight: menu.isActive ? .semibold : .medium, relativeTo: .footnote)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                    .layoutPriority(1)
            }
            if menu.valueMore > 0 {
                Text("+\(menu.valueMore)")
                    .scaledFont(size: 12, weight: .semibold, relativeTo: .caption)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(2)
            }
        }
        .foregroundStyle(menu.isActive ? DS.Colour.onAccent : DS.Colour.ink)
        .padding(.horizontal, Metrics.kindPadding)
        .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: Metrics.height)
        .background {
            Capsule(style: .continuous).fill(menu.isActive ? DS.Colour.accent : DS.Colour.surface)
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(menu.isActive ? Color.clear : DS.Colour.divider, lineWidth: 0.5)
        }
        .contentShape(Capsule(style: .continuous))
        .fixedSize(horizontal: !fillsWidth, vertical: false)
        .frame(minHeight: Metrics.hit)
        .contentShape(Rectangle())
    }

    /// The kind's mark: a chosen tag's own emoji (or its symbol), else the kind's symbol.
    @ViewBuilder private var icon: some View {
        if let emoji = menu.valueEmoji {
            TagGlyph(emoji)
                .font(.system(size: 13))
                .fixedSize()
        } else {
            Image(systemName: Self.symbol(menu.kind))
                .font(Metrics.kindGlyphFont)
                .foregroundStyle(menu.isActive ? DS.Colour.onAccent : DS.Colour.secondary)
                .fixedSize()
                .accessibilityHidden(true)
        }
    }

    /// The kinds' symbols, as their chips draw them (a space's stack, a person, the calendar, Whose's people); Tag uses
    /// `face.smiling`, as tag menus do since tags carry emoji (`ui-redesign-rounds.md`).
    static func symbol(_ kind: SearchTabFilter.Kind) -> String {
        switch kind {
        case .space: "rectangle.stack"
        case .person: "person"
        case .tag: "face.smiling"
        case .when: "calendar"
        case .whose: "person.2"
        }
    }

    /// The index of Person's first sender entry ("Shared by Sam", after the voices), or nil.
    static func firstSenderIndex(_ items: [SearchMenuItem]) -> Int? {
        items.firstIndex { if case .sender = $0.filter { true } else { false } }
    }

    /// An entry's id: Whose by its slug, a sender by its place among the senders (`search.menu.person.sender.<i>`),
    /// the rest by index.
    static func itemID(_ item: SearchMenuItem, index i: Int, kind: SearchTabFilter.Kind,
                       in items: [SearchMenuItem]) -> String {
        if kind == .whose { return AX.Search.filterMenuItem(kind.rawValue, whoseSlug(item)) }
        if case .sender = item.filter, let first = firstSenderIndex(items) { return AX.Search.senderMenuItem(i - first) }
        return AX.Search.filterMenuItem(kind.rawValue, "\(i)")
    }

    /// "whose.mine" → "mine".
    static func whoseSlug(_ item: SearchMenuItem) -> String {
        item.id.hasPrefix("whose.") ? String(item.id.dropFirst("whose.".count)) : item.id
    }

    /// "date.today" → "today", "time.morning" → "time.morning", the rest as they are.
    static func whenSlug(_ id: String) -> String {
        id.hasPrefix("date.") ? String(id.dropFirst("date.".count)) : id
    }

    private func toggle(_ item: SearchMenuItem, id: String) -> some View {
        Toggle(isOn: Binding(get: { item.isSelected }, set: { _ in onToggle(item.filter) })) {
            if let slot = item.slot {
                Label { Text(item.title) } icon: { MenuDot.image(slot: slot) }
            } else if let emoji = item.emoji, !emoji.isEmpty, item.title != emoji {
                // In the look chosen in Tag icons: the emoji line, or the symbol as the item's image.
                TagMenuLabel(emoji: emoji, title: item.title, emojiLine: "\(emoji)  \(item.title)")
            } else if let detail = item.detail {
                Text(item.title)
                Text(detail)
            } else {
                Text(item.title)
            }
        }
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private func whenEntry(_ pill: SearchPill) -> some View {
        switch pill.action {
        case .toggle(let filter):
            Toggle(pill.title, isOn: Binding(get: { pill.isSelected }, set: { _ in onToggle(filter) }))
                .accessibilityLabel(pill.accessibilityLabel)
                .accessibilityIdentifier(AX.Search.filterMenuItem(kind, Self.whenSlug(pill.id)))
        case .menu(let items):
            Menu {
                ForEach(items) { item in
                    if item.startsGroup { Divider() }
                    toggle(item, id: AX.Search.filterMenuItem(kind, Self.whenSlug(item.id)))
                }
            } label: {
                Text(pill.title)
            }
            .accessibilityLabel(pill.accessibilityLabel)
            .accessibilityIdentifier(AX.Search.filterMenuItem(kind, pill.id))
        case .customRange:
            Divider()
            Button(pill.isSelected ? pill.title : SearchTabCopy.customRange, action: onCustomRange)
                .accessibilityLabel(pill.accessibilityLabel)
                .accessibilityIdentifier(AX.Search.filterMenuItem(kind, "custom"))
        }
    }
}

/// One chip: an ink capsule with a leading mark (a person's colour dot, a tag's symbol or emoji, a calendar, a clock, a
/// space's stack, Whose's person), the label and ×.
struct SearchTabChipView: View {
    let chip: SearchTabChip
    let index: Int
    let onRemove: () -> Void
    @Environment(\.tagIconStyle) private var tagIconStyle

    /// A tag's emoji while Tag icons is Symbols and it has one: the symbol leads and the label loses the emoji (as
    /// `SearchChipView` does).
    private var tagSymbolEmoji: String? {
        guard chip.kind == .tag, let emoji = chip.emoji, TagSymbol.drawn(emoji, style: tagIconStyle) != nil
        else { return nil }
        return emoji
    }

    var body: some View {
        Button(action: onRemove) {
            HStack(spacing: 6) {
                leading
                if let emoji = tagSymbolEmoji {
                    TagGlyph(emoji).font(Metrics.chipFont)
                }
                let label = tagSymbolEmoji.map { SearchCopy.tagChipTitle(chip.label, emoji: $0) } ?? chip.label
                if !label.isEmpty {
                    Text(label)
                        .font(Metrics.chipFont)
                        .lineLimit(1)
                }
                Image(systemName: "xmark")
                    .font(.system(size: Metrics.height * 0.3, weight: .bold))
                    .opacity(0.7)
            }
            .foregroundStyle(DS.Colour.onInk)
            .padding(.leading, chip.kind == .tag ? Metrics.horizontal : Metrics.horizontal - 2)
            .padding(.trailing, Metrics.horizontal - 1)
            .frame(minHeight: Metrics.height)
            .background(Capsule(style: .continuous).fill(DS.Colour.ink))
            .contentShape(Capsule(style: .continuous))
            .fixedSize()
        }
        .buttonStyle(.plain)
        .frame(minHeight: Metrics.hit)
        .contentShape(Rectangle())
        .accessibilityLabel(chip.accessibilityLabel)
        .accessibilityHint("Removes this filter")
        .accessibilityAction(named: chip.removeAccessibilityLabel, onRemove)
        .accessibilityIdentifier(AX.Search.chip(index))
    }

    /// A person's (or a sender's) colour dot.
    private var personDot: some View {
        Circle()
            .fill(chip.slot.map { SpeakerPalette.colour(slot: $0).dot } ?? DS.Colour.secondary)
            .frame(width: 8, height: 8)
            .overlay { Circle().strokeBorder(DS.Colour.onInk.opacity(0.5), lineWidth: 0.5) }
    }

    @ViewBuilder private var leading: some View {
        switch chip.filter {
        case .space:
            Image(systemName: "rectangle.stack").font(Metrics.glyphFont)
        case .whose(let whose):
            Image(systemName: whose == .sharedWithMe ? "person.2" : "person").font(Metrics.glyphFont)
        case .sender:
            // A sender is drawn as a person (Liam's pick, 2026-12-17): their colour dot and name.
            personDot
        case .library(let filter):
            switch filter {
            case .person:
                personDot
            case .tag:
                EmptyView()
            case .date:
                Image(systemName: "calendar").font(Metrics.glyphFont)
            case .timeOfDay:
                Image(systemName: "clock").font(Metrics.glyphFont)
            }
        }
    }
}

/// At most five suggestions while typing (`SearchTabSuggestions.make`): an icon, the title and the kind ("Space",
/// "Person", "Tag", "Date", "Time of day"). Choosing one turns the words it matched into a chip and leaves the rest in
/// the field. Return hides them until the text changes. Reads the field's live text itself, so a keystroke redraws only
/// this list, never the results.
struct SearchTabSuggestionList: View {
    let context: SearchTabContext
    let query: SearchTabQuery
    @Binding var text: String
    @Binding var dismissedFor: String?
    let onChoose: (SearchTabSuggestion) -> Void

    var body: some View {
        let suggestions = dismissedFor == text ? [] : context.suggestions(for: text, query: query)
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(suggestions.enumerated()), id: \.element.id) { i, suggestion in
                    if i > 0 {
                        Rectangle().fill(DS.Colour.divider).frame(height: 0.5)
                            .padding(.leading, Metrics.inset + Metrics.iconWidth + 10)
                    }
                    row(suggestion, index: i)
                }
            }
            .padding(.vertical, 2)
            .background(DS.Colour.ground)
            .overlay(alignment: .bottom) {
                Rectangle().fill(DS.Colour.divider).frame(height: 0.5)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Search.suggestions)
        }
    }

    private func row(_ suggestion: SearchTabSuggestion, index i: Int) -> some View {
        Button { onChoose(suggestion) } label: {
            HStack(spacing: 10) {
                icon(suggestion)
                    .frame(width: Metrics.iconWidth)
                Text(title(suggestion))
                    .font(.body)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(suggestion.kindName)
                    .font(.footnote)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, Metrics.inset)
            .frame(minHeight: Metrics.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(suggestion.accessibilityLabel)
        .accessibilityHint("Adds this filter")
        .accessibilityIdentifier(AX.Search.suggestion(i))
    }

    /// A tag's title without its leading emoji (the icon draws it); everything else as it is.
    private func title(_ suggestion: SearchTabSuggestion) -> String {
        guard suggestion.kind == .tag, let emoji = suggestion.emoji else { return suggestion.title }
        let plain = SearchCopy.tagChipTitle(suggestion.title, emoji: emoji)
        return plain.isEmpty ? suggestion.title : plain
    }

    @ViewBuilder private func icon(_ suggestion: SearchTabSuggestion) -> some View {
        switch suggestion.kind {
        case .person:
            SpeakerDot(slot: suggestion.slot, diameter: 10)
        case .tag:
            TagGlyph(suggestion.emoji ?? "🏷️").font(.body).foregroundStyle(DS.Colour.ink)
        case .space:
            Image(systemName: "rectangle.stack")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DS.Colour.secondary)
        case .whose:
            Image(systemName: "person.2")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DS.Colour.secondary)
        case .when:
            let timeOnly = suggestion.filters.allSatisfy {
                if case .library(.timeOfDay) = $0 { true } else { false }
            }
            Image(systemName: timeOnly ? "clock" : "calendar")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DS.Colour.secondary)
        }
    }
}

private enum Metrics {
    static let inset: CGFloat = 16
    /// The kinds row: 12 pt in from each side and 5 pt between, so five capsules are about 70 pt each on a 393 pt
    /// iPhone 15, room for an icon and "Person" or "Whose" at 13 pt. 5 pt inside each capsule and 3 pt between icon and
    /// word (F2, 2026-12-17: at 7 and 4, "Whose" read "Who…" and "Person" shrank at the default text size).
    static let kindInset: CGFloat = 12
    static let kindSpacing: CGFloat = 5
    static let kindPadding: CGFloat = 5
    static let kindIconGap: CGFloat = 3
    static let kindGlyphFont = Font.system(size: 11.5, weight: .semibold)
    /// The text size from which the kinds row scrolls instead of sharing the width.
    static let kindsScrollFrom = DynamicTypeSize.xxLarge
    static let height: CGFloat = 32
    static let hit: CGFloat = 44
    static let horizontal: CGFloat = 12
    static let iconWidth: CGFloat = 22
    static let chipFont = Font.system(size: 14, weight: .semibold)
    static let glyphFont = Font.system(size: 11.5, weight: .semibold)
}
