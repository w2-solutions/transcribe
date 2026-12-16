// The Search tab's new test ids (redesign of 2026-12-16, `home-timeline.md` "Search"). The existing `search.*` ids
// stay in `AX.Search`.
extension AX.Search {
    /// The iPhone Search tab (`SearchTabView`).
    static let tab = "search.tab"
    /// The Spaces pills, in space order.
    static func space(_ i: Int) -> String { "search.space.\(i)" }
    static let whoseMine = "search.whose.mine"
    static let whoseShared = "search.whose.shared"
    static let manageTags = "search.manageTags"
}
