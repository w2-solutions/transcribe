import Foundation

/// How this device draws tags (Settings → General → Tag icons; per device, never synced; decided 2026-12-11 with Liam,
/// `ui-redesign-rounds.md` "Tag icons"). Drawing only: the emoji stays the first character of the tag's stored and
/// synced name (`TagName`), and copied, shared or exported text keeps it.
public enum TagIconStyle: String, Sendable, CaseIterable {
    case emoji, symbols

    public var title: String {
        switch self {
        case .emoji: "Emoji"
        case .symbols: "Symbols"
        }
    }
}

/// The SF Symbol a tag's emoji draws as while Tag icons is Symbols. Pure.
public struct TagSymbol: Sendable, Equatable {
    /// The colour a colour emoji keeps as a symbol (🔶 🔷 🟣 🟢 🔴); every other symbol takes the colour of the text
    /// where it sits.
    public enum Tint: String, Sendable, CaseIterable { case orange, blue, purple, green, red }

    public let name: String
    public let tint: Tint?

    init(_ name: String, _ tint: Tint? = nil) {
        self.name = name; self.tint = tint
    }

    /// The symbol `emoji` draws as, or nil for an emoji the table does not list (Symbols then draws `fallback`). Variation
    /// selectors are ignored, so "❤" and "❤️" both find the heart.
    public static func symbol(for emoji: String) -> TagSymbol? {
        index[key(emoji)]
    }

    /// What a tag drawn with `emoji` shows under `style`: its symbol, or nil when it draws the emoji (the emoji style,
    /// or no emoji at all). In Symbols an emoji the table does not list draws `fallback`, so a tag never shows as a
    /// colour emoji beside grey symbols (Liam, 2026-12-18: "only show the tag look they want").
    public static func drawn(_ emoji: String, style: TagIconStyle) -> TagSymbol? {
        guard style == .symbols, !emoji.isEmpty else { return nil }
        return symbol(for: emoji) ?? fallback
    }

    /// What Symbols draws for an emoji the table does not list: a plain tag.
    public static let fallback = TagSymbol("tag")

    /// Every emoji with its symbol: the emoji picker's 88 suggestions in its own order (`TagName.suggestions`), then
    /// the 7 automatic fallbacks it does not list (`TagName.fallbacks`). The mapping Liam saw on 2026-12-11; where a
    /// first choice does not exist on iOS 27 and macOS 27 its stand-in is used (🚀 `paperplane`, ⚖️ `building.columns`).
    public static let table: [(emoji: String, symbol: TagSymbol)] = [
        // Work
        ("💼", TagSymbol("briefcase")), ("🤝", TagSymbol("bubble.left.and.bubble.right")), ("📞", TagSymbol("phone")),
        ("📈", TagSymbol("chart.line.uptrend.xyaxis")), ("📊", TagSymbol("chart.bar")), ("🗂️", TagSymbol("folder")),
        ("📅", TagSymbol("calendar")), ("✅", TagSymbol("checkmark.circle")), ("📝", TagSymbol("square.and.pencil")),
        ("📌", TagSymbol("pin")), ("💻", TagSymbol("laptopcomputer")),
        ("🧑‍💻", TagSymbol("chevron.left.forwardslash.chevron.right")), ("👥", TagSymbol("person.2")),
        ("🏢", TagSymbol("building.2")),
        // Ideas and learning
        ("💡", TagSymbol("lightbulb")), ("🧠", TagSymbol("brain")), ("📚", TagSymbol("books.vertical")),
        ("🎓", TagSymbol("graduationcap")), ("🔬", TagSymbol("atom")), ("🧪", TagSymbol("testtube.2")),
        ("✏️", TagSymbol("pencil")), ("🗒️", TagSymbol("note.text")), ("🔍", TagSymbol("magnifyingglass")),
        ("🧩", TagSymbol("puzzlepiece")), ("🎯", TagSymbol("target")), ("🚀", TagSymbol("paperplane")),
        ("🎨", TagSymbol("paintpalette")),
        // People and life
        ("🙂", TagSymbol("face.smiling")), ("👨‍👩‍👧", TagSymbol("figure.2.and.child.holdinghands")),
        ("🫂", TagSymbol("figure.2.arms.open")), ("❤️", TagSymbol("heart")), ("🏠", TagSymbol("house")),
        ("👶", TagSymbol("stroller")), ("🐾", TagSymbol("pawprint")), ("🙏", TagSymbol("hands.and.sparkles")),
        ("🎉", TagSymbol("party.popper")), ("🎂", TagSymbol("birthday.cake")), ("📔", TagSymbol("book.closed")),
        ("🛒", TagSymbol("cart")),
        // Health and activity
        ("🩺", TagSymbol("stethoscope")), ("💪", TagSymbol("dumbbell")), ("🏃", TagSymbol("figure.run")),
        ("🧘", TagSymbol("figure.mind.and.body")), ("🚴", TagSymbol("figure.outdoor.cycle")),
        ("⚽", TagSymbol("soccerball")), ("🏊", TagSymbol("figure.pool.swim")), ("🍎", TagSymbol("carrot")),
        ("😴", TagSymbol("bed.double")), ("💊", TagSymbol("pills")), ("🥗", TagSymbol("fork.knife")),
        ("🌞", TagSymbol("sun.max")),
        // Places and travel
        ("✈️", TagSymbol("airplane")), ("🚗", TagSymbol("car")), ("🚆", TagSymbol("tram")),
        ("🏖️", TagSymbol("beach.umbrella")), ("🏔️", TagSymbol("mountain.2")), ("🗺️", TagSymbol("map")),
        ("🏕️", TagSymbol("tent")), ("🌏", TagSymbol("globe.asia.australia")), ("🇦🇺", TagSymbol("flag")),
        ("🏙️", TagSymbol("building.2.crop.circle")), ("⛵", TagSymbol("sailboat")),
        ("🧳", TagSymbol("suitcase.rolling")),
        // Money and things
        ("💰", TagSymbol("banknote")), ("💳", TagSymbol("creditcard")), ("🧾", TagSymbol("receipt")),
        ("⚖️", TagSymbol("building.columns")), ("🔧", TagSymbol("wrench.adjustable")),
        ("🛠️", TagSymbol("wrench.and.screwdriver")), ("📦", TagSymbol("shippingbox")), ("🎁", TagSymbol("gift")),
        ("🍳", TagSymbol("frying.pan")), ("☕", TagSymbol("cup.and.saucer")), ("🎵", TagSymbol("music.note")),
        ("🎙️", TagSymbol("mic")),
        // Symbols
        ("❗", TagSymbol("exclamationmark")), ("❓", TagSymbol("questionmark")), ("🔥", TagSymbol("flame")),
        ("🌿", TagSymbol("leaf")), ("🌊", TagSymbol("water.waves")), ("🍀", TagSymbol("suit.club")),
        ("🔶", TagSymbol("diamond.fill", .orange)), ("🔷", TagSymbol("diamond.fill", .blue)),
        ("🟣", TagSymbol("circle.fill", .purple)), ("🟢", TagSymbol("circle.fill", .green)),
        ("🔴", TagSymbol("circle.fill", .red)), ("🌸", TagSymbol("camera.macro")), ("🌱", TagSymbol("tree")),
        // The automatic fallbacks the picker does not list
        ("🔖", TagSymbol("bookmark")), ("🍋", TagSymbol("drop")), ("🪴", TagSymbol("tree.circle")),
        ("🎈", TagSymbol("balloon")), ("🪁", TagSymbol("wind")), ("🌙", TagSymbol("moon")),
        ("🔆", TagSymbol("sparkles")),
    ]

    private static let index: [String: TagSymbol] = {
        var index: [String: TagSymbol] = [:]
        for entry in table { index[key(entry.emoji)] = entry.symbol }
        return index
    }()

    /// The emoji without variation selectors (U+FE0E, U+FE0F), which typing and pasting add or leave out.
    private static func key(_ emoji: String) -> String {
        String(String.UnicodeScalarView(emoji.unicodeScalars.filter { $0.value != 0xFE0E && $0.value != 0xFE0F }))
    }
}
