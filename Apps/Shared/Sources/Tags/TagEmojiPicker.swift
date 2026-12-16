import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Chooses a tag's emoji (redesign round 2, D2): a field that takes any one emoji typed or pasted, "Default" (the tag
/// then draws its default emoji, `TagName.defaultEmoji`), and the kit's suggested emoji in groups. Content only: the
/// caller presents it in a popover (Mac) or a sheet (iPhone) and closes it in `onPick`, which runs after every choice.
///
/// `emoji` is the tag's own emoji, nil for the default. `defaultEmoji` is what "Default" draws, shown beside it: an
/// existing tag's `TagName.defaultEmoji(title:id:)`, a new tag's `TagName.newTagEmoji(title:)`. Without it, the
/// keyword emoji for `title` when there is one.
struct TagEmojiPicker: View {
    @Binding var emoji: String?
    let title: String
    let defaultEmoji: String?
    let onPick: (() -> Void)?

    init(emoji: Binding<String?>, title: String = "", defaultEmoji: String? = nil, onPick: (() -> Void)? = nil) {
        _emoji = emoji
        self.title = title
        self.defaultEmoji = defaultEmoji
        self.onPick = onPick
    }

    @State private var typed = ""
    @State private var rejected = false
    @FocusState private var fieldFocused: Bool

    @Environment(\.tagIconStyle) private var tagIconStyle

    #if os(macOS)
    private static let cell: CGFloat = 32
    private static let glyph: CGFloat = 20
    /// A symbol at the emoji's size reads heavier than the emoji (Tag icons: Symbols).
    private static let symbolGlyph: CGFloat = 16
    #else
    private static let cell: CGFloat = 44
    private static let glyph: CGFloat = 26
    private static let symbolGlyph: CGFloat = 21
    #endif

    /// Each suggested emoji with its position across all groups (the identifier's index).
    private var groups: [(group: TagName.SuggestionGroup, start: Int)] {
        var start = 0
        return TagName.suggestions.map { group in
            defer { start += group.emoji.count }
            return (group, start)
        }
    }

    /// What "Default" draws: the caller's `defaultEmoji`, else the keyword emoji for the title when there is one.
    private var defaultPreview: String? {
        if let defaultEmoji, !defaultEmoji.isEmpty { return defaultEmoji }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : TagName.keywordEmoji(t)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                field
                defaultButton
            }
            if rejected {
                Text("Type or paste one emoji.")
                    .font(DS.Typo.listMeta)
                    .foregroundStyle(DS.Colour.secondary)
                    .transition(.opacity)
            }
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12, pinnedViews: []) {
                    ForEach(groups, id: \.group.id) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.group.title)
                                .font(DS.Typo.listMeta.weight(.semibold))
                                .foregroundStyle(DS.Colour.secondary)
                                .accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cell, maximum: Self.cell + 8),
                                                         spacing: 2)],
                                      alignment: .leading, spacing: 2) {
                                ForEach(Array(entry.group.emoji.enumerated()), id: \.element) { offset, candidate in
                                    cell(candidate, index: entry.start + offset)
                                        .id(entry.start + offset)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.automatic)
            // Opens at the tag's own emoji, so a choice past the first rows shows as chosen (G4: the grid is lazy, so
            // an emoji far down was not even drawn).
            .onAppear {
                guard let emoji else { return }
                for entry in groups {
                    if let offset = entry.group.emoji.firstIndex(of: emoji) {
                        proxy.scrollTo(entry.start + offset, anchor: .center)
                        return
                    }
                }
            }
            }
        }
        #if os(macOS)
        .padding(12)
        .frame(width: 312, height: 340)
        #endif
        .animation(.easeOut(duration: 0.15), value: rejected)
        #if os(macOS)
        // Focus in the page, so Esc reaches its own exit command (back to the tags) and not the sheet under it,
        // which closed Manage Tags altogether (G4).
        .task { fieldFocused = true }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Tags.emojiPicker)
    }

    // MARK: Pieces

    private var field: some View {
        TextField("Type or paste an emoji", text: $typed)
            .textFieldStyle(.plain)
            .font(DS.Typo.listBody)
            .autocorrectionDisabled()
            .focused($fieldFocused)
            .onChange(of: typed) { _, new in accept(new) }
            .onSubmit { accept(typed, submitted: true) }
            .padding(.horizontal, 10)
            .frame(height: fieldHeight)
            .background(RoundedRectangle(cornerRadius: fieldRadius, style: .continuous).fill(DS.Colour.neutralFill))
            .accessibilityIdentifier(AX.Tags.emojiField)
    }

    private var defaultButton: some View {
        let selected = emoji == nil
        return Button {
            choose(nil)
        } label: {
            HStack(spacing: 4) {
                if let preview = defaultPreview { TagGlyph(preview) }
                Text(TagCopy.emojiDefault)
            }
            .font(DS.Typo.listBody)
            .foregroundStyle(selected ? DS.Colour.accentText : DS.Colour.ink)
            .padding(.horizontal, 10)
            .frame(height: fieldHeight)
            .background(RoundedRectangle(cornerRadius: fieldRadius, style: .continuous)
                .fill(selected ? DS.Colour.accentFill : DS.Colour.neutralFill))
            .contentShape(RoundedRectangle(cornerRadius: fieldRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(TagCopy.emojiDefault)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Uses the tag's own default emoji")
        .accessibilityIdentifier(AX.Tags.emojiDefault)
    }

    private func cell(_ candidate: String, index: Int) -> some View {
        let selected = candidate == emoji
        return Button {
            choose(candidate)
        } label: {
            TagGlyph(candidate)
                .font(.system(size: tagIconStyle == .symbols ? Self.symbolGlyph : Self.glyph))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: Self.cell, height: Self.cell)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? DS.Colour.accentFill : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? DS.Colour.accent : Color.clear, lineWidth: 1.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TagCopy.emojiAccessibilityLabel(candidate, selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(AX.Tags.emojiOption(index))
    }

    // MARK: Actions

    /// Takes the last emoji in what was typed or pasted; text with no emoji clears on Return with a hint.
    private func accept(_ text: String, submitted: Bool = false) {
        guard !text.isEmpty else { return }
        if let last = text.last(where: TagName.isEmoji) {
            typed = ""
            rejected = false
            choose(String(last))
        } else if submitted {
            typed = ""
            rejected = true
        }
    }

    private func choose(_ candidate: String?) {
        emoji = candidate.flatMap { TagName.normalisedEmoji($0) }
        onPick?()
    }

    #if os(macOS)
    private var fieldHeight: CGFloat { 28 }
    private var fieldRadius: CGFloat { 8 }
    #else
    private var fieldHeight: CGFloat { 40 }
    private var fieldRadius: CGFloat { 12 }
    #endif
}
