import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Library search (redesign round 3): the pieces both platforms share. The query itself, the suggestions, the chips,
// the menus' lists and the keyword excerpt come from TranscribeKit (`LibraryQuery`, `SearchSuggestions`,
// `SearchMenus`, `KeywordExcerptCache`); these views only draw them. Nothing here is stored: the search lives in
// the screen's `@State`, per device, and is gone at the next launch.

/// The menus' and suggestions' lists for one render, built from the screen's own `@Query` arrays.
@MainActor
struct SearchContext {
    let people: [SearchPerson]
    let tags: [SearchTag]
    let months: [DateRangeFilter]
    let environment: SearchEnvironment

    /// - Parameter now: the app's clock (`env.clock.now`), so a frozen UI-test clock gives the same "Today".
    init(profiles: [VoiceProfile], tags: [Tag], recordings: [Recording], now: Date) {
        let environment = SearchEnvironment(now: now)
        self.environment = environment
        people = SearchMenus.people(profiles)
        self.tags = SearchMenus.tags(tags, recordings: recordings)
        months = SearchMenus.months(recordings, environment: environment)
    }

    func chips(_ query: LibraryQuery) -> [SearchChip] {
        query.chips(people: people, tags: tags, environment: environment)
    }

    /// At most five suggestions for the field's text (none for an empty field).
    func suggestions(_ query: LibraryQuery) -> [SearchSuggestion] {
        guard !query.searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return SearchSuggestions.make(for: query.searchText, query: query, people: people, tags: tags,
                                      environment: environment, limit: SearchCopy.suggestionLimit)
    }
}

/// Words and identifiers of the search UI.
enum SearchCopy {
    static let suggestionLimit = 5
    static let fieldPrompt = "Search words, people, tags, dates"
    static let person = "Person"
    static let tag = "Tag"
    static let when = "When"
    static let clear = "Clear"
    static let clearFilters = "Clear filters"
    static let customRange = "Custom range…"
    static let month = "Month"
    static let timeOfDay = "Time of day"
    static let noPeople = "No people yet"
    static let noTags = "No tags yet"

    /// The secondary word of a suggestion row: "Person", "Tag", "Date", "Time of day", "Date and time".
    static func kindName(_ suggestion: SearchSuggestion) -> String {
        switch suggestion.kind {
        case .person: return person
        case .tag: return tag
        case .when:
            let hasDate = suggestion.filters.contains { if case .date = $0 { true } else { false } }
            let hasTime = suggestion.filters.contains { if case .timeOfDay = $0 { true } else { false } }
            return hasDate && hasTime ? "Date and time" : hasTime ? "Time of day" : "Date"
        }
    }

    /// The suggestion's title without a tag's leading emoji (the row draws the emoji in its icon slot).
    static func title(_ suggestion: SearchSuggestion) -> String {
        guard let emoji = suggestion.emoji, suggestion.title.hasPrefix(emoji + " ") else { return suggestion.title }
        return String(suggestion.title.dropFirst(emoji.count + 1))
    }

    /// The empty result's line, naming what was searched: "Nothing found for “budget” · Karan · Yesterday."
    static func noResults(keyword: String, chips: [SearchChip]) -> String {
        var parts: [String] = []
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append("“\(trimmed)”") }
        parts += chips.map(\.label)
        return parts.isEmpty ? "Nothing found." : "Nothing found for \(parts.joined(separator: " · "))."
    }

    /// A date filter's identifier slug: `today`, `last7Days`, `month.2026.11`, `day`, `custom`.
    static func slug(_ range: DateRangeFilter) -> String {
        switch range {
        case .today: "today"
        case .yesterday: "yesterday"
        case .last7Days: "last7Days"
        case .last30Days: "last30Days"
        case .thisMonth: "thisMonth"
        case .lastMonth: "lastMonth"
        case .thisYear: "thisYear"
        case .month(let y, let m): "month.\(y).\(m)"
        case .day: "day"
        case .custom: "custom"
        }
    }
}

/// A person's colour as a menu item's image: system menus tint template images, so the dot is drawn as an original
/// (non-template) image in the slot's light or dark dot colour.
enum MenuDot {
    static func image(slot: Int) -> Image {
        let entry = SpeakerPalette.entry(slot: slot)
        #if os(iOS)
        let colour = UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? entry.dotDark : entry.dotLight)
        }
        let symbol = UIImage(systemName: "circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9))
        return Image(uiImage: (symbol ?? UIImage()).withTintColor(colour, renderingMode: .alwaysOriginal))
        #else
        let colour = NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: dark ? entry.dotDark : entry.dotLight)
        }
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [colour]))
        let symbol = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()
        symbol.isTemplate = false
        return Image(nsImage: symbol)
        #endif
    }
}

#if os(iOS)
private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
#else
private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
#endif

// MARK: - Marked text (the keyword in a row's title and excerpt)

/// Draws a soft accent fill behind the runs that carry it (the keyword's match).
private struct SearchMarkAttribute: TextAttribute {}

private struct SearchMarkRenderer: TextRenderer {
    let fill: Color
    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            for run in line where run[SearchMarkAttribute.self] != nil {
                let bounds = run.typographicBounds.rect.insetBy(dx: -2, dy: -1)
                ctx.fill(Path(roundedRect: bounds, cornerRadius: 4), with: .color(fill))
            }
        }
        for line in layout { ctx.draw(line) }
    }
}

/// Text with one range marked: semibold, in `matchColour`, on a soft accent tint (`DS.Colour.accentFill`). Without a
/// range it is the plain text.
struct MarkedText: View {
    let text: String
    let range: Range<String.Index>?
    var matchColour: Color = DS.Colour.ink

    var body: some View {
        if let range, range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex, !range.isEmpty {
            let before = Text(verbatim: String(text[..<range.lowerBound]))
            let match = Text(verbatim: String(text[range]))
                .fontWeight(.semibold)
                .foregroundStyle(matchColour)
                .customAttribute(SearchMarkAttribute())
            let after = Text(verbatim: String(text[range.upperBound...]))
            Text("\(before)\(match)\(after)")
                .textRenderer(SearchMarkRenderer(fill: DS.Colour.accentFill))
        } else {
            Text(verbatim: text)
        }
    }
}
