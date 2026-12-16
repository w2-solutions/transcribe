// The new share sheet's further test ids (tranche 2.15, `contact-sharing.md` "The share sheet as built"). The ids the
// specification lists are in `AX+Sharing.swift` (`AX.Share`); these are the ones the screen needed beyond them.
extension AX.Share {
    /// The ⋯ options menu at the top right, and its "Manage People…".
    static let options = "share.options"
    static let managePeople = "share.managePeople"
    /// "Turn on Sync with iCloud to share recordings." and its "Open iCloud Settings".
    static let syncNeeded = "share.syncNeeded"
    static let openICloud = "share.openICloud"
    /// An error under People ("Couldn't change what you share. Try again.", an invitation that failed).
    static let error = "share.error"
    /// "Preparing invitation…" while Share prepares an invitation.
    static let progress = "share.progress"
    /// "Change in Work’s sharing" under a row that has it only through a tag's or space's rule.
    static func personVia(_ i: Int) -> String { "share.person.\(i).via" }
    /// The confirm button of the question Share asks before taking something away ("Stop Sharing", "Share Less").
    static let confirm = "share.confirm"
    /// "Shared with Sam" / "Sharing updated", over the screen that opened the sheet, after it closes.
    static let toast = "share.toast"
}
