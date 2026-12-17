// The iPhone Search tab's screen ids (redesign of 2026-12-16, tranche 2.3; `home-timeline.md` "Search tab as built").
// The pills reuse the existing ids: `search.space.<i>`, `search.person.<i>`, `search.tag.<i>`, `search.when.<slug>`,
// `search.when.month`, `search.when.time` (and `search.when.time.<raw>` in its menu), `search.when.custom`,
// `search.whose.mine`, `search.whose.shared`, `search.manageTags`; the chips `search.chip.<i>`, Clear `search.clear`,
// the suggestions `search.suggestions` and `search.suggestion.<i>`.
extension AX.Search {
    /// The iPhone Search tab's own field at the bottom, above the tab bar (a search field to VoiceOver and XCUITest).
    static let bottomField = "search.bottomField"
    /// What Search offers before typing (the sections of pills).
    static let offers = "search.offers"
    /// A section's heading: `spaces`, `people`, `tags`, `when`, `whose`.
    static func heading(_ kind: String) -> String { "search.heading.\(kind)" }
    /// The People section's "More" (the people past the first five, in a menu).
    static let morePeople = "search.person.more"
    /// "No tags yet" in the Tags section.
    static let noTagsYet = "search.tags.empty"
    /// The filter line above the field (iPhone, 2026-12-17; `search-tab.md`): the chips (`search.chip.<i>`), Clear
    /// (`search.clear`), then a menu per kind. On the Mac build of this screen it is at the top.
    static let chipLine = "search.chips"
    /// The filter line's kind menus reuse the old filter row's ids (`search.person`, `search.tag`, `search.when`; label
    /// the kind, value what is chosen or "None"), with these two added: "Space ▾" and "Whose ▾".
    static let spaceButton = "search.space"
    static let whoseButton = "search.whose"
    /// A kind menu's id by its kind (`SearchTabFilter.Kind.rawValue`: space, person, tag, when, whose).
    static func kindButton(_ kind: String) -> String { "search.\(kind)" }
    /// An entry of a kind menu: `search.menu.<kind>.<item>`. Space, Person, Tag: the index in the menu (`0`, `1`…),
    /// and Tag's `manage` ("Manage tags…"); When: a date's slug (`today`, `thisMonth`, `month.2026.11`), `month` and
    /// `time` (the submenus), `time.<raw>` (`time.morning`) and `custom`; Whose: `everything`, `mine`, `shared`.
    static func filterMenuItem(_ kind: String, _ item: String) -> String { "search.menu.\(kind).\(item)" }
    /// A sender in Person ▾, after the voices ("Shared by Sam"; 2026-12-17, `search-tab.md` "Shared by one sender"):
    /// `search.menu.person.sender.<i>`, counted among the senders (by name). The sender's chip is `search.chip.<i>`,
    /// labelled "Shared by, Sam".
    static func senderMenuItem(_ i: Int) -> String { filterMenuItem("person", "sender.\(i)") }
    /// The results list.
    static let results = "search.results"
    /// A day's heading in the results; value the heading ("Today").
    static func resultSection(_ i: Int) -> String { "search.results.section.\(i)" }
    /// A result, counted from 0 across the days; value "recording" or "shared".
    static func result(_ i: Int) -> String { "search.result.\(i)" }
    static func resultTitle(_ i: Int) -> String { "search.result.\(i).title" }
    /// Line 2: the preview, or the keyword's excerpt (label "Match: …").
    static func resultPreview(_ i: Int) -> String { "search.result.\(i).preview" }
    static func resultExcerpt(_ i: Int) -> String { "search.result.\(i).excerpt" }
    /// A shared copy's "From Sam".
    static func resultSender(_ i: Int) -> String { "search.result.\(i).sender" }
    /// The empty result (its line is `library.noResults`, its button `search.clearFilters`).
    static let empty = "search.empty"
}
