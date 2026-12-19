// Contacts' test ids (release 2, tranches 4.1 and 4.2; `contact-sharing.md` "Release 2: Contacts"): Transcribe's own
// contact list (the fake's picker, and limited access's list of the contacts already chosen for Transcribe), the
// "Contacts access is off" alert, and a person's Contact and Sharing sections. The Name sheet's "From Contacts…" is
// `AX.NameSpeaker.fromContacts` and the share sheet's "Add from Contacts…" `AX.Share.addFromContacts`, both older.
extension AX {
    enum Contacts {
        /// Transcribe's own list of contacts (a sheet).
        static let picker = "contacts.picker"
        /// A contact in that list, counted from the top as shown.
        static func pickerRow(_ i: Int) -> String { "contacts.picker.row.\(i)" }
        /// "Choose More Contacts…" (limited access: opens Apple's contact access picker).
        static let pickerMore = "contacts.picker.more"
        static let pickerCancel = "contacts.picker.cancel"
        /// "No contacts to show."
        static let pickerEmpty = "contacts.picker.empty"
        /// The "Contacts access is off" alert's buttons.
        static let deniedOpenSettings = "contacts.denied.openSettings"
        static let deniedNotNow = "contacts.denied.notNow"
    }
}

extension AX.Person {
    /// The Contact section (a linked voice whose contact reads): its heading, the detail line under the title ("Site lead
    /// · Northside Build"), each phone number and email address (counted per kind), and "Edit in Contacts…".
    static let contact = "person.contact"
    static let contactDetail = "person.contact.detail"
    static func contactPhone(_ i: Int) -> String { "person.contact.phone.\(i)" }
    static func contactEmail(_ i: Int) -> String { "person.contact.email.\(i)" }
    static let contactEdit = "person.contact.edit"
    /// Edit mode: "Link a Contact…", "Use “Karan Mehta” as the name", "Unlink Contact".
    static let contactLink = "person.contact.link"
    static let contactUseName = "person.contact.useName"
    static let contactUnlink = "person.contact.unlink"
    /// The Sharing section (a person you share with is linked to this voice): its heading, each thing shared (counted
    /// from the top), the line under it and "Send Invite Again…" / "Invite Karan…".
    static let sharing = "person.sharing"
    static func sharingItem(_ i: Int) -> String { "person.sharing.item.\(i)" }
    static let sharingLine = "person.sharing.line"
    /// "Send Invite Again…", or "Invite Karan…" for a person never invited (one id: one place on the card).
    static let sharingAction = "person.sharing.sendAgain"
    /// The "Voice" heading over a linked person's auto-label and samples ("5 samples · 12 recordings").
    static let voiceHeading = "person.voiceSummary"
}

extension AX.Contacts {
    /// New Contact… (Settings → Sharing and the share sheet, 2026-12-19): the form and its fields.
    enum NewContact {
        static let sheet = "contacts.new"
        static let givenName = "contacts.new.givenName"
        static let familyName = "contacts.new.familyName"
        static let organisation = "contacts.new.organisation"
        static let phone = "contacts.new.phone"
        static let email = "contacts.new.email"
        static let error = "contacts.new.error"
        static let cancel = "contacts.new.cancel"
        static let save = "contacts.new.save"
    }
}
