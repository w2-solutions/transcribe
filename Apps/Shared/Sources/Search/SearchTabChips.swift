import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The chips line at the top of Search (`SearchTabQuery.chips`): one ink capsule per filter, in board order (spaces,
/// people, tags, date, time of day, Whose), then Clear. One line that scrolls sideways with faded edges, as the
/// Library search's chips do; a tap anywhere on a chip removes it.
struct SearchTabChipBar: View {
    let chips: [SearchTabChip]
    let onRemove: (SearchTabFilter) -> Void
    let onClear: () -> Void

    var body: some View {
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
                    .padding(.horizontal, 8)
                    .frame(minHeight: Metrics.hit)
                    .contentShape(Rectangle())
                    .accessibilityHint("Removes every filter and the words")
                    .accessibilityIdentifier(AX.Search.clear)
            }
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Search.chipLine)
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

    @ViewBuilder private var leading: some View {
        switch chip.filter {
        case .space:
            Image(systemName: "rectangle.stack").font(Metrics.glyphFont)
        case .whose(let whose):
            Image(systemName: whose == .sharedWithMe ? "person.2" : "person").font(Metrics.glyphFont)
        case .library(let filter):
            switch filter {
            case .person:
                Circle()
                    .fill(chip.slot.map { SpeakerPalette.colour(slot: $0).dot } ?? DS.Colour.secondary)
                    .frame(width: 8, height: 8)
                    .overlay { Circle().strokeBorder(DS.Colour.onInk.opacity(0.5), lineWidth: 0.5) }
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
    static let height: CGFloat = 32
    static let hit: CGFloat = 44
    static let horizontal: CGFloat = 12
    static let iconWidth: CGFloat = 22
    static let chipFont = Font.system(size: 14, weight: .semibold)
    static let glyphFont = Font.system(size: 11.5, weight: .semibold)
}
