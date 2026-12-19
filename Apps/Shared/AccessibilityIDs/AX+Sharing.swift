// The new share sheet's test ids (redesign of 2026-12-16, `contact-sharing.md` "The share sheet"). The old sheet's
// ids stay in `AX.Sharing`.
extension AX {
    enum Share {
        static let sheet = "share.sheet"
        static let cancel = "share.cancel"
        static let title = "share.title"
        /// Value summary | transcript | audio.
        static let level = "share.level"
        /// `summary`, `transcript`, `audio`.
        static func levelOption(_ raw: String) -> String { "share.level.\(raw)" }
        static let levelLine = "share.levelLine"
        /// Value paired | invited | notInvited, plus ", ticked".
        static func person(_ i: Int) -> String { "share.person.\(i)" }
        static func personCheck(_ i: Int) -> String { "share.person.\(i).check" }
        /// Release 2 (iPhone): "In this recording".
        static func speaker(_ i: Int) -> String { "share.speaker.\(i)" }
        static func speakerInvite(_ i: Int) -> String { "share.speaker.\(i).invite" }
        static let addFromContacts = "share.addFromContacts"
        static let addPerson = "share.addPerson"
        /// "New Contact…" (2026-12-19), beside Add from Contacts….
        static let newContact = "share.newContact"
        static let note = "share.note"
        /// Value its title.
        static let button = "share.button"
    }
}
