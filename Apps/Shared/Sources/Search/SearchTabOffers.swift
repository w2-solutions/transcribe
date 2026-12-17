import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// What Search offers before anything is typed (board A2-iPhone-Search): Spaces (one line of pills that scrolls
/// sideways), People (a disc with the name under it, the first five; the rest under More), Tags (pills that wrap, with
/// "Manage tags…" at the heading's right), When (Today, Yesterday, Last 7 days, Last 30 days, Month ▾, Time of day ▾,
/// Custom range…) and Whose (Mine, Shared with me). Every pill adds its filter as a chip, or takes it off when it is
/// already on. The sections and what each pill does are `SearchTabModel.sections`.
struct SearchTabOffers: View {
    let sections: [SearchTabSection]
    let onToggle: (SearchTabFilter) -> Void
    let onCustomRange: () -> Void
    let onManageTags: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.sectionGap) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: Metrics.headingGap) {
                    heading(section)
                    content(section)
                }
            }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Search.offers)
    }

    // MARK: Headings

    @ViewBuilder private func heading(_ section: SearchTabSection) -> some View {
        if section.showsManageTags {
            SectionHeading(section.title, style: .list, id: AX.Search.heading(section.kind.rawValue)) {
                Button(SearchTabCopy.manageTags, action: onManageTags)
                    .buttonStyle(.plain)
                    .scaledFont(size: 13, weight: .medium, relativeTo: .footnote)
                    .foregroundStyle(DS.Colour.accentText)
                    .frame(minHeight: Metrics.hit)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier(AX.Search.manageTags)
            }
            .padding(.horizontal, Metrics.inset - 4)
        } else {
            SectionHeading(section.title, style: .list, id: AX.Search.heading(section.kind.rawValue))
                .padding(.horizontal, Metrics.inset - 4)
        }
    }

    // MARK: Sections

    @ViewBuilder private func content(_ section: SearchTabSection) -> some View {
        switch section.kind {
        case .spaces:
            ScrollView(.horizontal) {
                HStack(spacing: Metrics.pillGap) {
                    ForEach(Array(section.pills.enumerated()), id: \.element.id) { i, pill in
                        pillView(pill, id: AX.Search.space(i))
                    }
                }
                .padding(.horizontal, Metrics.inset)
            }
            .scrollIndicators(.hidden)
        case .people:
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Metrics.personGap) {
                    ForEach(Array(section.pills.enumerated()), id: \.element.id) { i, pill in
                        personView(pill, id: AX.Search.personItem(i))
                    }
                    if !section.more.isEmpty {
                        moreView(section.more, firstIndex: section.pills.count)
                    }
                }
                .padding(.horizontal, Metrics.inset)
            }
            .scrollIndicators(.hidden)
        case .tags, .when, .whose:
            VStack(alignment: .leading, spacing: 0) {
                if let empty = section.emptyText {
                    Text(empty)
                        .scaledFont(size: 15, relativeTo: .subheadline)
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(minHeight: Metrics.hit, alignment: .leading)
                        .accessibilityIdentifier(AX.Search.noTagsYet)
                }
                FlowLayout(spacing: Metrics.pillGap, lineSpacing: 0) {
                    ForEach(Array(section.pills.enumerated()), id: \.element.id) { i, pill in
                        pillView(pill, id: Self.pillID(pill, kind: section.kind, index: i))
                    }
                }
            }
            .padding(.horizontal, Metrics.inset)
        }
    }

    /// A pill's test id: the existing `search.*` ids (`AX.Search`), by section and the kit's pill id.
    static func pillID(_ pill: SearchPill, kind: SearchTabSection.Kind, index i: Int) -> String {
        switch kind {
        case .spaces: return AX.Search.space(i)
        case .people: return AX.Search.personItem(i)
        case .tags: return AX.Search.tagItem(i)
        case .whose: return pill.id == "whose.shared" ? AX.Search.whoseShared : AX.Search.whoseMine
        case .when:
            switch pill.id {
            case "month": return AX.Search.monthMenu
            case "time": return AX.Search.timeMenu
            case "custom": return AX.Search.customRange
            default: return AX.Search.dateItem(String(pill.id.dropFirst("date.".count)))
            }
        }
    }

    /// A menu item's test id: `search.when.<slug>` for a date, `search.when.time.<raw>` for a time of day.
    static func menuItemID(_ item: SearchMenuItem) -> String {
        if item.id.hasPrefix("time.") { return AX.Search.timeItem(String(item.id.dropFirst("time.".count))) }
        if item.id.hasPrefix("date.") { return AX.Search.dateItem(String(item.id.dropFirst("date.".count))) }
        return "search.menu.\(item.id)"
    }

    // MARK: Pills

    @ViewBuilder private func pillView(_ pill: SearchPill, id: String) -> some View {
        switch pill.action {
        case .toggle(let filter):
            Button { onToggle(filter) } label: { SearchTabPillLabel(pill: pill) }
                .buttonStyle(.plain)
                .modifier(PillAccessibility(pill: pill, id: id))
        case .customRange:
            Button(action: onCustomRange) { SearchTabPillLabel(pill: pill) }
                .buttonStyle(.plain)
                .modifier(PillAccessibility(pill: pill, id: id))
        case .menu(let items):
            // No `Section` in the menu: on iOS 27 the ids of items inside a menu's section do not reach XCUITest.
            Menu {
                ForEach(items) { item in
                    if item.startsGroup { Divider() }
                    Toggle(isOn: Binding(get: { item.isSelected }, set: { _ in onToggle(item.filter) })) {
                        if let detail = item.detail {
                            Text(item.title)
                            Text(detail)
                        } else {
                            Text(item.title)
                        }
                    }
                    .accessibilityLabel(item.accessibilityLabel)
                    .accessibilityIdentifier(Self.menuItemID(item))
                }
            } label: {
                SearchTabPillLabel(pill: pill)
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .modifier(PillAccessibility(pill: pill, id: id))
        }
    }

    /// The board's person: a 52 pt disc in their colour with the name under it; chosen, an accent ring.
    @ViewBuilder private func personView(_ pill: SearchPill, id: String) -> some View {
        if case .toggle(let filter) = pill.action {
            Button { onToggle(filter) } label: {
                VStack(spacing: 6) {
                    PersonDisc(initial: TimelinePeople.initial(pill.title), slot: pill.slot,
                               diameter: Metrics.personDisc)
                        .padding(3)
                        .overlay {
                            Circle().strokeBorder(pill.isSelected ? DS.Colour.accent : .clear, lineWidth: 2)
                        }
                    Text(pill.title)
                        .scaledFont(size: 12, weight: pill.isSelected ? .semibold : .regular, relativeTo: .caption)
                        .foregroundStyle(pill.isSelected ? DS.Colour.accentText : DS.Colour.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(width: Metrics.personWidth)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(PillAccessibility(pill: pill, id: id))
        }
    }

    /// The people past the first five, in a menu under a "More" disc.
    private func moreView(_ more: [SearchPill], firstIndex: Int) -> some View {
        Menu {
            ForEach(Array(more.enumerated()), id: \.element.id) { offset, pill in
                if case .toggle(let filter) = pill.action {
                    Toggle(pill.title, isOn: Binding(get: { pill.isSelected }, set: { _ in onToggle(filter) }))
                        .accessibilityLabel(pill.accessibilityLabel)
                        .accessibilityIdentifier(AX.Search.personItem(firstIndex + offset))
                }
            }
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(DS.Colour.neutralFill)
                    .frame(width: Metrics.personDisc, height: Metrics.personDisc)
                    .overlay {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(DS.Colour.secondary)
                    }
                    .padding(3)
                Text(SearchTabCopy.morePeople)
                    .scaledFont(size: 12, relativeTo: .caption)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
            }
            .frame(width: Metrics.personWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(more.contains(where: \.isSelected) ? "More people, some chosen" : "More people")
        .accessibilityIdentifier(AX.Search.morePeople)
    }
}

/// A pill as the board draws it: 36 pt high, 14 pt medium, on white at 75 % (accent fill and accent text when on); a
/// tag's symbol or emoji first; a menu's chevron last. Its touch area is 44 pt high.
struct SearchTabPillLabel: View {
    let pill: SearchPill

    var body: some View {
        HStack(spacing: 6) {
            if let emoji = pill.emoji {
                TagGlyph(emoji)
                    .scaledFont(size: 14, relativeTo: .subheadline)
            }
            Text(pill.title)
                .scaledFont(size: 14, weight: pill.isSelected ? .semibold : .medium, relativeTo: .subheadline)
                .lineLimit(1)
            if pill.isMenu {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(0.7)
            }
        }
        .foregroundStyle(pill.isSelected ? DS.Colour.accentText : DS.Colour.ink)
        .padding(.horizontal, 14)
        .frame(minHeight: Metrics.pillHeight)
        .background {
            Capsule(style: .continuous)
                .fill(pill.isSelected ? DS.Colour.accentFill : DS.Colour.surface.opacity(0.75))
        }
        .contentShape(Capsule(style: .continuous))
        .fixedSize()
        .frame(minHeight: Metrics.hit)
        .contentShape(Rectangle())
    }
}

private struct PillAccessibility: ViewModifier {
    let pill: SearchPill
    let id: String
    @Environment(\.tagIconStyle) private var tagIconStyle

    /// A tag pill's glyph for UI tests (the label reads "Tag, Work" either way): "symbol" while Tag icons is Symbols and
    /// its emoji has one, else "emoji"; empty for a pill with no emoji.
    private var glyphValue: String {
        guard let emoji = pill.emoji else { return "" }
        return TagSymbol.drawn(emoji, style: tagIconStyle) == nil ? "emoji" : "symbol"
    }

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(pill.accessibilityLabel)
            .accessibilityValue(glyphValue)
            .accessibilityAddTraits(pill.isSelected ? .isSelected : [])
            .accessibilityHint(pill.isMenu ? "Shows choices" : pill.isSelected ? "Removes this filter" : "Adds this filter")
            .accessibilityIdentifier(id)
    }
}

private enum Metrics {
    static let inset: CGFloat = 16
    static let sectionGap: CGFloat = 18
    static let headingGap: CGFloat = 6
    static let pillGap: CGFloat = 8
    static let pillHeight: CGFloat = 36
    static let hit: CGFloat = 44
    static let personGap: CGFloat = 10
    static let personWidth: CGFloat = 58
    static let personDisc: CGFloat = 52
}
