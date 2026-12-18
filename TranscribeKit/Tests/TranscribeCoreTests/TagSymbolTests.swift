#if canImport(AppKit)
import AppKit
#endif
import Foundation
import Testing
@testable import TranscribeCore

/// Tag icons as SF Symbols (Settings → General → Tag icons, `ui-redesign-rounds.md` "Tag icons"): every emoji the app
/// offers or picks by itself has a symbol, and every symbol exists.
@Suite struct TagSymbolTests {
    /// Every emoji a tag can get without typing one: the picker's suggestions, the keyword defaults and the fallbacks.
    static var offered: [String] {
        TagName.suggestions.flatMap(\.emoji) + TagName.keywords.map(\.emoji) + TagName.fallbacks
    }

    @Test func everyOfferedEmojiHasASymbol() {
        let missing = Self.offered.filter { TagSymbol.symbol(for: $0) == nil }
        #expect(missing.isEmpty, "No symbol for \(missing)")
    }

    @Test func theTableListsEachEmojiOnceAndOnlyOfferedOnes() {
        let emoji = TagSymbol.table.map(\.emoji)
        #expect(emoji.count == 95)
        #expect(Set(emoji).count == emoji.count, "An emoji is listed twice")
        #expect(Set(emoji) == Set(Self.offered), "The table and the offered emoji differ")
    }

    #if canImport(AppKit)
    /// Checked here on macOS; the same names were checked on the iOS 27.2 simulator with `UIImage(systemName:)`
    /// (`ui-redesign-rounds.md` "Tag icons").
    @Test func everySymbolExists() {
        let missing = TagSymbol.table.map(\.symbol.name)
            .filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        #expect(missing.isEmpty, "Not an SF Symbol here: \(missing)")
    }
    #endif

    @Test func theFiveColourEmojiKeepTheirColourAndNoOtherIsTinted() {
        let tinted = TagSymbol.table.filter { $0.symbol.tint != nil }
        #expect(tinted.map(\.emoji) == ["🔶", "🔷", "🟣", "🟢", "🔴"])
        #expect(tinted.map(\.symbol.tint) == [.orange, .blue, .purple, .green, .red])
    }

    @Test(arguments: ["🏷️", "🦄", "1️⃣", "🇬🇧", "x"])
    func anEmojiOutsideTheTableDrawsThePlainTagInSymbols(_ emoji: String) {
        #expect(TagSymbol.symbol(for: emoji) == nil)
        #expect(TagSymbol.drawn(emoji, style: .symbols) == TagSymbol.fallback)
        #expect(TagSymbol.drawn(emoji, style: .symbols)?.name == "tag")
        #expect(TagSymbol.drawn(emoji, style: .emoji) == nil)
    }

    @Test func noEmojiDrawsNothing() {
        #expect(TagSymbol.drawn("", style: .symbols) == nil)
    }

    @Test func variationSelectorsAreIgnored() {
        #expect(TagSymbol.symbol(for: "❤")?.name == "heart")
        #expect(TagSymbol.symbol(for: "❤️")?.name == "heart")
        #expect(TagSymbol.symbol(for: "✈")?.name == "airplane")
        #expect(TagSymbol.symbol(for: "☕️")?.name == "cup.and.saucer")
        #expect(TagSymbol.symbol(for: "🧑‍💻")?.name == "chevron.left.forwardslash.chevron.right")
    }

    @Test func theEmojiStyleDrawsNoSymbol() {
        #expect(TagSymbol.drawn("💼", style: .emoji) == nil)
        #expect(TagSymbol.drawn("💼", style: .symbols)?.name == "briefcase")
    }

    /// A tag with no emoji of its own draws its default, which maps like any other.
    @Test func aTagsDefaultEmojiMaps() {
        #expect(TagSymbol.symbol(for: TagName.defaultEmoji(title: "Client meetings", id: UUID()))?.name == "briefcase")
        for id in (0..<64).map({ _ in UUID() }) {
            #expect(TagSymbol.symbol(for: TagName.defaultEmoji(title: "Zzyzx", id: id)) != nil)
        }
    }

    @Test func styleTitles() {
        #expect(TagIconStyle.allCases.map(\.title) == ["Emoji", "Symbols"])
        #expect(TagIconStyle.allCases.map(\.rawValue) == ["emoji", "symbols"])
    }
}
