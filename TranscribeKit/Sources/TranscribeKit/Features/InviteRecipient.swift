import Foundation

/// Someone picked from Contacts to invite (release 2, `contact-sharing.md`): the contact's name and the address the
/// picker gave, read live from Contacts and never stored or synced. `contactIdentifier` is Apple's
/// `CNContact.identifier`, device only.
public struct InviteRecipient: Sendable, Hashable {
    public var name: String
    public var phone: String?
    public var email: String?
    public var contactIdentifier: String?

    public init(name: String, phone: String? = nil, email: String? = nil, contactIdentifier: String? = nil) {
        self.name = name; self.phone = phone; self.email = email; self.contactIdentifier = contactIdentifier
    }
}
