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
