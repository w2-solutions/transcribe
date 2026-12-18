import SwiftUI
import TranscribeCore

public extension EnvironmentValues {
    /// How tags draw on this device (`AppSettings.tagIconStyle`), set at the root of every scene.
    @Entry var tagIconStyle: TagIconStyle = .emoji
}

/// A tag's emoji as drawn (`ui-redesign-rounds.md` "Tag icons"): the emoji itself, or while Tag icons is Symbols, its SF
/// Symbol (`TagSymbol`). Sized by the font in the environment, as the `Text` it replaces; a symbol takes the colour of
/// the text where it sits, except the five colour emoji, which keep their colour. An emoji the table does not list
/// draws the plain tag symbol (`TagSymbol.fallback`). VoiceOver reads a symbol as it read the emoji.
public struct TagGlyph: View {
    let emoji: String
    let symbolWidth: CGFloat?
    @Environment(\.tagIconStyle) private var style

    /// - Parameters:
    ///   - emoji: the emoji the tag draws (`Folder.displayEmoji`).
    ///   - symbolWidth: a width a symbol is centred in, so symbols of different widths line up in a column (an emoji is
    ///     never framed, so the emoji style draws exactly as before).
    public init(_ emoji: String, symbolWidth: CGFloat? = nil) {
        self.emoji = emoji; self.symbolWidth = symbolWidth
    }

    public var body: some View {
        if let symbol = TagSymbol.drawn(emoji, style: style) {
            Self.image(symbol)
                .frame(width: symbolWidth)
                .accessibilityLabel(Text(emoji))
        } else {
            Text(emoji)
        }
    }

    /// The symbol as text, for a line that names a tag in one `Text` ("💼 Work" as a header): the emoji when it draws
    /// as itself.
    public static func text(_ emoji: String, style: TagIconStyle) -> Text {
        guard let symbol = TagSymbol.drawn(emoji, style: style) else { return Text(verbatim: emoji) }
        let image = Text(Image(systemName: symbol.name))
        return symbol.tint.map { image.foregroundStyle($0.colour) } ?? image
    }

    @ViewBuilder private static func image(_ symbol: TagSymbol) -> some View {
        if let tint = symbol.tint {
            Image(systemName: symbol.name).foregroundStyle(tint.colour)
        } else {
            Image(systemName: symbol.name)
        }
    }
}

public extension TagSymbol.Tint {
    /// The system colour the symbol keeps (it follows light and dark like the emoji's own colour stays visible on both).
    var colour: Color {
        switch self {
        case .orange: .orange
        case .blue: .blue
        case .purple: .purple
        case .green: .green
        case .red: .red
        }
    }
}

#Preview("Tag glyphs") {
    VStack(alignment: .leading, spacing: 12) {
        ForEach(TagIconStyle.allCases, id: \.self) { style in
            HStack(spacing: 10) {
                ForEach(["💼", "💡", "🙂", "🔶", "🟢", "🦄"], id: \.self) { TagGlyph($0) }
            }
            .font(.title3)
            .foregroundStyle(DS.Colour.secondary)
            .environment(\.tagIconStyle, style)
        }
    }
    .padding()
    .screenBackground()
}
