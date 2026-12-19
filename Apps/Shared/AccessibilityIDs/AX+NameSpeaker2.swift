// The Name sheet's test ids added in tranche 2.5 (redesign of 2026-12-16, `people.md` "Name a speaker"). The earlier
// ones stay in `AX.NameSpeaker` (`AccessibilityID.swift`) and `AX+NameSpeaker.swift`.
extension AX.NameSpeaker {
    /// The Listen card's line while the clips can't play here ("Audio is in iCloud. It plays once it's downloaded.").
    static let audioLine = "nameSpeaker.audioLine"
    /// What the sheet says when Discard Voice fails.
    static let discardError = "nameSpeaker.discardError"
    /// The Undo toast after a Discard Voice from the sheet ("Discarded “Speaker 3”"), shown by `discardUndoHost()`.
    static let discardToast = "nameSpeaker.discardToast"
    static let discardUndo = "nameSpeaker.discardUndo"
}

// Glass build of 2026-12-19 (`naming-coach.md`): the reordered sheet.
extension AX.NameSpeaker {
    /// iPhone: "More options" (value "Open" or "Closed"), which holds the saved people, From Contacts…, Remember this
    /// voice, the scope control and Discard Voice.
    static let moreOptions = "nameSpeaker.moreOptions"
    /// iPhone, More options closed: a contact that matches the typed name, as a pill under the field (0 is the first).
    static func contactSuggestion(_ i: Int) -> String { "nameSpeaker.contactSuggestion.\(i)" }
}
