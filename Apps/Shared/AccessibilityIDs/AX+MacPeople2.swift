// The Mac People section's new test ids (redesign of 2026-12-16, tranche 2.13; `people.md` "Mac People"). The ids the
// iPhone shares (`people.unnamed.row.<i>`, `people.voice.<i>`, `people.discardToast` …) stay in `AX+People.swift`.
extension AX.People {
    /// The left column's scrolling list (it takes the keyboard: ↑/↓, Return, ⌫).
    static let macList = "mac.people.list"
    /// The right pane (whatever it shows).
    static let macDetail = "mac.people.detail"
    /// The right pane with nothing selected ("Select a person").
    static let macDetailEmpty = "mac.people.detailEmpty"
    // The "Sharing With" and "Shared With You" headings share `sharingWithHeading` / `sharedWithYouHeading`
    // with the iPhone (`AX+People2.swift`).
    /// The list's empty line ("No voices yet…", "No one in Work yet.", "No people match “kar”.").
    static let empty = "people.empty"
    /// The Discard toast's text (value: "Discarded “Speaker 3”"); the toast itself is `discardToast`.
    static let discardToastText = "people.discardToast.text"

    /// The right pane for a selected unnamed voice (`MacUnnamedVoicePane`).
    enum MacUnnamed {
        static let pane = "mac.people.unnamed"
        /// "Priya?" or "Speaker 3" (value: the title).
        static let title = "mac.people.unnamed.title"
        /// "Today · 27 min recording".
        static let subtitle = "mac.people.unnamed.subtitle"
        /// "From “Weekly sync”".
        static let source = "mac.people.unnamed.source"
        static let name = "mac.people.unnamed.name"
        static let openRecording = "mac.people.unnamed.openRecording"
        static let discard = "mac.people.unnamed.discard"
        static let discardNote = "mac.people.unnamed.discardNote"
    }
}

// Glass build of 2026-12-19 (`iphone-glass.md` "Mac People").
extension AX.People {
    /// The selected unnamed row's inline field ("Name this person"): Return saves the name and labels every turn.
    static func unnamedRowField(_ i: Int) -> String { "people.unnamed.row.\(i).field" }
    /// A suggested row's "No" and "Yes" ("Is this Priya?").
    static func unnamedRowYes(_ i: Int) -> String { "people.unnamed.row.\(i).yes" }
    static func unnamedRowNo(_ i: Int) -> String { "people.unnamed.row.\(i).no" }
    /// The note under the selected unnamed row ("Return saves the name…").
    static let unnamedFieldNote = "people.unnamed.fieldNote"
}
