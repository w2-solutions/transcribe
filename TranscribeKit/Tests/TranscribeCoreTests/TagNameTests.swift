import Foundation
import Testing
@testable import TranscribeCore

/// A tag's emoji lives in its name: "💼 Work" (redesign round 2, D2).
@Suite struct TagNameTests {
    @Test(arguments: [
        ("💼 Work", "💼", "Work"),
        ("💼Work", "💼", "Work"),
        ("  💼   Work  ", "💼", "Work"),
        ("Work", nil, "Work"),
        ("Work 💼", nil, "Work 💼"),
        ("1 on 1", nil, "1 on 1"),
        ("#hashtag", nil, "#hashtag"),
        ("*starred", nil, "*starred"),
        ("© notes", nil, "© notes"),
        ("💼", "💼", ""),
        ("", nil, ""),
        ("👨‍👩‍👧 Family", "👨‍👩‍👧", "Family"),
        ("🇦🇺 Trip", "🇦🇺", "Trip"),
        ("🏴󠁧󠁢󠁥󠁮󠁧󠁿 Football", "🏴󠁧󠁢󠁥󠁮󠁧󠁿", "Football"),
        ("👍🏽 Wins", "👍🏽", "Wins"),
        ("☝🏽 Points", "☝🏽", "Points"),
        ("1️⃣ First", "1️⃣", "First"),
        ("#️⃣ Tags", "#️⃣", "Tags"),
        ("❤️ Love", "❤️", "Love"),
        ("✈️Travel", "✈️", "Travel"),
        ("🧑‍💻 Dev", "🧑‍💻", "Dev"),
    ] as [(String, String?, String)])
    func split(_ name: String, _ emoji: String?, _ title: String) {
        let parts = TagName.split(name)
        #expect(parts.emoji == emoji && parts.title == title)
    }

    @Test func emojiDetection() {
        for c: Character in ["💼", "👨‍👩‍👧", "🇦🇺", "👍🏽", "1️⃣", "*️⃣", "❤️", "🫂"] { #expect(TagName.isEmoji(c), "\(c)") }
        for c: Character in ["1", "#", "*", "A", "é", "©", "™", "❤", " ", "中"] { #expect(!TagName.isEmoji(c), "\(c)") }
    }

    @Test func compose() {
        #expect(TagName.compose(emoji: "💼", title: "Work") == "💼 Work")
        #expect(TagName.compose(emoji: nil, title: " Work ") == "Work")
        #expect(TagName.compose(emoji: "", title: "Work") == "Work")
        #expect(TagName.compose(emoji: "not one", title: "Work") == "Work")
        #expect(TagName.compose(emoji: nil, title: "💡 Ideas") == "💡 Ideas", "a typed emoji is kept")
        #expect(TagName.compose(emoji: "📁", title: "💡 Ideas") == "📁 Ideas", "the given emoji replaces it")
        #expect(TagName.compose(emoji: "👨‍👩‍👧", title: "Family") == "👨‍👩‍👧 Family")
        for name in ["💼 Work", "Work", "👍🏽 Wins"] {
            let parts = TagName.split(name)
            #expect(TagName.compose(emoji: parts.emoji, title: parts.title) == name)
        }
        #expect(TagName.normalisedEmoji(" 💼 ") == "💼")
        #expect(TagName.normalisedEmoji("💼💼") == nil && TagName.normalisedEmoji("1") == nil && TagName.normalisedEmoji("") == nil)
    }

    @Test(arguments: [
        ("Work", "💼"), ("Client meetings", "💼"), ("Meetings", "🤝"), ("Weekly sync", "🤝"), ("Ideas", "💡"),
        ("Personal", "🙂"), ("Home", "🏠"), ("Family", "👨‍👩‍👧"), ("Health", "🩺"), ("Study", "📚"), ("Classes", "📚"),
        ("Travel", "✈️"), ("Money", "💰"), ("Calls", "📞"), ("Gym", "💪"),
    ])
    func keywordDefaults(_ title: String, _ emoji: String) {
        #expect(TagName.keywordEmoji(title) == emoji)
        #expect(TagName.defaultEmoji(title: title, id: UUID()) == emoji)
    }

    @Test func fallbackIsStableByID() {
        #expect(TagName.keywordEmoji("Zebra crossing") == nil)
        let id = UUID(uuidString: "F0000000-0000-4000-8000-000000000002")!
        let pick = TagName.defaultEmoji(title: "Zebra crossing", id: id)
        #expect(TagName.fallbacks.contains(pick))
        // Pinned: the same on every device and every launch (FNV-1a over the id's bytes, never Hasher).
        #expect(pick == TagName.fallbackEmoji(id: id))
        #expect(TagName.fallbackEmoji(id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!) == "🔶")
        // Different ids spread over the list.
        let picks = Set((0..<200).map { _ in TagName.fallbackEmoji(id: UUID()) })
        #expect(picks.count > TagName.fallbacks.count / 2)
    }

    @Test func suggestionsAreCuratedEmoji() {
        let all = TagName.suggestions.flatMap(\.emoji)
        #expect((60...90).contains(all.count))
        #expect(Set(all).count == all.count, "no repeats")
        #expect(all.allSatisfy { TagName.normalisedEmoji($0) == $0 })
        #expect(Set(TagName.suggestions.map(\.title)).count == TagName.suggestions.count)
        // Every keyword default can be picked again in the grid.
        #expect(TagName.keywords.allSatisfy { all.contains($0.emoji) })
        #expect(TagName.fallbacks.allSatisfy { TagName.normalisedEmoji($0) == $0 })
    }

    /// A new tag's emoji when none was chosen: the keyword emoji, else a steady pick by the title (case-insensitive),
    /// always one of the fallbacks, so the create row and the emoji picker's "Default" show what the tag is created with.
    @Test func newTagEmojiIsTheKeywordElseASteadyPickByTitle() {
        #expect(TagName.newTagEmoji(title: "Work") == "💼")
        #expect(TagName.newTagEmoji(title: "Client meetings") == "💼")
        let pick = TagName.newTagEmoji(title: "Zebra crossing")
        #expect(TagName.keywordEmoji("Zebra crossing") == nil)
        #expect(TagName.fallbacks.contains(pick))
        #expect(TagName.newTagEmoji(title: "Zebra crossing") == pick)
        #expect(TagName.newTagEmoji(title: "zebra CROSSING") == pick)
        #expect(TagName.fallbacks.contains(TagName.newTagEmoji(title: "")))
    }
}
