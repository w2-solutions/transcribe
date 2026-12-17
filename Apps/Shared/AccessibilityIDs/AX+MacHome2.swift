// The Mac home's further test ids (tranche 2.12, `home-timeline.md` "Mac home as built"), beside `AX.MacHome` in
// `AX+Home.swift`. Compiled into both apps and both UI test targets.
extension AX.MacHome {
    /// The Recordings | People control in the header; value `recordings` or `people`.
    static let sections = "mac.home.sections"
    /// The search field's clear button (shown while words or a filter are on).
    static let searchClear = "mac.home.search.clear"
    /// The suggestions under the search field, and one of them.
    static let suggestions = "mac.home.suggestions"
    static func suggestion(_ i: Int) -> String { "mac.home.suggestion.\(i)" }
    /// An item of a header menu: `menuItem("whose", "mine")`, `menuItem("person", "0")`, `menuItem("when", "today")`.
    static func menuItem(_ menu: String, _ item: String) -> String { "mac.home.menu.\(menu).\(item)" }
    /// A sender in Person ▾, after the voices ("Shared by Sam"; `search-tab.md` "Shared by one sender"):
    /// `mac.home.menu.person.sender.<i>`, counted among the senders (by name).
    static func senderMenuItem(_ i: Int) -> String { menuItem("person", "sender.\(i)") }
    /// The left column (switcher, Now card, timeline, record control).
    static let column = "mac.home.column"
    /// The ⋯ menu beside the switcher, and its items.
    static let more = "mac.home.more"
    static let moreNewSpace = "mac.home.more.newSpace"
    static let moreManageSpaces = "mac.home.more.manageSpaces"
    static let moreManageTags = "mac.home.more.manageTags"
    static let moreImport = "mac.home.more.import"
    static let moreAlwaysOn = "mac.home.more.alwaysOn"
    /// The record control's "New Recording" button (beside the key).
    static let newRecording = "mac.home.newRecording"
    /// The right pane (the transcript, or "Select a recording").
    static let pane = "mac.home.pane"
    /// The timeline's message with nothing to show (value: empty | noResults).
    static let timelineEmpty = "mac.home.timelineEmpty"
    /// The delete confirmation's Delete button.
    static let deleteConfirm = "mac.home.deleteConfirm"
    /// A shared copy withdrawn while it was on screen ("Sam stopped sharing this recording.").
    static let withdrawn = "mac.home.withdrawn"
    /// The timeline's "Clear Search" (under "No recordings match …").
    static let timelineEmptyClear = "mac.home.timelineEmpty.clear"
}

extension AX.Home {
    /// Mac: a timeline row's second line while words are typed, the transcript's excerpt round the first match in
    /// place of the preview (label "Match: …").
    static func rowExcerpt(_ i: Int) -> String { "home.row.\(i).excerpt" }
}
