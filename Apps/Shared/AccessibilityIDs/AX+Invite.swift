// Invite a contact (release 2, tranche 4.3; board SH-iPhone-Invite; `contact-sharing-invite.md`).
extension AX {
    enum Invite {
        static let screen = "invite.screen"
        /// "Back" inside the share sheet, "Cancel" when the screen is a sheet of its own (the person page).
        static let back = "invite.back"
        static let title = "invite.title"
        /// The contact card: the contact's name and "Site lead · Northside Build".
        static let contact = "invite.contact"
        /// "Voice" / "Same person as the speaker Karan · 12 recordings".
        static let voice = "invite.voice"
        /// An address row; value "selected", "notFound", "selected, notFound" or "" (neither).
        static func address(_ i: Int) -> String { "invite.address.\(i)" }
        /// The line under "Send the invite to" once Apple found no Apple Account for an address.
        static let notFound = "invite.notFound"
        /// Value summary | transcript | audio.
        static let level = "invite.level"
        static func levelOption(_ raw: String) -> String { "invite.level.\(raw)" }
        static let levelLine = "invite.levelLine"
        static let senderName = "invite.senderName"
        /// Change, beside "Karan sees you as Liam": shows the `senderName` field.
        static let changeSenderName = "invite.senderName.change"
        /// The button: "Send Invite in Messages" / "Send Invite in Mail" (its value is its title).
        static let send = "invite.send"
        static let copyLink = "invite.copyLink"
        /// "Inviting…" while Apple is asked and the person added.
        static let progress = "invite.progress"
        /// Offline, sync off, or another failure, under the button.
        static let error = "invite.error"
        /// The in-app stand-in for Messages or Mail in UI-test runs with a fake sharing scenario: the sheet, the
        /// recipient and message it was given, and its Send and Cancel.
        static let fakeComposer = "invite.fakeComposer"
        static let fakeComposerTo = "invite.fakeComposer.to"
        static let fakeComposerBody = "invite.fakeComposer.body"
        static let fakeComposerSend = "invite.fakeComposer.send"
        static let fakeComposerCancel = "invite.fakeComposer.cancel"
    }
}
