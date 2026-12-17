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
