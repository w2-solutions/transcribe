import Foundation

/// Who an invite from Contacts goes to (release 2, `contact-sharing.md`): what the share sheet's "Add from Contacts…"
/// and a speaker's "Invite…" hand to Invite (`inviteContact`, tranche 4.3). Read live from Contacts at the moment of the
/// pick and never stored; `contactIdentifier` (Apple's `CNContact.identifier`, device only) lets Invite read the
/// contact's other numbers and addresses again. `phone` and `email` are the ones Invite chooses first (the first
/// mobile number, else the first number; the first email address). Built by `InviteRecipient.make(card:voiceName:)`.
public struct InviteRecipient: Sendable, Hashable {
    public var name: String
    public var phone: String?
    public var email: String?
    public var contactIdentifier: String?

    public init(name: String, phone: String? = nil, email: String? = nil, contactIdentifier: String? = nil) {
        self.name = name
        self.phone = phone
        self.email = email
        self.contactIdentifier = contactIdentifier
    }
}
