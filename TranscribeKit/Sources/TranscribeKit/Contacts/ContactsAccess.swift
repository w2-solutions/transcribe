import Foundation

// Contacts on the iPhone (release 2, tranche 4.1; `contact-sharing.md` "Release 2: Contacts") and, from V12, the Mac
// (`contact-sync.md`). The app reads Apple Contacts through `ContactsAccess`: `SystemContacts` over `CNContactStore`
// (`Apps/Shared/Sources/Contacts/`), `FakeContacts` (TranscribeFakes) in tests and UI tests. A voice is linked to a
// contact by `VoiceProfile.contactIdentifier` on this device and, from V12, by the contact's fingerprints
// (`VoiceProfile.contactKeys`, `ContactKeys`), which sync; every detail shown is read live through this protocol each
// time and never stored, synced, sent anywhere or read by Claude access.

/// What iOS lets Transcribe read in Contacts.
public enum ContactsAuthorization: String, Sendable, Equatable, CaseIterable {
    /// Never asked: the first pick asks iOS for access.
    case notDetermined
    /// iOS 18 and later's limited access: only the contacts the user chose for Transcribe.
    case limited
    /// Every contact.
    case full
    /// Denied or restricted: "Contacts access is off. You can turn it on in Settings."
    case denied
}

/// A labelled phone number or email address ("+61 412 555 018" / "mobile"; "karan@northside.build" / "work"). The
/// label is already in words (Apple's `CNLabeledValue.localizedString(forLabel:)`), empty when the contact has none.
public struct ContactAddress: Sendable, Hashable {
    public var label: String
    public var value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// A contact as read from Contacts just now: only the keys Transcribe shows (given and family name, organisation, job
/// title, phone numbers and email addresses with labels, the thumbnail). Never stored.
public struct ContactCard: Sendable, Hashable, Identifiable {
    /// Apple's `CNContact.identifier` (differs per device).
    public var identifier: String
    public var givenName: String
    public var familyName: String
    /// "Kaz", used as the name only when the contact has no given or family name.
    public var nickname: String
    public var organisation: String
    public var jobTitle: String
    public var phones: [ContactAddress]
    public var emails: [ContactAddress]
    public var thumbnail: Data?

    public var id: String { identifier }

    public init(identifier: String, givenName: String = "", familyName: String = "", nickname: String = "",
                organisation: String = "", jobTitle: String = "", phones: [ContactAddress] = [], emails: [ContactAddress] = [],
                thumbnail: Data? = nil) {
        self.identifier = identifier
        self.givenName = givenName
        self.familyName = familyName
        self.nickname = nickname
        self.organisation = organisation
        self.jobTitle = jobTitle
        self.phones = phones
        self.emails = emails
        self.thumbnail = thumbnail
    }
}

/// Reads Apple Contacts (or a fake). Main actor: every read is small (one contact by identifier, or the few contacts a
/// limited grant holds) and comes from a view or a pick.
@MainActor
public protocol ContactsAccess: AnyObject {
    /// What iOS lets Transcribe read now.
    var authorization: ContactsAuthorization { get }
    /// Asks iOS for access (the system question, the first time only) and says what was granted.
    func requestAccess() async -> ContactsAuthorization
    /// One contact by its identifier; nil when it was deleted or Transcribe may no longer read it ("reads as no
    /// contact").
    func contact(identifier: String) -> ContactCard?
    /// The contacts Transcribe may read whose name contains `query` (all of them for an empty query), sorted by name.
    func contacts(matching query: String) -> [ContactCard]
    /// Every contact Transcribe may read, with no cap and in no order (V12: `ContactBook.reconcile()` looks for the
    /// contact a synced link's fingerprints name). Read only when a link from another device is still unresolved here.
    func everyContact() -> [ContactCard]
    /// Saves a new contact to Contacts (New Contact…, `NewContactDraft`) and returns it as Contacts now holds it. Needs
    /// access (limited is enough: a contact the app creates joins what it may read); throws `NewContactError`.
    func createContact(_ draft: NewContactDraft) throws -> ContactCard
    /// True for the real Contacts: picking uses Apple's pickers and "Edit in Contacts…" opens Apple's contact view.
    /// False for the fake: picking shows Transcribe's own list and there is no contact view.
    var usesSystemPicker: Bool { get }
    /// Called on the main actor whenever Contacts changes (`CNContactStoreDidChange`), so what is shown stays up to date.
    var onChange: (@MainActor () -> Void)? { get set }
}
