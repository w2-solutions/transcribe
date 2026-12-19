// People's and a person's test ids added with the screens (tranche 2.4, `people.md`). The first set is in
// `AX+People.swift`.
extension AX.People {
    /// The discard footnote under Unnamed voices (until the first discard).
    static let discardHint = "people.discardHint"
    /// The line shown when there is nothing to list.
    static let emptyState = "people.empty"
    /// The privacy sentence under the list.
    static let footer = "people.footer"
    /// The space switcher's "Sharing with" and "Shared with you" headings (absent under a space).
    static let sharingWithHeading = "people.sharingWith"
    static let sharedWithYouHeading = "people.sharedWithYou"
}

extension AX.Person {
    /// Edit mode: the name field, the "This is me" switch, Cancel, and the line under the field. `edit` is the Edit
    /// button, which reads Done while editing.
    static let nameField = "person.nameField"
    static let isMeToggle = "person.isMe"
    static let editCancel = "person.editCancel"
    static let nameMessage = "person.nameMessage"
    /// The colour picker the disc opens.
    static let colourPicker = "person.colourPicker"
    /// "Recordings are never filed by your own voice." (the user's own voice only).
    static let meSpacesNote = "person.meSpacesNote"
    /// A space pill's menu items, and the add menu's items (`i` counts the spaces offered).
    static func spaceOpen(_ i: Int) -> String { "person.space.\(i).open" }
    static func spaceRemove(_ i: Int) -> String { "person.space.\(i).remove" }
    static func addToSpaceItem(_ i: Int) -> String { "person.addToSpace.\(i)" }
    static let newSpace = "person.addToSpace.new"
    /// A group header's play button.
    static func groupPlay(_ i: Int) -> String { "person.group.\(i).play" }
    /// A sample's "Sample options" menu and its Remove item; the confirmation's Remove.
    static func sampleOptions(_ i: Int) -> String { "person.sample.\(i).options" }
    static func sampleRemove(_ i: Int) -> String { "person.sample.\(i).remove" }
    /// A sample's quote and how it was learned, one combined element ("“…”, Named by you").
    static func sampleOrigin(_ i: Int) -> String { "person.sample.\(i).origin" }
    static let removeSampleConfirm = "person.removeSampleConfirm"
    /// The samples card's explainer (Mac).
    static let samplesNote = "person.samplesNote"
    /// "Forget" in the confirmation.
    static let forgetConfirm = "person.forgetConfirm"
    /// The Mac's "Past transcripts keep the name."
    static let pastTranscriptsNote = "person.pastTranscripts"
    /// The page's toast ("Sample removed", a sample added).
    static let toast = "person.toast"
}

// Glass build of 2026-12-19 (`iphone-glass.md`).
extension AX.People {
    /// The plain "People" title shown until a space exists.
    static let title = "people.title"
    /// Everyone | Sharing With | Shared With You; value `everyone`, `sharingWith` or `sharedWithYou`. Shown only while
    /// the user shares with someone or someone shares with them.
    static let filter = "people.filter"
    static func filterOption(_ slug: String) -> String { "people.filter.\(slug)" }
    /// The line a filter shows with nobody in it.
    static let filterEmpty = "people.filter.empty"
    /// An unnamed row's play button (a clip of that voice).
    static func unnamedRowPlay(_ i: Int) -> String { "people.unnamed.row.\(i).play" }
    /// The ✕ that hides the discard hint for good.
    static let discardHintDismiss = "people.discardHint.dismiss"
}

extension AX.Person {
    /// The three tiles (recordings, talk time, last heard); each one element, label "12 recordings", value the caption.
    static let tiles = "person.tiles"
    static func tile(_ name: String) -> String { "person.tile.\(name)" }
    /// "Said recently": a stored sample's quote with its play button.
    static let saidRecently = "person.saidRecently"
    static func saidRecentlyPlay(_ i: Int) -> String { "person.saidRecently.\(i).play" }
    static func saidRecentlyQuote(_ i: Int) -> String { "person.saidRecently.\(i)" }
    /// "Advanced: how Transcribe knows this voice": the disclosure holding auto-label, the samples, merge and forget.
    /// Value expanded | collapsed.
    static let advanced = "person.advanced"
}
