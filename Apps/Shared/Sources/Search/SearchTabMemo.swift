import Foundation
import TranscribeCore
import TranscribeKit

/// What Search works out from the library, kept between redraws (2026-12-17: Search was slow on the iPhone;
/// `search-tab.md`). Before this, every redraw of the screen (each debounced keystroke, each chip, a sheet opening, a
/// save anywhere in the library) walked every voice's speakers for People, counted every recording's tags and months,
/// filtered the whole library and built a timeline row for every result. Now:
///
/// - the lists Search draws from (`SearchTabContext`) are built again only when the library saved, a recording, tag,
///   space or voice came or went, or the day changed (`LibraryKey`);
/// - the results are worked out again only when that, the chips, the applied words or the shared copies change
///   (`ResultsKey`); typing on ("sur" → "surv") looks only at what the shorter words found (`SearchTabScreen.narrows`);
/// - each own result's row (speakers, preview, summary overview) is made once per library state (`SearchTabRowCache`).
///
/// Not observed: the screen's `@State` holds it and reads it in `body`, so a lookup never redraws anything. The keys
/// are what the screen already reads, so whatever changes the answer also redraws the screen.
@MainActor
final class SearchTabMemo {
    /// The library as the screen sees it. `saves` counts the library context's saves (`ModelContext.didSave`), which
    /// covers edits that keep the counts (a rename, a speaker named, a recording finished).
    struct LibraryKey: Equatable {
        var saves: Int
        var recordings: Int
        var folders: Int
        var profiles: Int
        /// The start of today: "Today", "Last 7 days" and the day headings move with it.
        var day: Date
    }

    struct ResultsKey: Equatable {
        var library: LibraryKey
        /// The chips with the applied words as the keyword.
        var query: SearchTabQuery
        /// Bumped each time the shared copies are read again.
        var shared: Int
    }

    private var libraryKey: LibraryKey?
    private var context: SearchTabContext?
    private var resultsKey: ResultsKey?
    private var results = SearchTabResults()
    /// The own recordings `results` holds, newest first: where a longer keyword looks.
    private var found: [Recording] = []
    let rows = SearchTabRowCache()

    /// The lists for `key`, built by `make` only when the key changed (and the rows forgotten with them).
    func context(_ key: LibraryKey, make: () -> SearchTabContext) -> SearchTabContext {
        if let context, key == libraryKey { return context }
        rows.removeAll()
        resultsKey = nil
        found = []
        let made = make()
        context = made
        libraryKey = key
        return made
    }

    /// The results for `key`, worked out by `make` only when the key changed. `make` is given the recordings to look
    /// through: nil for the whole library, or what the last search found when only the words grew
    /// (`SearchTabScreen.narrows`) and nothing else changed.
    func results(_ key: ResultsKey, make: (_ candidates: [Recording]?) -> SearchTabResults) -> SearchTabResults {
        if key == resultsKey { return results }
        var candidates: [Recording]?
        if let last = resultsKey, last.library == key.library, last.shared == key.shared,
           Self.sameChips(last.query, key.query),
           SearchTabScreen.narrows(from: last.query.searchText, to: key.query.searchText) {
            candidates = found
        }
        let made = make(candidates)
        results = made
        resultsKey = key
        found = made.sections.flatMap(\.results).compactMap(\.recording)
        return made
    }

    /// The two queries differ at most in their words.
    private static func sameChips(_ a: SearchTabQuery, _ b: SearchTabQuery) -> Bool {
        var a = a, b = b
        a.searchText = ""
        b.searchText = ""
        return a == b
    }
}
