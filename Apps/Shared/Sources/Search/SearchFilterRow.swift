import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The search's filter row (redesign round 3): three quiet menu buttons, Person, Tag and When, with Clear at the
/// trailing end once anything is on (it keeps the iPhone chip bar's or the Mac sidebar's tag); under them, once a
/// filter is on, a filled chip for each (a person with their colour dot, a tag with its emoji, a date, a time of day),
/// each removed by a tap. The buttons keep their place as chips come and go; many chips scroll sideways.
///
/// iPhone: it takes the chip bar's place while search is open. Mac: always under the list's search field.
struct SearchFilterRow: View {
    @Binding var query: LibraryQuery
    /// The search field's live text: Clear shows while it holds words, and empties it.
    @Binding var keyword: String
    let context: SearchContext
    /// Mac: the sidebar's tag, which already scopes the list: shown checked and disabled in the Tag menu.
    var scopeTagID: UUID? = nil

    @State private var isShowingCustomRange = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let chips = context.chips(query)
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            HStack(spacing: 8) {
                personMenu
                tagMenu
                whenMenu
                Spacer(minLength: 4)
                if query.hasFilterChips || !keyword.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(SearchCopy.clear) {
                        withAnimation(reduceMotion ? nil : .snappy) {
                            query.clearAll()
                            keyword = ""
                        }
                    }
                    .buttonStyle(.plain)
                    .font(Metrics.buttonFont)
                    .foregroundStyle(DS.Colour.accentText)
                    .frame(minHeight: Metrics.hit)
                    .contentShape(Rectangle())
                    .accessibilityHint("Removes every filter and the search words")
                    .accessibilityIdentifier(AX.Search.clear)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, Metrics.inset)
            if !chips.isEmpty {
                chipLine(chips)
                    .transition(.opacity)
            }
        }
        .padding(.vertical, Metrics.verticalPadding)
        .animation(reduceMotion ? nil : .snappy, value: chips.map(\.id))
        .animation(reduceMotion ? nil : .snappy, value: chips.isEmpty)
        .sheet(isPresented: $isShowingCustomRange) {
            CustomRangeSheet(environment: context.environment, current: query.dateRange) { from, to in
                query.add(.date(.custom(from: from, to: to)))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Search.filterRow)
    }

    /// The chips, on a line of their own so the three buttons never move. iPhone: one line that scrolls sideways and
    /// fades at its edges. Mac: they wrap onto more lines (a mouse has no sideways swipe).
    @ViewBuilder private func chipLine(_ chips: [SearchChip]) -> some View {
        let views = ForEach(Array(chips.enumerated()), id: \.element.id) { i, chip in
            SearchChipView(chip: chip, index: i) {
                withAnimation(reduceMotion ? nil : .snappy) { query.remove(chip.filter) }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
        #if os(iOS)
        ScrollView(.horizontal) {
            HStack(spacing: 6) { views }
                .padding(.horizontal, Metrics.inset)
        }
        .scrollIndicators(.hidden)
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 12)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 12)
            }
        }
        #else
        FlowLayout(spacing: 6, lineSpacing: 6) { views }
            .padding(.horizontal, Metrics.inset)
        #endif
    }

    // MARK: Menus

    /// The When menu's first presets; the month-long ones (This month, Last month, This year) open from Month, with
    /// the named months that hold a recording, and the times of day from Time of day, so the whole menu (seven rows)
    /// fits above the iPhone's keyboard.
    static let mainPresets: [DateRangeFilter] = [.today, .yesterday, .last7Days, .last30Days]
    static let monthPresets: [DateRangeFilter] = [.thisMonth, .lastMonth, .thisYear]

    private func binding(_ filter: SearchFilter) -> Binding<Bool> {
        Binding(get: { query.contains(filter) }, set: { _ in query.toggle(filter) })
    }

    private var personMenu: some View {
        Menu {
            if context.people.isEmpty {
                Text(SearchCopy.noPeople)
            }
            ForEach(Array(context.people.enumerated()), id: \.element.id) { i, person in
                Toggle(isOn: binding(.person(person.id))) {
                    Label { Text(person.name) } icon: { MenuDot.image(slot: person.slot) }
                }
                .accessibilityIdentifier(AX.Search.personItem(i))
            }
        } label: {
            SearchMenuLabel(title: SearchCopy.person, isActive: !query.personIDs.isEmpty)
        }
        .modifier(QuietMenuStyle())
        .accessibilityLabel(SearchCopy.person)
        .accessibilityValue(chosen(.person))
        .accessibilityHint("Shows recordings with a person")
        .accessibilityIdentifier(AX.Search.personButton)
    }

    private var tagMenu: some View {
        Menu {
            if context.tags.isEmpty {
                Text(SearchCopy.noTags)
            }
            ForEach(Array(context.tags.enumerated()), id: \.element.id) { i, tag in
                if tag.id == scopeTagID {
                    Toggle(isOn: .constant(true)) {
                        TagMenuLabel(emoji: tag.emoji, title: tag.title, emojiLine: tag.displayName)
                    }
                    .disabled(true)
                    .accessibilityIdentifier(AX.Search.tagItem(i))
                } else {
                    Toggle(isOn: binding(.tag(tag.id))) {
                        TagMenuLabel(emoji: tag.emoji, title: tag.title, emojiLine: tag.displayName)
                    }
                    .accessibilityIdentifier(AX.Search.tagItem(i))
                }
            }
        } label: {
            SearchMenuLabel(title: SearchCopy.tag, isActive: !query.selectedTagIDs.isEmpty)
        }
        .modifier(QuietMenuStyle())
        .accessibilityLabel(SearchCopy.tag)
        .accessibilityValue(chosen(.tag))
        .accessibilityHint("Shows recordings with a tag")
        .accessibilityIdentifier(AX.Search.tagButton)
    }

    private var whenMenu: some View {
        let environment = context.environment
        let customOn: Bool = {
            switch query.dateRange {
            case .custom?, .day?: true
            default: false
            }
        }()
        // No `Section` here: on iOS 27 the identifiers of items inside a menu's section do not reach XCUITest.
        return Menu {
            Group {
                ForEach(SearchFilterRow.mainPresets, id: \.self) { range in
                    Toggle(range.title(in: environment), isOn: binding(.date(range)))
                        .accessibilityIdentifier(AX.Search.dateItem(SearchCopy.slug(range)))
                }
                Menu(SearchCopy.month) {
                    ForEach(SearchFilterRow.monthPresets, id: \.self) { range in
                        Toggle(range.title(in: environment), isOn: binding(.date(range)))
                            .accessibilityIdentifier(AX.Search.dateItem(SearchCopy.slug(range)))
                    }
                    if !context.months.isEmpty {
                        Divider()
                        ForEach(context.months, id: \.self) { month in
                            Toggle(month.title(in: environment), isOn: binding(.date(month)))
                                .accessibilityIdentifier(AX.Search.dateItem(SearchCopy.slug(month)))
                        }
                    }
                }
                .accessibilityIdentifier(AX.Search.monthMenu)
                Menu(SearchCopy.timeOfDay) {
                    ForEach(SearchMenus.timesOfDay, id: \.self) { time in
                        Toggle(isOn: binding(.timeOfDay(time))) {
                            #if os(iOS)
                            Text(time.title)
                            Text(time.hoursText)
                            #else
                            Text("\(time.title)  \(time.hoursText)")
                            #endif
                        }
                        .accessibilityLabel(time.accessibilityLabel)
                        .accessibilityIdentifier(AX.Search.timeItem(time.rawValue))
                    }
                }
                .accessibilityIdentifier(AX.Search.timeMenu)
            }
            Divider()
            Toggle(isOn: Binding(get: { customOn }, set: { _ in isShowingCustomRange = true })) {
                Text(customOn ? "\(SearchCopy.customRange.dropLast()) · \(query.dateRange?.label(in: environment) ?? "")"
                              : SearchCopy.customRange)
            }
            .accessibilityIdentifier(AX.Search.customRange)
        } label: {
            SearchMenuLabel(title: SearchCopy.when, isActive: query.dateRange != nil || query.timeOfDay != nil)
        }
        .modifier(QuietMenuStyle())
        .accessibilityLabel(SearchCopy.when)
        .accessibilityValue(chosen(.when))
        .accessibilityHint("Shows recordings from a date or time of day")
        .accessibilityIdentifier(AX.Search.whenButton)
    }

    /// The button's VoiceOver value: what is chosen in it ("Karan, Liam"), or "None".
    private func chosen(_ kind: SearchFilter.Kind) -> String {
        let labels = context.chips(query).filter { $0.kind == kind }.map(\.label)
        return labels.isEmpty ? "None" : labels.joined(separator: ", ")
    }
}

// MARK: - Pieces

/// Platform sizes of the row: the iPhone's 44 pt touch targets on 32 pt capsules; the Mac's 24 pt capsules.
private enum Metrics {
    #if os(iOS)
    static let inset: CGFloat = 20
    static let height: CGFloat = 32
    static let hit: CGFloat = 44
    static let verticalPadding: CGFloat = 4
    /// Between the buttons' line and the chips' line (their 44 pt touch areas overlap by design).
    static let lineGap: CGFloat = -4
    static let buttonFont = Font.system(size: 14, weight: .medium)
    static let chipFont = Font.system(size: 14, weight: .semibold)
    static let horizontal: CGFloat = 12
    static let quietsWhenIdle = false
    #else
    static let inset: CGFloat = 16
    static let height: CGFloat = 24
    static let hit: CGFloat = 24
    static let verticalPadding: CGFloat = 2
    static let lineGap: CGFloat = 6
    static let buttonFont = Font.system(size: 12, weight: .medium)
    static let chipFont = Font.system(size: 12, weight: .semibold)
    static let horizontal: CGFloat = 10
    static let quietsWhenIdle = true
    #endif
}

/// "Person ⌄": a quiet capsule (neutral fill, ink text). On the Mac, where the row always shows under the field, the
/// title is secondary until something in it is chosen, so an unused row stays quiet.
private struct SearchMenuLabel: View {
    let title: String
    let isActive: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(Metrics.buttonFont)
            Image(systemName: "chevron.down")
                .font(.system(size: Metrics.height * 0.3, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
        }
        .foregroundStyle(Metrics.quietsWhenIdle && !isActive ? DS.Colour.secondary : DS.Colour.ink)
        .lineLimit(1)
        .padding(.horizontal, Metrics.horizontal)
        .frame(minHeight: Metrics.height)
        .background(Capsule(style: .continuous).fill(DS.Colour.neutralFill))
        .contentShape(Capsule(style: .continuous))
        .fixedSize()
    }
}

/// The menu buttons draw their own label, with no indicator or bezel.
private struct QuietMenuStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        #else
        content
            .buttonStyle(.plain)
            .tint(DS.Colour.ink)   // menu glyphs and checkmarks in ink
            .frame(minHeight: Metrics.hit)
            .contentShape(Rectangle())
        #endif
    }
}

/// One active filter: filled ink with `onInk` text, the person's colour dot or a date or time glyph, the label and an
/// ×. A tap anywhere on it removes it (VoiceOver: "Person, Karan", hint "Removes this filter").
struct SearchChipView: View {
    let chip: SearchChip
    let index: Int
    let onRemove: () -> Void
    @Environment(\.tagIconStyle) private var tagIconStyle

    /// A tag's emoji while Tag icons is Symbols and it has one: the symbol leads and the label loses the emoji.
    private var tagSymbolEmoji: String? {
        guard case .tag = chip.filter, let emoji = chip.emoji, TagSymbol.drawn(emoji, style: tagIconStyle) != nil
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

    @ViewBuilder private var leading: some View {
        switch chip.filter {
        case .person:
            Circle()
                .fill(chip.slot.map { SpeakerPalette.colour(slot: $0).dot } ?? DS.Colour.secondary)
                .frame(width: 8, height: 8)
                .overlay { Circle().strokeBorder(DS.Colour.onInk.opacity(0.5), lineWidth: 0.5) }
        case .tag:
            EmptyView()
        case .date:
            Image(systemName: "calendar").font(.system(size: Metrics.height * 0.36, weight: .semibold))
        case .timeOfDay:
            Image(systemName: "clock").font(.system(size: Metrics.height * 0.36, weight: .semibold))
        }
    }
}
