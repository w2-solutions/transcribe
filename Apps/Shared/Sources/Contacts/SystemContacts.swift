import Contacts
import Foundation
import TranscribeKit

/// Apple Contacts behind `ContactsAccess` (release 2, tranche 4.1; `contact-sharing.md` "Release 2: Contacts"), the
/// iPhone and, from V12, the Mac (`contact-sync.md`; the sandbox's address book entitlement). Reads only the keys
/// Transcribe shows (given and family name, organisation, job title, phone numbers and email addresses with their
/// labels, the thumbnail), each time something is shown; nothing is cached or stored. Asks the system for access only
/// when the user first picks a contact (`requestAccess`), never at launch.
@MainActor
final class SystemContacts: ContactsAccess {
    /// Read by `ContactViews` for Apple's contact view.
    let store = CNContactStore()
    var onChange: (@MainActor () -> Void)?
    /// `CNContactStoreDidChange`: kept for the app's lifetime (one instance, made by `Composition`).
    private var observer: (any NSObjectProtocol)?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onChange?() }
        }
    }

    /// The iPhone uses Apple's pickers; the Mac, Transcribe's own list (Apple's Mac picker is a popover tied to a view).
    var usesSystemPicker: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    var authorization: ContactsAuthorization {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .notDetermined: .notDetermined
        #if os(iOS)
        case .limited: .limited
        #endif
        case .authorized: .full
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    func requestAccess() async -> ContactsAuthorization {
        if authorization == .notDetermined {
            // A store of its own: the question is asked once whichever store asks.
            let asking = CNContactStore()
            _ = try? await asking.requestAccess(for: .contacts)
        }
        return authorization
    }

    func contact(identifier: String) -> ContactCard? {
        guard !identifier.isEmpty, authorization == .full || authorization == .limited else { return nil }
        // Throws when the contact was deleted or is outside a limited grant: it reads as no contact.
        guard let contact = try? store.unifiedContact(withIdentifier: identifier, keysToFetch: Self.keys) else {
            return nil
        }
        return Self.card(contact)
    }

    func contacts(matching query: String) -> [ContactCard] {
        guard authorization == .full || authorization == .limited else { return [] }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var found: [CNContact] = []
        if q.isEmpty {
            let request = CNContactFetchRequest(keysToFetch: Self.keys)
            request.sortOrder = .userDefault
            // At most a page of contacts for Transcribe's own list (a limited grant usually holds a handful).
            try? store.enumerateContacts(with: request) { contact, stop in
                found.append(contact)
                if found.count >= Self.listLimit { stop.pointee = true }
            }
        } else {
            let predicate = CNContact.predicateForContacts(matchingName: q)
            found = (try? store.unifiedContacts(matching: predicate, keysToFetch: Self.keys)) ?? []
        }
        return found.map(Self.card)
            .sorted { $0.fullName.localizedCaseInsensitiveCompare($1.fullName) == .orderedAscending }
    }

    private static let listLimit = 500

    /// Every contact Transcribe may read (V12 `ContactBook.reconcile`), with only the keys fingerprints need. Read only
    /// while a link from another device is unresolved here, and once per change of Contacts.
    func everyContact() -> [ContactCard] {
        guard authorization == .full || authorization == .limited else { return [] }
        var found: [ContactCard] = []
        let request = CNContactFetchRequest(keysToFetch: Self.matchKeys)
        try? store.enumerateContacts(with: request) { contact, _ in
            found.append(ContactCard(identifier: contact.identifier, givenName: contact.givenName,
                                     familyName: contact.familyName, organisation: contact.organizationName,
                                     phones: contact.phoneNumbers.map { ContactAddress(label: "", value: $0.value.stringValue) },
                                     emails: contact.emailAddresses.map { ContactAddress(label: "", value: $0.value as String) }))
        }
        return found
    }

    private static let matchKeys: [any CNKeyDescriptor] = [
        CNContactIdentifierKey as NSString,
        CNContactGivenNameKey as NSString,
        CNContactFamilyNameKey as NSString,
        CNContactOrganizationNameKey as NSString,
        CNContactPhoneNumbersKey as NSString,
        CNContactEmailAddressesKey as NSString,
    ]

    private static let keys: [any CNKeyDescriptor] = [
        CNContactIdentifierKey as NSString,
        CNContactGivenNameKey as NSString,
        CNContactFamilyNameKey as NSString,
        CNContactOrganizationNameKey as NSString,
        CNContactJobTitleKey as NSString,
        CNContactPhoneNumbersKey as NSString,
        CNContactEmailAddressesKey as NSString,
        CNContactThumbnailImageDataKey as NSString,
    ]

    private static func card(_ c: CNContact) -> ContactCard {
        ContactCard(identifier: c.identifier,
                    givenName: c.givenName,
                    familyName: c.familyName,
                    organisation: c.organizationName,
                    jobTitle: c.jobTitle,
                    phones: c.phoneNumbers.map { ContactAddress(label: label($0.label), value: $0.value.stringValue) },
                    emails: c.emailAddresses.map { ContactAddress(label: label($0.label), value: $0.value as String) },
                    thumbnail: c.thumbnailImageData)
    }

    /// "mobile", "work", a custom label as typed; "" for none.
    private static func label(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        return CNLabeledValue<NSString>.localizedString(forLabel: raw)
    }
}
