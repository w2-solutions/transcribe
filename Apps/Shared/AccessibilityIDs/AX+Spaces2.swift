// The Spaces screens' further test ids (tranche 2.9, `spaces.md`): Manage Spaces' rows and sheet, New Space and
// Rename, a space's page (explainer, recordings, pickers) and the "No space" page. The ids the skeleton named are in
// `AX+Spaces.swift`.
extension AX.Spaces {
    /// Manage Spaces' order note, under the card.
    static let manageOrderNote = "spaces.manage.orderNote"
    /// The Mac sheet's Done (Manage Spaces, or a space's page shown on its own).
    static let sheetDone = "spaces.sheet.done"

    /// New Space's Cancel, the taken-name line under the field, and the people checklist's rows.
    static let newCancel = "spaces.new.cancel"
    static let newMessage = "spaces.new.message"
    static func newPerson(_ i: Int) -> String { "spaces.new.person.\(i)" }

    /// Rename Space (the same sheet as New Space).
    static let rename = "spaces.rename"
    static let renameName = "spaces.rename.name"
    static let renameSave = "spaces.rename.save"
    static let renameCancel = "spaces.rename.cancel"
    static let renameMessage = "spaces.rename.message"

    /// The "No space" page (recordings in no space).
    static let noSpacePage = "spaces.noSpace.page"
    static let noSpaceEmpty = "spaces.noSpace.empty"
    static func noSpaceRow(_ i: Int) -> String { "spaces.noSpace.row.\(i)" }
}

extension AX.Space {
    /// The explainer paragraph (only until any space page has been opened once).
    static let explainer = "space.explainer"
    /// The headings of the page's two cards.
    static let whatHeading = "space.whatHeading"
    static let rulesHeading = "space.rulesHeading"
    static let footnote = "space.footnote"
    /// "Recordings in Work": its heading, rows, empty line and "Show all 42 in Recordings".
    static let recordingsHeading = "space.recordings"
    static func recordingRow(_ i: Int) -> String { "space.recordings.row.\(i)" }
    static let recordingsEmpty = "space.recordings.empty"
    static let showAll = "space.recordings.showAll"
    /// The delete confirmation's Cancel.
    static let deleteCancel = "space.deleteCancel"
    /// The people picker's empty line, and the device picker.
    static let peoplePickerEmpty = "space.peoplePicker.empty"
    static let devicePicker = "space.devicePicker"
    static let devicePickerEmpty = "space.devicePicker.empty"
    /// The error line when a change could not be saved.
    static let error = "space.error"
}
