import Foundation

/// A tag's emoji and title, kept in its one synced name (redesign round 2, decision D2; no schema change). A tag with
/// an emoji is named "<emoji> <title>" ("💼 Work"); a tag without one is just its title ("Work") and draws a default
/// emoji (`defaultEmoji`), so every tag always shows an emoji. Pure.
public enum TagName {
    /// A name split into its leading emoji (nil when it has none) and its title (the rest, trimmed). "💼 Work" →
    /// ("💼", "Work"); "💼Work" → ("💼", "Work"); "Work" → (nil, "Work"); "1 on 1" → (nil, "1 on 1"); a name that is only
    /// an emoji ("💼") → ("💼", "").
    public static func split(_ name: String) -> (emoji: String?, title: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, isEmoji(first) else { return (nil, trimmed) }
        let rest = trimmed.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(first), rest)
    }

    /// The stored name for an emoji and a title: "💼 Work", or the trimmed title alone when `emoji` is nil, empty or not
    /// one emoji. A title that carries its own leading emoji keeps it unless `emoji` replaces it.
    public static func compose(emoji: String?, title: String) -> String {
        let own = split(title)
        let chosen = emoji.flatMap(normalisedEmoji) ?? own.emoji
        guard let chosen else { return own.title }
        return own.title.isEmpty ? chosen : "\(chosen) \(own.title)"
    }

    /// The emoji `text` holds when it is exactly one emoji (surrounding spaces ignored), else nil.
    public static func normalisedEmoji(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 1, let c = trimmed.first, isEmoji(c) else { return nil }
        return trimmed
    }

    /// Whether a character draws as an emoji. Handles ZWJ sequences ("👨‍👩‍👧"), flags ("🇦🇺", "🏴󠁧󠁢󠁥󠁮󠁧󠁿"), skin tones ("👍🏽"),
    /// keycaps ("1️⃣", "#️⃣") and variation selectors ("❤️"). A bare digit, "#" or "*" (Unicode calls them emoji too) is
    /// not one, nor is a text-style symbol without the emoji variation selector ("©", "™").
    public static func isEmoji(_ c: Character) -> Bool {
        let scalars = c.unicodeScalars
        guard let first = scalars.first else { return false }
        if scalars.contains(where: { $0.value == 0x20E3 }) { return true }          // keycap: "1️⃣"
        if first.isASCII { return false }                                         // "1", "#", "*" (no keycap)
        let props = first.properties
        if props.isEmojiPresentation { return true }                               // "💼", flags, "🏴…" tag sequences
        guard props.isEmoji else { return false }
        if scalars.contains(where: { $0.value == 0xFE0F }) { return true }        // "❤️", "✈️"
        if scalars.contains(where: { $0.properties.isEmojiModifier }) { return true }   // "☝🏽"
        return scalars.contains { $0.value == 0x200D }                            // a ZWJ sequence from a text base
    }

    // MARK: Default emoji

    /// The emoji a tag without its own draws: the first word of its title found in `keywords` ("Client meetings" →
    /// 💼), else a stable pick from `fallbacks` by the tag's id bytes (the same on every device and launch; never
    /// `Hasher`, which is seeded per launch).
    public static func defaultEmoji(title: String, id: UUID) -> String {
        keywordEmoji(title) ?? fallbackEmoji(id: id)
    }

    /// The keyword default for a title, or nil. Words are matched case-insensitively, also as a plural ("ideas").
    public static func keywordEmoji(_ title: String) -> String? {
        let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        for word in words {
            if let emoji = keywordIndex[word] { return emoji }
            if word.hasSuffix("s"), let emoji = keywordIndex[String(word.dropLast())] { return emoji }
            if word.hasSuffix("es"), let emoji = keywordIndex[String(word.dropLast(2))] { return emoji }
        }
        return nil
    }

    /// The emoji a tag being created gets when the user chose none (a tag has no id until it is created, so this is
    /// stored as the tag's own emoji, and what the create row and the emoji picker's "Default" show is what it gets):
    /// the keyword emoji for the title, else a steady pick from `fallbacks` by the title (FNV-1a over its lowercased
    /// UTF-8), so it stays put while the same name is typed.
    public static func newTagEmoji(title: String) -> String {
        if let keyword = keywordEmoji(title) { return keyword }
        var hash: UInt32 = 2_166_136_261
        for byte in title.lowercased().utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return fallbacks[Int(hash % UInt32(fallbacks.count))]
    }

    /// The fallback pick: FNV-1a over the id's 16 bytes, modulo `fallbacks.count`.
    public static func fallbackEmoji(id: UUID) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let u = id.uuid
        for byte in [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15] {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return fallbacks[Int(hash % UInt64(fallbacks.count))]
    }

    /// Keyword → emoji, in the order they are listed (a keyword listed twice keeps its first emoji).
    public static let keywords: [(emoji: String, words: [String])] = [
        ("💼", ["work", "job", "office", "client", "business", "project", "career"]),
        ("🤝", ["meeting", "standup", "sync", "catchup", "workshop", "interview"]),
        ("📞", ["call", "phone", "zoom", "teams"]),
        ("💡", ["idea", "brainstorm", "inspiration"]),
        ("🙂", ["personal", "me", "private", "self"]),
        ("📔", ["journal", "diary", "reflection"]),
        ("🏠", ["home", "house", "household"]),
        ("👨‍👩‍👧", ["family", "kid", "child", "children", "mum", "mom", "dad", "parent"]),
        ("🫂", ["friend", "mate", "social"]),
        ("❤️", ["love", "partner", "relationship", "wedding"]),
        ("🩺", ["health", "doctor", "medical", "gp", "physio", "therapy", "appointment"]),
        ("💪", ["fitness", "gym", "workout", "training", "sport", "exercise", "run", "running"]),
        ("📚", ["study", "school", "uni", "university", "class", "lecture", "course", "learning", "lesson", "exam"]),
        ("🔬", ["research", "science", "experiment"]),
        ("✈️", ["travel", "trip", "holiday", "flight", "vacation"]),
        ("💰", ["money", "finance", "budget", "bank", "tax", "invoice", "payment", "investment"]),
        ("📈", ["sales", "marketing", "growth", "strategy"]),
        ("💻", ["code", "dev", "engineering", "tech", "software"]),
        ("🎨", ["design", "art", "creative"]),
        ("🎵", ["music", "song", "band", "rehearsal"]),
        ("🎙️", ["podcast", "memo", "dictation"]),
        ("📝", ["note", "notes", "minutes", "draft"]),
        ("✅", ["todo", "task", "action", "followup"]),
        ("⚖️", ["legal", "contract", "lawyer"]),
        ("🛒", ["shopping", "grocery", "groceries"]),
        ("🍳", ["food", "recipe", "cooking", "dinner"]),
        ("🐾", ["pet", "dog", "cat", "vet"]),
        ("🚗", ["car", "drive", "commute"]),
        ("🌱", ["garden", "plant"]),
        ("🙏", ["church", "faith", "prayer"]),
        ("👥", ["team", "staff", "hr", "people"]),
        ("❗", ["urgent", "important", "priority"]),
    ]

    private static let keywordIndex: [String: String] = {
        var index: [String: String] = [:]
        for entry in keywords { for word in entry.words where index[word] == nil { index[word] = entry.emoji } }
        return index
    }()

    /// What a tag with no keyword draws, picked by its id: calm, distinct and never a person, a star (favourites are
    /// gone, but a star still reads as one) or a warning.
    public static let fallbacks: [String] = [
        "📌", "🔖", "🌿", "🌊", "🍀", "🔶", "🔷", "🟣", "🌸", "🍋", "🪴", "🧩", "🎈", "🪁", "🌙", "🔆",
    ]

    // MARK: Picker suggestions

    /// One group of the emoji picker's grid.
    public struct SuggestionGroup: Sendable, Equatable, Identifiable {
        public let title: String
        public let emoji: [String]
        public var id: String { title }
    }

    /// The curated emoji the picker grid offers, grouped (88 in all, no repeats). Every keyword default is among them.
    public static let suggestions: [SuggestionGroup] = [
        SuggestionGroup(title: "Work", emoji: [
            "💼", "🤝", "📞", "📈", "📊", "🗂️", "📅", "✅", "📝", "📌", "💻", "🧑‍💻", "👥", "🏢",
        ]),
        SuggestionGroup(title: "Ideas and learning", emoji: [
            "💡", "🧠", "📚", "🎓", "🔬", "🧪", "✏️", "🗒️", "🔍", "🧩", "🎯", "🚀", "🎨",
        ]),
        SuggestionGroup(title: "People and life", emoji: [
            "🙂", "👨‍👩‍👧", "🫂", "❤️", "🏠", "👶", "🐾", "🙏", "🎉", "🎂", "📔", "🛒",
        ]),
        SuggestionGroup(title: "Health and activity", emoji: [
            "🩺", "💪", "🏃", "🧘", "🚴", "⚽", "🏊", "🍎", "😴", "💊", "🥗", "🌞",
        ]),
        SuggestionGroup(title: "Places and travel", emoji: [
            "✈️", "🚗", "🚆", "🏖️", "🏔️", "🗺️", "🏕️", "🌏", "🇦🇺", "🏙️", "⛵", "🧳",
        ]),
        SuggestionGroup(title: "Money and things", emoji: [
            "💰", "💳", "🧾", "⚖️", "🔧", "🛠️", "📦", "🎁", "🍳", "☕", "🎵", "🎙️",
        ]),
        SuggestionGroup(title: "Symbols", emoji: [
            "❗", "❓", "🔥", "🌿", "🌊", "🍀", "🔶", "🔷", "🟣", "🟢", "🔴", "🌸", "🌱",
        ]),
    ]
}
