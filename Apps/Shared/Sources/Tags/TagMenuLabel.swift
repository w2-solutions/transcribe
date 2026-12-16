import SwiftUI
import TranscribeCore
import TranscribeDesign

/// A tag as a menu item (`ui-redesign-rounds.md` "Tag icons"): its emoji and title as one line, exactly as before, or
/// while Tag icons is Symbols, its title with the symbol as the item's image. System menus tint template images, so a
/// colour emoji's symbol is an original image in its colour, as `MenuDot` draws a person's dot. A tag named only by an
/// emoji, or one whose emoji has no symbol, keeps the line.
struct TagMenuLabel: View {
    let emoji: String
    let title: String
    /// What the item reads with emoji: "💼 Work" (the search's Tag menu) or "💼  Work" (the row menu).
    let emojiLine: String
    @Environment(\.tagIconStyle) private var style

    var body: some View {
        if !title.isEmpty, let symbol = TagSymbol.drawn(emoji, style: style) {
            Label { Text(title) } icon: { Self.image(symbol) }
        } else {
            Text(emojiLine)
        }
    }

    private static func image(_ symbol: TagSymbol) -> Image {
        guard let tint = symbol.tint else { return Image(systemName: symbol.name) }
        #if os(iOS)
        let image = UIImage(systemName: symbol.name)?.withTintColor(tint.systemColour, renderingMode: .alwaysOriginal)
        return image.map(Image.init(uiImage:)) ?? Image(systemName: symbol.name)
        #else
        let config = NSImage.SymbolConfiguration(paletteColors: [tint.systemColour])
        guard let image = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return Image(systemName: symbol.name) }
        image.isTemplate = false
        return Image(nsImage: image)
        #endif
    }
}

private extension TagSymbol.Tint {
    /// The platform's system colour, as `TagSymbol.Tint.colour` (light and dark).
    #if os(iOS)
    var systemColour: UIColor {
        switch self {
        case .orange: .systemOrange
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .green: .systemGreen
        case .red: .systemRed
        }
    }
    #else
    var systemColour: NSColor {
        switch self {
        case .orange: .systemOrange
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .green: .systemGreen
        case .red: .systemRed
        }
    }
    #endif
}
